#!/usr/bin/env python3
"""Polyglot packaging and release pipeline capstone harness.

Every line this script prints is a fact it derived from a real artifact, and each
check has a way to fail.
It exercises:
1. A C++ shared library: versioned install, exported symbols, CMake package, consumer build.
2. Conan 2: recipe export, package_id, and package contents in an isolated CONAN_HOME.
3. A Rust crate: rust-version enforcement, `include` list, `cargo package --list`, dry-run publish.
4. A PyO3 abi3 wheel built by maturin: tag, METADATA, RECORD hashes, link audit, import.
5. A CycloneDX SBOM and OpenVEX documents built from those artifacts and cross-checked.
6. Key-based cosign signing into a Sigstore bundle, verification, and tamper rejection.

Not exercised, because they need GitHub Actions OIDC: keyless signing, Rekor entries,
SLSA provenance, and trusted publishing.
"""

from __future__ import annotations

import base64
import csv
import email.parser
import hashlib
import json
import os
import platform
import re
import shutil
import subprocess
import sys
import tarfile
import tempfile
import tomllib
import uuid
import zipfile
from pathlib import Path

IS_DARWIN = platform.system() == "Darwin"
SYSTEM_PREFIXES = ("/usr/lib/", "/System/Library/")
ELF_SYSTEM_LIBS = {
    "libc.so.6", "libm.so.6", "libdl.so.2", "libpthread.so.0", "librt.so.1",
    "libgcc_s.so.1", "libutil.so.1",
}
OPENVEX_STATUSES = {"not_affected", "affected", "fixed", "under_investigation"}
OPENVEX_JUSTIFICATIONS = {
    "component_not_present",
    "vulnerable_code_not_present",
    "vulnerable_code_not_in_execute_path",
    "vulnerable_code_cannot_be_controlled_by_adversary",
    "inline_mitigations_already_exist",
}


def fail(message: str) -> None:
    print(f"FAILED: {message}", file=sys.stderr)
    sys.exit(1)


def run(cmd: list[str], cwd: Path | None = None, env: dict[str, str] | None = None,
        check: bool = True) -> subprocess.CompletedProcess:
    proc_env = os.environ.copy()
    if env:
        proc_env.update(env)
    res = subprocess.run(cmd, cwd=str(cwd) if cwd else None, env=proc_env,
                         capture_output=True, text=True)
    if check and res.returncode != 0:
        print(res.stdout, file=sys.stderr)
        print(res.stderr, file=sys.stderr)
        fail(" ".join(cmd))
    return res


def yes_no(flag: bool) -> str:
    return "yes" if flag else "no"


def require(flag: bool, what: str) -> None:
    """Print the check's result and abort the lab when it does not hold."""
    print(f"{what}: {yes_no(flag)}")
    if not flag:
        fail(what)


def preflight() -> None:
    tools = ["cmake", "conan", "cargo", "rustc", "maturin", "cosign", "git", "nm"]
    tools.append("otool" if IS_DARWIN else "readelf")
    missing = [t for t in tools if shutil.which(t) is None]
    if missing:
        fail("missing tools on PATH: " + ", ".join(missing))


# --------------------------------------------------------------------------
# Binary inspection helpers (Mach-O on macOS, ELF elsewhere)
# --------------------------------------------------------------------------

def exported_symbols(lib: Path) -> list[str]:
    if IS_DARWIN:
        out = run(["nm", "-gU", str(lib)]).stdout
        names = [line.split()[-1].removeprefix("_") for line in out.splitlines() if line.strip()]
    else:
        out = run(["nm", "-D", "--defined-only", str(lib)]).stdout
        names = [line.split()[-1] for line in out.splitlines() if line.strip()]
    return sorted(names)


def library_identity(lib: Path) -> list[str]:
    """Return the install name or SONAME facts that CMake's VERSION and SOVERSION set."""
    if IS_DARWIN:
        install_name = run(["otool", "-D", str(lib)]).stdout.splitlines()[1].strip()
        own = [ln.strip() for ln in run(["otool", "-L", str(lib)]).stdout.splitlines()[1:]
               if ln.strip().startswith(install_name)][0]
        versions = re.search(r"compatibility version ([\d.]+), current version ([\d.]+)", own)
        assert versions is not None
        return [f"install name: {install_name}",
                f"compatibility version: {versions.group(1)}",
                f"current version: {versions.group(2)}"]
    soname = re.search(r"Library soname: \[(.+?)\]", run(["readelf", "-d", str(lib)]).stdout)
    return [f"SONAME: {soname.group(1) if soname else 'none'}"]


