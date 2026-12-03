#!/usr/bin/env python3
"""Capstone: hermetic, remotely cached monorepo build runner (a toy of the REAPI model).

What it demonstrates, and what it does not:

1. Content-addressed input trees: a Merkle tree of directory nodes (canonical JSON stands in
   for the REAPI protobuf `Directory`, so the digests are NOT wire compatible with a real server).
2. Action keys: the digest covers the name, argv, the full sanitized environment, the declared
   outputs, the input root digest, and a toolchain fingerprint (compiler binary hash and banner).
3. A CAS and an Action Cache on the local disk (the REAPI split between self-verifying blobs
   and a trusted index).
4. Scratch-directory execution: only declared inputs are copied into a fresh directory, the
   environment is rebuilt from a fixed allowlist, and the scratch path is remapped out of outputs.
   This is NOT a kernel sandbox: there is no mount or network namespace, so an absolute path
   still reaches the host (Pass 4 measures exactly that).
5. Polyglot actions: C++ compile and link, and a deterministic Python archive of PEP 552 pycs.
6. Cross-path reproducibility: two runners build in different directories and the output
   digests are compared, with a negative control that turns path remapping off.
"""

from __future__ import annotations

import functools
import hashlib
import importlib.util
import json
import os
import platform
import py_compile
import shutil
import subprocess
import sys
import tempfile
import zipfile
from pathlib import Path
from typing import Any, Callable, Dict, List, Tuple

SANDBOX_PATH = "/usr/bin:/bin"
ARTIFACTS = ("matrix.o", "analytics_service.pyz", "worker_node")

ExecHandler = Callable[[Path, List[str], Dict[str, str]], Tuple[int, str, str]]