def native_dependencies(binary: Path) -> tuple[list[str], bool]:
    """Return the sorted direct dependencies and whether all of them are system libraries."""
    if IS_DARWIN:
        install_id = run(["otool", "-D", str(binary)]).stdout.splitlines()
        own = install_id[1].strip() if len(install_id) > 1 else ""
        lines = run(["otool", "-L", str(binary)]).stdout.splitlines()[1:]
        deps = sorted({ln.strip().split(" (")[0] for ln in lines if ln.strip()} - {own})
        return deps, all(d.startswith(SYSTEM_PREFIXES) for d in deps)
    out = run(["readelf", "-d", str(binary)]).stdout
    deps = sorted(re.findall(r"Shared library: \[(.+?)\]", out))
    return deps, all(d in ELF_SYSTEM_LIBS or d.startswith("ld-linux") for d in deps)


# --------------------------------------------------------------------------
# Phase 1: C++ library, CMake package, consumer, Conan
# --------------------------------------------------------------------------

def phase_cpp(root: Path, workdir: Path) -> dict:
    print("=== Phase 1: C++ Library, CMake Package, and Conan 2 ===")
    core_src = root / "core"
    build = workdir / "core_build"
    prefix = workdir / "core_install"

    run(["cmake", "-S", str(core_src), "-B", str(build),
         f"-DCMAKE_INSTALL_PREFIX={prefix}", "-DCMAKE_BUILD_TYPE=Release"])
    run(["cmake", "--build", str(build), "--target", "install"])

    pkg_files = sorted(p.name for p in (prefix / "lib" / "cmake" / "TensorCore").iterdir())
    print("CMake package files: " + ", ".join(pkg_files))
    require({"TensorCoreConfig.cmake", "TensorCoreConfigVersion.cmake",
             "TensorCoreTargets.cmake"} <= set(pkg_files), "CMake package is complete")

    lib_dir = prefix / "lib"
    libs = sorted(p for p in lib_dir.iterdir() if p.name.startswith("libtensor_core"))
    for p in libs:
        print(f"Installed library file: {p.name} ({'symlink' if p.is_symlink() else 'file'})")
    real = [p for p in libs if not p.is_symlink()]
    require(len(real) == 1, "Exactly one real library file behind the symlinks")
    for fact in library_identity(real[0]):
        print(fact)

    symbols = exported_symbols(real[0])
    print("Exported symbols: " + ", ".join(symbols))
    require(symbols == ["tensor_core_add", "tensor_core_version_major",
                        "tensor_core_version_minor", "tensor_core_version_patch"],
            "Exports are exactly the C API (hidden helper not exported)")

    import ctypes
    dll = ctypes.CDLL(str(real[0]))
    dll.tensor_core_add.argtypes = [ctypes.c_int, ctypes.c_int]
    dll.tensor_core_add.restype = ctypes.c_int
    version = (dll.tensor_core_version_major(), dll.tensor_core_version_minor(),
               dll.tensor_core_version_patch())
    require(dll.tensor_core_add(40, 2) == 42 and version == (1, 2, 0),
            "Library loads through ctypes and answers add(40, 2) == 42, version 1.2.0")

    # A downstream project consumes the install tree through find_package.
    consumer = workdir / "consumer"
    consumer.mkdir()
    (consumer / "main.cpp").write_text(
        '#include <cstdio>\n#include "tensor_core.hpp"\n'
        'int main() { std::printf("%d\\n", tensor_core_add(40, 2)); return 0; }\n')
    (consumer / "CMakeLists.txt").write_text(
        "cmake_minimum_required(VERSION 3.15)\nproject(Consumer CXX)\n"
        "find_package(TensorCore ${WANT_VERSION} CONFIG REQUIRED)\n"
        "add_executable(consumer main.cpp)\n"
        "target_link_libraries(consumer PRIVATE TensorCore::tensor_core)\n")
    cbuild = workdir / "consumer_build"
    run(["cmake", "-S", str(consumer), "-B", str(cbuild), f"-DCMAKE_PREFIX_PATH={prefix}",
         "-DWANT_VERSION=1.0"])
    run(["cmake", "--build", str(cbuild)])
    printed = run([str(cbuild / "consumer")]).stdout.strip()
    require(printed == "42", "Consumer found TensorCore 1.0 via find_package and printed 42")
    rejected = run(["cmake", "-S", str(consumer), "-B", str(workdir / "consumer_v2"),
                    f"-DCMAKE_PREFIX_PATH={prefix}", "-DWANT_VERSION=2.0"], check=False)
    require(rejected.returncode != 0, "find_package(TensorCore 2.0) is rejected by SameMajorVersion")

    # Conan 2 in an isolated home, so the lab neither reads nor writes ~/.conan2.
    conan_env = {"CONAN_HOME": str(workdir / "conan_home")}
    run(["conan", "profile", "detect", "--force"], env=conan_env)
    created = run(["conan", "create", str(root), "-s", "build_type=Release", "--format=json"],
                  env=conan_env)
    graph = json.loads(created.stdout)
    node = next((n for n in graph["graph"]["nodes"].values() if n.get("name") == "tensor_core"), None)
    if node is None:
        fail("tensor_core not found in the Conan graph")
    print("Conan reference: " + node["ref"].split("#")[0])
    print("Conan binary status: " + str(node.get("binary")))
    print("Conan package_type: " + str(node.get("package_type")))
    require(re.fullmatch(r"[0-9a-f]{40}", node.get("package_id", "")) is not None,
            "Conan package_id is a 40 hex digit SHA-1")
    pkg_dir = Path(node.get("package_folder") or "/nonexistent")
    in_package = sorted(p.name for p in pkg_dir.rglob("*") if p.is_file() or p.is_symlink())
    require("TensorCoreConfig.cmake" in in_package
            and any(n.startswith("libtensor_core") for n in in_package),
            "Conan package contains the CMake config and the shared library")
    return {"conan_ref": node["ref"].split("#")[0]}


# --------------------------------------------------------------------------
# Phase 2: Rust crate
# --------------------------------------------------------------------------

def phase_rust(root: Path, workdir: Path) -> dict:
    print("\n=== Phase 2: Rust Crate ===")
    crate_work = workdir / "tensor-core"
    shutil.copytree(root / "crates" / "tensor-core", crate_work)
    manifest = tomllib.loads((crate_work / "Cargo.toml").read_text())["package"]

    # Files that the `include` list must keep out of the published package.
    (crate_work / "notes").mkdir()
    (crate_work / "notes" / "internal-todo.txt").write_text("not for publication\n")
    (crate_work / "scratch.bin").write_bytes(b"\x00" * 16)
    run(["git", "init", "-q"], cwd=crate_work)
    run(["git", "add", "."], cwd=crate_work)
    run(["git", "-c", "user.name=CI", "-c", "user.email=ci@example.com",
         "commit", "-m", "init", "-q"], cwd=crate_work)

    declared = manifest["rust-version"]
    rustc = re.search(r"rustc (\d+)\.(\d+)\.(\d+)", run(["rustc", "--version"]).stdout)
    assert rustc is not None
    active = tuple(int(x) for x in rustc.groups())
    need = tuple(int(x) for x in declared.split("."))
    print(f"Declared rust-version: {declared}")
    require(active >= need, "Active rustc satisfies the declared rust-version")

    # A newer-than-installed rust-version must make cargo refuse to build, which proves
    # cargo enforces the field.
    # It does not prove the crate compiles on the declared version: that needs `cargo +<version> check`.
    bumped = workdir / "tensor-core-msrv-probe"
    shutil.copytree(crate_work, bumped, ignore=shutil.ignore_patterns(".git"))
    cargo_toml = bumped / "Cargo.toml"
    cargo_toml.write_text(cargo_toml.read_text().replace(f'rust-version = "{declared}"',
                                                         'rust-version = "99.0.0"'))
    probe = run(["cargo", "check", "--quiet"], cwd=bumped, check=False)
    require(probe.returncode != 0 and "99.0.0" in probe.stderr,
            "Cargo refuses to build when rust-version 99.0.0 exceeds the toolchain")

    run(["cargo", "check", "--quiet"], cwd=crate_work)
    tests = run(["cargo", "test", "--quiet"], cwd=crate_work)
    require("1 passed" in tests.stdout, "Crate unit test passes")

    listing = run(["cargo", "package", "--list", "--allow-dirty"], cwd=crate_work).stdout.split()
    print("cargo package --list:")
    for name in sorted(listing):
        print(f"  {name}")
    require(all(n in listing for n in ("Cargo.toml", "LICENSE", "README.md", "src/lib.rs")),
            "Package contains manifest, license, readme, and sources")
    require(not any(n.startswith("notes/") or n == "scratch.bin" for n in listing),
            "Files outside the include list are excluded from the package")

    run(["cargo", "publish", "--dry-run", "--allow-dirty", "--quiet"], cwd=crate_work)
    print("cargo publish --dry-run: ok")
    return {"name": manifest["name"], "version": manifest["version"],
            "license": manifest.get("license")}