def sha256_bytes(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with open(path, "rb") as f:
        while chunk := f.read(65536):
            h.update(chunk)
    return h.hexdigest()


class ContentAddressableStorage:
    """Content-Addressed Storage (CAS) storing raw blobs indexed by SHA-256."""

    def __init__(self, root: Path) -> None:
        self.blobs_dir = root / "cas" / "blobs"
        self.blobs_dir.mkdir(parents=True, exist_ok=True)

    def put_blob(self, data: bytes) -> str:
        digest = sha256_bytes(data)
        blob_path = self.blobs_dir / digest
        if not blob_path.exists():
            temp_path = self.blobs_dir / f".tmp_{digest}"
            temp_path.write_bytes(data)
            temp_path.rename(blob_path)
        return digest

    def get_blob(self, digest: str) -> bytes:
        blob_path = self.blobs_dir / digest
        if not blob_path.exists():
            raise KeyError(f"Blob {digest} not found in CAS")
        data = blob_path.read_bytes()
        if sha256_bytes(data) != digest:
            raise ValueError(f"Blob {digest} is corrupt")
        return data


class ActionCache:
    """Action Cache (AC) mapping Action digests to ActionResults."""

    def __init__(self, root: Path) -> None:
        self.ac_dir = root / "ac"
        self.ac_dir.mkdir(parents=True, exist_ok=True)

    def get_action_result(self, action_digest: str) -> Dict[str, Any] | None:
        path = self.ac_dir / f"{action_digest}.json"
        if not path.exists():
            return None
        return json.loads(path.read_text(encoding="utf-8"))

    def update_action_result(self, action_digest: str, result: Dict[str, Any]) -> None:
        path = self.ac_dir / f"{action_digest}.json"
        temp_path = self.ac_dir / f".tmp_{action_digest}.json"
        temp_path.write_text(json.dumps(result, indent=2, sort_keys=True), encoding="utf-8")
        temp_path.rename(path)


class MerkleTreeBuilder:
    """Builds directory Merkle trees from declared file sets (canonical JSON, not protobuf)."""

    @staticmethod
    def build_tree(base_dir: Path, rel_paths: List[str], cas: ContentAddressableStorage) -> str:
        dirs: Dict[str, Dict[str, Any]] = {"": {"files": [], "directories": []}}

        for rel in sorted(rel_paths):
            p = base_dir / rel
            if not p.exists():
                raise FileNotFoundError(f"Input file not found: {p}")
            data = p.read_bytes()
            digest = cas.put_blob(data)
            is_exec = os.access(p, os.X_OK)

            parent = str(Path(rel).parent)
            if parent == ".":
                parent = ""
            dirs.setdefault(parent, {"files": [], "directories": []})
            dirs[parent]["files"].append({
                "name": Path(rel).name,
                "digest": digest,
                "size_bytes": len(data),
                "is_executable": is_exec,
            })

            # Every ancestor directory needs a node, even if it holds no file of its own.
            cur = parent
            while cur != "":
                up = str(Path(cur).parent)
                if up == ".":
                    up = ""
                dirs.setdefault(up, {"files": [], "directories": []})
                cur = up

        # Hash leaves first: deepest directories before their parents.
        by_depth = sorted(dirs, key=lambda d: len(Path(d).parts) if d else 0, reverse=True)
        dir_digests: Dict[str, str] = {}
        for d in by_depth:
            node = dirs[d]
            for child_d, child_dig in dir_digests.items():
                child_parent = str(Path(child_d).parent)
                if child_parent == ".":
                    child_parent = ""
                if child_parent == d:
                    node["directories"].append({"name": Path(child_d).name, "digest": child_dig})
            node["files"].sort(key=lambda x: x["name"])
            node["directories"].sort(key=lambda x: x["name"])
            dir_digests[d] = cas.put_blob(json.dumps(node, sort_keys=True).encode("utf-8"))

        return dir_digests[""]


@functools.lru_cache(maxsize=None)
def cxx_toolchain(cxx: str) -> Dict[str, str]:
    """Fingerprint the compiler driver: the hash of its binary and its version banner.

    The driver's helpers (cc1plus, as, ld), libstdc++ and the system headers are NOT covered.
    A production system closes that gap by declaring a sysroot as input.
    """
    found = shutil.which(cxx, path=SANDBOX_PATH)
    if found is None:
        raise FileNotFoundError(f"{cxx} not found on {SANDBOX_PATH}")
    real = Path(found).resolve()
    banner = subprocess.run(
        [str(real), "--version"],
        capture_output=True,
        text=True,
        check=True,
        env={"LC_ALL": "C", "PATH": SANDBOX_PATH},
    ).stdout.splitlines()[0]
    return {"compiler_sha256": sha256_file(real), "compiler_banner": banner}


def python_toolchain() -> Dict[str, str]:
    """The pyc magic number changes with the interpreter's bytecode format, so it keys the action."""
    return {
        "python_version": platform.python_version(),
        "pyc_magic": importlib.util.MAGIC_NUMBER.hex(),
    }


class BuildEngine:
    """Executes actions in scratch directories, coordinating the CAS and the Action Cache."""

    def __init__(self, workspace_root: Path, cache_root: Path) -> None:
        self.workspace_root = workspace_root
        self.cas = ContentAddressableStorage(cache_root)
        self.ac = ActionCache(cache_root)

    def execute_action(
        self,
        name: str,
        declared_inputs: List[str],
        argv: List[str],
        env: Dict[str, str],
        declared_outputs: List[str],
        toolchain: Dict[str, str],
        custom_exec_handler: ExecHandler | None = None,
    ) -> Tuple[bool, Dict[str, Any]]:
        """Return (cache_hit, result). A failed action returns (False, {"exit_code": n, ...})."""
        # The environment is part of the key: build the full sanitized environment first.
        exec_env = {
            "LC_ALL": "C",
            "TZ": "UTC",
            "SOURCE_DATE_EPOCH": "1700000000",
            "PYTHONHASHSEED": "0",
            "PATH": SANDBOX_PATH,
        }
        exec_env.update(env)

        input_root_digest = MerkleTreeBuilder.build_tree(self.workspace_root, declared_inputs, self.cas)
        action_payload = {
            "name": name,
            "arguments": argv,
            "environment": sorted(exec_env.items()),
            "declared_outputs": sorted(declared_outputs),
            "input_root_digest": input_root_digest,
            "toolchain": toolchain,
        }
        action_digest = sha256_bytes(json.dumps(action_payload, sort_keys=True).encode("utf-8"))

        cached_result = self.ac.get_action_result(action_digest)
        if cached_result is not None:
            return True, cached_result

        with tempfile.TemporaryDirectory(prefix="sandbox_") as sb_str:
            sandbox_path = Path(sb_str)

            # Materialize strictly the declared inputs; everything else is simply absent.
            for rel in declared_inputs:
                dst = sandbox_path / rel
                dst.parent.mkdir(parents=True, exist_ok=True)
                shutil.copy2(self.workspace_root / rel, dst)

            remapped_argv = [arg.replace("{SANDBOX_DIR}", str(sandbox_path)) for arg in argv]

            if custom_exec_handler is not None:
                exit_code, stdout, stderr = custom_exec_handler(sandbox_path, remapped_argv, exec_env)
            else:
                proc = subprocess.run(
                    remapped_argv,
                    cwd=str(sandbox_path),
                    env=exec_env,
                    capture_output=True,
                    text=True,
                )
                exit_code, stdout, stderr = proc.returncode, proc.stdout, proc.stderr

            if exit_code != 0:
                return False, {
                    "exit_code": exit_code,
                    "stdout": stdout,
                    "stderr": stderr,
                    "action_digest": action_digest,
                }

            output_records: Dict[str, Any] = {}
            for out_rel in declared_outputs:
                out_path = sandbox_path / out_rel
                if not out_path.exists():
                    raise RuntimeError(f"Action '{name}' failed to produce declared output '{out_rel}'")
                out_bytes = out_path.read_bytes()
                output_records[out_rel] = {
                    "digest": self.cas.put_blob(out_bytes),
                    "size_bytes": len(out_bytes),
                    "is_executable": os.access(out_path, os.X_OK),
                }

            action_result = {
                "exit_code": 0,
                "output_files": output_records,
                "stdout_digest": self.cas.put_blob(stdout.encode("utf-8")),
                "stderr_digest": self.cas.put_blob(stderr.encode("utf-8")),
                "action_digest": action_digest,
            }
            self.ac.update_action_result(action_digest, action_result)
            return False, action_result


def setup_workspace(root: Path) -> None:
    # 1. C++ matrix library
    cpp_inc = root / "pkg" / "core_math" / "include"
    cpp_src = root / "pkg" / "core_math" / "src"
    cpp_inc.mkdir(parents=True, exist_ok=True)
    cpp_src.mkdir(parents=True, exist_ok=True)

    (cpp_inc / "matrix.h").write_text(
        """#ifndef CORE_MATH_MATRIX_H
#define CORE_MATH_MATRIX_H
#include <cstdint>

struct Matrix2x2 {
    int32_t m[2][2];
};

Matrix2x2 multiply(const Matrix2x2& a, const Matrix2x2& b);
int32_t determinant(const Matrix2x2& a);
#endif
""",
        encoding="utf-8",
    )

    (cpp_src / "matrix.cpp").write_text(
        """#include "matrix.h"

Matrix2x2 multiply(const Matrix2x2& a, const Matrix2x2& b) {
    Matrix2x2 res{};
    for (int i = 0; i < 2; ++i) {
        for (int j = 0; j < 2; ++j) {
            res.m[i][j] = 0;
            for (int k = 0; k < 2; ++k) {
                res.m[i][j] += a.m[i][k] * b.m[k][j];
            }
        }
    }
    return res;
}

int32_t determinant(const Matrix2x2& a) {
    return a.m[0][0] * a.m[1][1] - a.m[0][1] * a.m[1][0];
}
""",
        encoding="utf-8",
    )

    # 2. C++ worker executable that links the matrix library
    worker_src = root / "pkg" / "worker_node" / "src"
    worker_src.mkdir(parents=True, exist_ok=True)

    (worker_src / "main.cpp").write_text(
        """#include "matrix.h"
#include <iostream>

int main() {
    Matrix2x2 a{{{1, 2}, {3, 4}}};
    Matrix2x2 b{{{2, 0}, {1, 2}}};
    Matrix2x2 c = multiply(a, b);
    std::cout << "Det: " << determinant(c) << std::endl;
    return 0;
}
""",
        encoding="utf-8",
    )

    # 3. Python analytics package
    py_app = root / "pkg" / "analytics_service" / "app"
    py_app.mkdir(parents=True, exist_ok=True)

    (py_app / "__init__.py").write_text('__version__ = "1.0.0"\n', encoding="utf-8")
    (py_app / "calculator.py").write_text(
        """def compute_aggregate(values):
    return sum(values) * 2

def format_metric(name, val):
    return f"metric.{name}={val}"
""",
        encoding="utf-8",
    )
    (py_app / "__main__.py").write_text(
        """from app.calculator import compute_aggregate, format_metric

def main():
    res = compute_aggregate([10, 20, 30])
    print(format_metric("summary", res))

if __name__ == "__main__":
    main()
""",
        encoding="utf-8",
    )


def make_zipapp_handler(canonical_dfile: bool) -> ExecHandler:
    """Build the in-process packaging action.

    With canonical_dfile False the pyc keeps the scratch directory in co_filename; that variant
    exists only as the negative control for the cross-runner comparison.
    """

    def handler(sandbox_path: Path, argv: List[str], env: Dict[str, str]) -> Tuple[int, str, str]:
        app_dir = sandbox_path / "pkg" / "analytics_service" / "app"
        pyz_path = sandbox_path / "analytics_service.pyz"

        # PEP 552 checked-hash pycs: the header carries a hash of the source, not its mtime.
        for pyf in sorted(app_dir.glob("*.py")):
            kwargs: Dict[str, Any] = {"dfile": f"app/{pyf.name}"} if canonical_dfile else {}
            py_compile.compile(
                str(pyf),
                invalidation_mode=py_compile.PycInvalidationMode.CHECKED_HASH,
                optimize=1,
                **kwargs,
            )

        # Sorted entries, fixed timestamps, fixed modes: the archive is a pure function of its inputs.
        fixed_time = (2026, 1, 1, 0, 0, 0)
        with zipfile.ZipFile(pyz_path, "w") as zf:
            for p in sorted(app_dir.rglob("*")):
                if p.is_file():
                    rel_in_zip = p.relative_to(sandbox_path / "pkg" / "analytics_service")
                    zinfo = zipfile.ZipInfo(rel_in_zip.as_posix(), date_time=fixed_time)
                    zinfo.external_attr = 0o644 << 16
                    zf.writestr(zinfo, p.read_bytes())

        return 0, "Packaged analytics_service.pyz successfully\n", ""

    return handler


def run_pipeline(
    ws_root: Path, cache_root: Path, remap: bool = True, quiet: bool = False
) -> Tuple[Dict[str, str], Dict[str, bool]]:
    """Run the three actions. Return (output digests by artifact, cache hit by action)."""
    engine = BuildEngine(ws_root, cache_root)
    cxx = os.environ.get("CXX", "g++")
    cxx_tc = cxx_toolchain(cxx)
    # -ffile-prefix-map is documented by GCC as equivalent to every -f*-prefix-map option.
    remap_flags = ["-ffile-prefix-map={SANDBOX_DIR}=/workspace"] if remap else []
    hits: Dict[str, bool] = {}

    def report(name: str, hit: bool) -> None:
        hits[name] = hit
        if not quiet:
            print(f"Action: {name} -> {'CACHE HIT' if hit else 'CACHE MISS'}")

    # Action 1: compile the matrix object. -g makes the scratch path observable in DWARF.
    hit_1, res_1 = engine.execute_action(
        name="core_math.compile",
        declared_inputs=["pkg/core_math/include/matrix.h", "pkg/core_math/src/matrix.cpp"],
        argv=[
            cxx, "-std=c++17", "-O2", "-g", "-fPIC",
            "-I{SANDBOX_DIR}/pkg/core_math/include",
            *remap_flags,
            "-frandom-seed=42",
            "-c", "{SANDBOX_DIR}/pkg/core_math/src/matrix.cpp",
            "-o", "matrix.o",
        ],
        env={},
        declared_outputs=["matrix.o"],
        toolchain=cxx_tc,
    )
    report("core_math.compile", hit_1)

    # Action 2: deterministic Python archive.
    hit_2, res_2 = engine.execute_action(
        name="analytics_service.package",
        declared_inputs=[
            "pkg/analytics_service/app/__init__.py",
            "pkg/analytics_service/app/calculator.py",
            "pkg/analytics_service/app/__main__.py",
        ],
        argv=["python_packager", f"--canonical-dfile={int(remap)}"],
        env={},
        declared_outputs=["analytics_service.pyz"],
        toolchain=python_toolchain(),
        custom_exec_handler=make_zipapp_handler(canonical_dfile=remap),
    )
    report("analytics_service.package", hit_2)

    # Action 3 takes matrix.o as a declared input, so stage the CAS blob into the workspace.
    staged_obj = ws_root / "pkg" / "core_math" / "matrix.o"
    staged_obj.write_bytes(engine.cas.get_blob(res_1["output_files"]["matrix.o"]["digest"]))

    hit_3, res_3 = engine.execute_action(
        name="worker_node.link",
        declared_inputs=[
            "pkg/core_math/include/matrix.h",
            "pkg/core_math/matrix.o",
            "pkg/worker_node/src/main.cpp",
        ],
        argv=[
            cxx, "-std=c++17", "-O2", "-g",
            "-I{SANDBOX_DIR}/pkg/core_math/include",
            *remap_flags,
            "-frandom-seed=42",
            "-Wl,--build-id=sha1",
            "{SANDBOX_DIR}/pkg/core_math/matrix.o",
            "{SANDBOX_DIR}/pkg/worker_node/src/main.cpp",
            "-o", "worker_node",
        ],
        env={},
        declared_outputs=["worker_node"],
        toolchain=cxx_tc,
    )
    report("worker_node.link", hit_3)

    digests = {
        "matrix.o": res_1["output_files"]["matrix.o"]["digest"],
        "analytics_service.pyz": res_2["output_files"]["analytics_service.pyz"]["digest"],
        "worker_node": res_3["output_files"]["worker_node"]["digest"],
    }
    return digests, hits


LEAKER_SRC = """#include <cstdio>

int main(int argc, char** argv) {
    const char* path = argc > 1 ? argv[1] : "undeclared_host_token.txt";
    std::FILE* f = std::fopen(path, "r");
    if (f == nullptr) {
        std::fputs("leaker: cannot open undeclared input\\n", stderr);
        return 42;
    }
    std::fclose(f);
    return 0;
}
"""


def run_cross_runner(remap: bool, quiet: bool, root: Path) -> Dict[str, bool]:
    """Build in two different directory trees with separate caches; return match by artifact."""
    results: List[Dict[str, str]] = []
    for label in ("a", "b"):
        base = root / f"runner_{label}_{'remap' if remap else 'noremap'}"
        ws = base / "ws"
        setup_workspace(ws)
        digests, _ = run_pipeline(ws, base / "cache", remap=remap, quiet=quiet)
        results.append(digests)
    return {name: results[0][name] == results[1][name] for name in ARTIFACTS}


def main() -> int:
    failures: List[str] = []

    print("=== Pass 1: Cold Monorepo Build (Action Cache Misses) ===")
    with tempfile.TemporaryDirectory(prefix="runner_a_") as tmp_a, tempfile.TemporaryDirectory(prefix="cache_") as tmp_c:
        ws_a = Path(tmp_a)
        cache_root = Path(tmp_c)

        setup_workspace(ws_a)
        digests_run1, hits_run1 = run_pipeline(ws_a, cache_root)
        print(f"Outputs cached: {len(digests_run1)} artifacts")
        if any(hits_run1.values()):
            failures.append("pass 1 saw a cache hit on a cold cache")

        print("\n=== Pass 2: Warm Monorepo Build (Remote Action Cache Hits) ===")
        digests_run2, hits_run2 = run_pipeline(ws_a, cache_root)
        n_hits = sum(hits_run2.values())
        same = digests_run1 == digests_run2
        print(f"Action Cache hit verification: {n_hits}/{len(hits_run2)} actions hit, output digests {'identical' if same else 'DIFFER'}")
        if n_hits != len(hits_run2) or not same:
            failures.append("pass 2 was not a full cache hit")

    print("\n=== Pass 3: Multi-Runner Bitwise Reproducibility Verification ===")
    with tempfile.TemporaryDirectory(prefix="runners_") as root_str:
        root = Path(root_str)
        matches = run_cross_runner(remap=True, quiet=False, root=root)
        print("Cross-runner digest comparison:")
        for artifact in ARTIFACTS:
            print(f"  {artifact}: Runner-A == Runner-B ({'MATCH' if matches[artifact] else 'MISMATCH'})")
            if not matches[artifact]:
                failures.append(f"pass 3 {artifact} differs across runners")

        # Negative control: the same builds with path remapping and the canonical dfile turned off.
        control = run_cross_runner(remap=False, quiet=True, root=root)
        print("Negative control (prefix maps and canonical dfile off):")
        for artifact in ARTIFACTS:
            print(f"  {artifact}: Runner-A vs Runner-B ({'MATCH' if control[artifact] else 'DIVERGE'})")

    print("\n=== Pass 4: Hermetic Sandboxing Fault Injection ===")
    with tempfile.TemporaryDirectory(prefix="runner_fault_") as tmp_f, tempfile.TemporaryDirectory(prefix="cache_f_") as tmp_cf:
        ws_fault = Path(tmp_f)
        setup_workspace(ws_fault)

        # A file that no action declares, sitting in the workspace root.
        token = ws_fault / "undeclared_host_token.txt"
        token.write_text("HOST_INTERNAL_KEY=secret_987654321", encoding="utf-8")
        (ws_fault / "pkg" / "core_math" / "src" / "leaker.cpp").write_text(LEAKER_SRC, encoding="utf-8")

        engine = BuildEngine(ws_fault, Path(tmp_cf))
        cxx = os.environ.get("CXX", "g++")
        _, built = engine.execute_action(
            name="leak_test.compile",
            declared_inputs=["pkg/core_math/src/leaker.cpp"],
            argv=[cxx, "-std=c++17", "-o", "leaker", "{SANDBOX_DIR}/pkg/core_math/src/leaker.cpp"],
            env={},
            declared_outputs=["leaker"],
            toolchain=cxx_toolchain(cxx),
        )
        if "output_files" not in built:
            print(f"leaker failed to compile: exit {built['exit_code']}")
            print(built["stderr"])
            return 1

        staged = ws_fault / "leaker"
        staged.write_bytes(engine.cas.get_blob(built["output_files"]["leaker"]["digest"]))
        staged.chmod(0o755)

        # Control: run the binary where the undeclared file exists. It must find the file.
        control_exit = subprocess.run([str(staged)], cwd=str(ws_fault), capture_output=True).returncode

        # Inside the scratch directory: relative lookup, then an absolute path to the same file.
        _, rel_res = engine.execute_action(
            name="leak_test.run_relative",
            declared_inputs=["leaker"],
            argv=["{SANDBOX_DIR}/leaker"],
            env={},
            declared_outputs=[],
            toolchain={},
        )
        _, abs_res = engine.execute_action(
            name="leak_test.run_absolute",
            declared_inputs=["leaker"],
            argv=["{SANDBOX_DIR}/leaker", str(token)],
            env={},
            declared_outputs=[],
            toolchain={},
        )
        rel_exit, abs_exit = rel_res["exit_code"], abs_res["exit_code"]

        print(f"Control, run beside the undeclared file: exit {control_exit}")
        print(f"Relative read inside the scratch sandbox: exit {rel_exit} ({'blocked: file never materialized' if rel_exit == 42 else 'UNEXPECTED'})")
        print(f"Absolute read inside the scratch sandbox: exit {abs_exit} ({'NOT blocked: a scratch directory is not a mount namespace' if abs_exit == 0 else 'UNEXPECTED'})")
        if (control_exit, rel_exit, abs_exit) != (0, 42, 0):
            failures.append("pass 4 exit codes differ from the measured expectation (0, 42, 0)")

    if failures:
        print("\nFAILED: " + "; ".join(failures))
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