# --------------------------------------------------------------------------
# Phase 3: PyO3 abi3 wheel
# --------------------------------------------------------------------------

def verify_record(zf: zipfile.ZipFile, dist_info: str) -> bool:
    record_name = f"{dist_info}/RECORD"
    listed: set[str] = set()
    for path, digest, size in csv.reader(zf.read(record_name).decode().splitlines()):
        listed.add(path)
        if path == record_name:
            continue
        algo, _, expected = digest.partition("=")
        data = zf.read(path)
        actual = base64.urlsafe_b64encode(hashlib.new(algo, data).digest()).rstrip(b"=").decode()
        if actual != expected or int(size) != len(data):
            return False
    members = {n for n in zf.namelist() if not n.endswith("/")}
    return members == listed


def phase_wheel(root: Path, workdir: Path) -> dict:
    print("\n=== Phase 3: PyO3 abi3 Wheel ===")
    py_work = workdir / "python_pkg"
    shutil.copytree(root / "python", py_work)
    dist = workdir / "dist"
    dist.mkdir()
    run(["maturin", "build", "--release", "--out", str(dist)], cwd=py_work)
    wheels = sorted(dist.glob("*.whl"))
    require(len(wheels) == 1, "maturin produced exactly one wheel")
    wheel = wheels[0]

    with zipfile.ZipFile(wheel) as zf:
        names = zf.namelist()
        dist_info = next(n.split("/")[0] for n in names if n.endswith(".dist-info/WHEEL"))
        wheel_info = email.parser.Parser().parsestr(zf.read(f"{dist_info}/WHEEL").decode())
        metadata = email.parser.Parser().parsestr(zf.read(f"{dist_info}/METADATA").decode())
        tags = wheel_info.get_all("Tag") or []
        print("Wheel tags: " + ", ".join(tags))
        print("Root-Is-Purelib: " + str(wheel_info.get("Root-Is-Purelib")))
        print(f"Core metadata: Name={metadata['Name']} Version={metadata['Version']} "
              f"Requires-Python={metadata['Requires-Python']}")
        require(wheel.name.startswith("tensor_py-0.1.0-")
                and dist_info == "tensor_py-0.1.0.dist-info",
                "Wheel file name and dist-info directory follow PEP 427")
        require(bool(tags) and all(t.split("-")[1] == "abi3" for t in tags), "Wheel is tagged abi3")
        require(verify_record(zf, dist_info), "RECORD hashes and sizes match the archive contents")
        binaries = [n for n in names if re.search(r"\.(so|dylib|pyd)$", n)]
        require(len(binaries) == 1, "Wheel bundles exactly one native extension")
        extracted = workdir / "wheel_unpacked"
        zf.extractall(extracted)

    deps, system_only = native_dependencies(extracted / binaries[0])
    print("Native extension dependencies: " + ", ".join(deps))
    require(system_only, "Native extension links only system libraries (nothing to relocate)")

    code = ("import sys; sys.path.insert(0, sys.argv[1]); import tensor_py; "
            "print(tensor_py.add(40, 2), tensor_py.version())")
    imported = run([sys.executable, "-I", "-c", code, str(extracted)], check=False)
    require(imported.returncode == 0 and imported.stdout.strip() == "42 0.1.0",
            "Extension imports and add(40, 2) == 42, version 0.1.0")
    return {"wheel": wheel, "name": metadata["Name"], "version": metadata["Version"],
            "sha256": hashlib.sha256(wheel.read_bytes()).hexdigest()}


# --------------------------------------------------------------------------
# Phase 4: SBOM and OpenVEX
# --------------------------------------------------------------------------

def validate_openvex(doc: dict) -> list[str]:
    problems = [f"missing {k}" for k in ("@context", "@id", "author", "timestamp", "version",
                                         "statements") if k not in doc]
    for i, st in enumerate(doc.get("statements", [])):
        status = st.get("status")
        if status not in OPENVEX_STATUSES:
            problems.append(f"statement {i}: bad status {status!r}")
        if status == "not_affected":
            if st.get("justification") not in OPENVEX_JUSTIFICATIONS and not st.get("impact_statement"):
                problems.append(f"statement {i}: not_affected needs a justification or impact_statement")
        if status == "affected" and not st.get("action_statement"):
            problems.append(f"statement {i}: affected needs an action_statement")
        if not st.get("products") or not st.get("vulnerability", {}).get("name"):
            problems.append(f"statement {i}: needs products and a vulnerability name")
    return problems


def phase_sbom(workdir: Path, conan: dict, rust: dict, wheel: dict) -> dict:
    print("\n=== Phase 4: SBOM and OpenVEX ===")
    dist = workdir / "dist"
    name, _, version = conan["conan_ref"].partition("/")
    components = [
        {"type": "library", "bom-ref": f"pkg:conan/{name}@{version}", "name": name,
         "version": version, "purl": f"pkg:conan/{name}@{version}"},
        {"type": "library", "bom-ref": f"pkg:cargo/{rust['name']}@{rust['version']}",
         "name": rust["name"], "version": rust["version"],
         "purl": f"pkg:cargo/{rust['name']}@{rust['version']}",
         "licenses": [{"expression": rust["license"]}]},
        {"type": "library", "bom-ref": f"pkg:pypi/{wheel['name']}@{wheel['version']}",
         "name": wheel["name"], "version": wheel["version"],
         "purl": f"pkg:pypi/{wheel['name']}@{wheel['version']}",
         "hashes": [{"alg": "SHA-256", "content": wheel["sha256"]}]},
    ]
    sbom = {
        "$schema": "http://cyclonedx.org/schema/bom-1.6.schema.json",
        "bomFormat": "CycloneDX", "specVersion": "1.6",
        "serialNumber": f"urn:uuid:{uuid.uuid4()}", "version": 1,
        "metadata": {"component": {"type": "application", "name": "tensor-polyglot-release",
                                   "version": version}},
        "components": components,
    }
    (dist / "sbom.cdx.json").write_text(json.dumps(sbom, indent=2))
    refs = [c["bom-ref"] for c in components]
    print("CycloneDX specVersion: " + sbom["specVersion"])
    print("Component PURLs: " + ", ".join(c["purl"] for c in components))
    require(len(set(refs)) == len(refs)
            and all(re.fullmatch(r"pkg:[a-z]+/[^@]+@[\w.\-]+", c["purl"]) for c in components),
            "Component bom-refs are unique and every PURL is well formed")

    vex_ts = "2026-11-29T00:00:00Z"
    vex = {"@context": "https://openvex.dev/ns/v0.2.0",
           "@id": "https://example.org/vex/tensor-polyglot-1.2.0", "author": "Release Engineering",
           "timestamp": vex_ts, "version": 1,
           "statements": [{"vulnerability": {"name": "CVE-2026-0001"},
                           "products": [{"@id": components[0]["purl"]}],
                           "status": "not_affected",
                           "justification": "vulnerable_code_not_present"}]}
    revocation = {"@context": "https://openvex.dev/ns/v0.2.0",
                  "@id": "https://example.org/vex/tensor-polyglot-1.2.0", "author": "Release Engineering",
                  "timestamp": vex_ts, "version": 2, "last_updated": vex_ts,
                  "statements": [{"vulnerability": {"name": "CVE-2026-9999"},
                                  "products": [{"@id": c["purl"]} for c in components],
                                  "status": "affected",
                                  "action_statement": "Upgrade to the next patch release."}]}
    broken = json.loads(json.dumps(revocation))
    del broken["statements"][0]["action_statement"]
    (dist / "release.openvex.json").write_text(json.dumps(vex, indent=2))
    require(validate_openvex(vex) == [] and validate_openvex(revocation) == [],
            "OpenVEX documents satisfy the required-field rules")
    require(validate_openvex(broken) != [], "Validator rejects an affected statement without action_statement")
    known = {c["purl"] for c in components}
    require(all(p["@id"] in known for d in (vex, revocation)
                for s in d["statements"] for p in s["products"]),
            "Every OpenVEX product PURL appears in the SBOM")
    return {"sbom": dist / "sbom.cdx.json", "vex": dist / "release.openvex.json"}


# --------------------------------------------------------------------------
# Phase 5: key-based cosign bundle
# --------------------------------------------------------------------------

def phase_sign(workdir: Path, wheel_path: Path, extras: dict) -> None:
    print("\n=== Phase 5: Cosign Bundle (key-based) ===")
    dist = workdir / "dist"
    tarball = dist / "release-artifacts.tar.gz"
    with tarfile.open(tarball, "w:gz") as tar:
        tar.add(wheel_path, arcname=wheel_path.name)
        tar.add(extras["sbom"], arcname="sbom.cdx.json")
        tar.add(extras["vex"], arcname="release.openvex.json")
    digest = hashlib.sha256(tarball.read_bytes()).digest()

    env = {"COSIGN_PASSWORD": ""}
    sig_cfg = workdir / "signing-config.json"
    bundle_path = dist / "bundle.sigstore.json"
    run(["cosign", "signing-config", "create", "--with-default-services", "--no-default-rekor",
         "--out", str(sig_cfg)])
    run(["cosign", "generate-key-pair"], cwd=workdir, env=env)
    run(["cosign", "sign-blob", "--yes", "--signing-config", str(sig_cfg),
         "--key", str(workdir / "cosign.key"), "--bundle", str(bundle_path), str(tarball)],
        cwd=workdir, env=env)

    bundle = json.loads(bundle_path.read_text())
    print("Bundle media type: " + str(bundle.get("mediaType")))
    material = bundle.get("verificationMaterial", {})
    print("Verification material: " + ", ".join(sorted(material)))
    msg = bundle.get("messageSignature", {})
    print("Bundle digest algorithm: " + str(msg.get("messageDigest", {}).get("algorithm")))
    require(base64.b64decode(msg.get("messageDigest", {}).get("digest", "")) == digest,
            "Bundle digest equals the SHA-256 of the tarball")
    print(f"Transparency log entries in bundle: {len(material.get('tlogEntries', []))}")

    verify = ["cosign", "verify-blob", "--key", str(workdir / "cosign.pub"),
              "--bundle", str(bundle_path), "--insecure-ignore-tlog"]
    ok = run([*verify, str(tarball)], cwd=workdir, check=False)
    require(ok.returncode == 0, "cosign verify-blob accepts the original tarball")
    tampered = dist / "tampered.tar.gz"
    tampered.write_bytes(tarball.read_bytes() + b"x")
    bad = run([*verify, str(tampered)], cwd=workdir, check=False)
    require(bad.returncode != 0, "cosign verify-blob rejects a tampered tarball")
    print("Not exercised here (needs GitHub Actions OIDC): keyless signing, Rekor entry, "
          "SLSA provenance, trusted publishing")


def main() -> None:
    preflight()
    root = Path(__file__).resolve().parent
    with tempfile.TemporaryDirectory() as tmp:
        workdir = Path(tmp)
        conan = phase_cpp(root, workdir)
        rust = phase_rust(root, workdir)
        wheel = phase_wheel(root, workdir)
        extras = phase_sbom(workdir, conan, rust, wheel)
        phase_sign(workdir, wheel["wheel"], extras)


if __name__ == "__main__":
    main()
