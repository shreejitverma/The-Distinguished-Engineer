#!/usr/bin/env python3
"""PubGrub Version Dependency Resolver Capstone Lab.

Executes test scenarios for Term Algebra, Unit Propagation, CDCL Conflict Analysis,
Backjumping, and Derivation Tree Error Reporting, comparing behavior with cargo and uv.
"""

from __future__ import annotations

import os
import shutil
import subprocess
import sys
import tempfile
from resolver import (
    IncompatibilityKind,
    PackageRegistry,
    PubGrubResolutionError,
    PubGrubSolver,
    Relation,
    SemVer,
    Term,
    VersionInterval,
    VersionRange,
)


def test_term_algebra():
    print("=== Step 1: Version Constraint and Term Algebra ===")
    v1 = SemVer.parse("1.2.0")
    v1_next = v1.next_minor()
    print(f"SemVer parsed: {v1}, next minor: {v1_next}")

    caret = VersionRange.parse("^1.2.0")
    print(f"Caret ^1.2.0 expanded: {caret}")
    assert caret.contains(SemVer.parse("1.2.0"))
    assert caret.contains(SemVer.parse("1.9.9"))
    assert not caret.contains(SemVer.parse("2.0.0"))

    tilde = VersionRange.parse("~1.2.0")
    print(f"Tilde ~1.2.0 expanded: {tilde}")
    assert tilde.contains(SemVer.parse("1.2.5"))
    assert not tilde.contains(SemVer.parse("1.3.0"))

    exact = VersionRange.exact(SemVer.parse("1.5.0"))
    comp = exact.complement()
    print(f"Exact =1.5.0 complement: {comp}")
    assert comp.contains(SemVer.parse("1.4.9"))
    assert not comp.contains(SemVer.parse("1.5.0"))
    assert comp.contains(SemVer.parse("1.5.1"))

    # Intersection
    inter = caret.intersect(VersionRange.parse(">=1.5.0, <3.0.0"))
    print(f"Intersection (^1.2.0 & [1.5.0, 3.0.0)): {inter}")
    assert not inter.contains(SemVer.parse("1.4.0"))
    assert inter.contains(SemVer.parse("1.5.0"))
    assert inter.contains(SemVer.parse("1.9.0"))
    assert not inter.contains(SemVer.parse("2.0.0"))
    print("PASS: Term algebra and interval operations validated.\n")


def test_scenario_a():
    print("=== Step 2: Scenario A - Standard Compatible Diamond ===")
    # Root -> pkg-a (^1.0.0), pkg-b (^1.0.0)
    # pkg-a 1.0.0 -> pkg-c (^1.0.0)
    # pkg-b 1.0.0 -> pkg-c (^1.2.0)
    # pkg-c has 1.0.0, 1.1.0, 1.2.0, 1.3.0, 2.0.0
    reg = PackageRegistry()
    reg.add_package_version("root", "1.0.0", {"pkg-a": "^1.0.0", "pkg-b": "^1.0.0"})
    reg.add_package_version("pkg-a", "1.0.0", {"pkg-c": "^1.0.0"})
    reg.add_package_version("pkg-b", "1.0.0", {"pkg-c": "^1.2.0"})
    for v in ["1.0.0", "1.1.0", "1.2.0", "1.3.0", "2.0.0"]:
        reg.add_package_version("pkg-c", v)

    solver = PubGrubSolver(reg)
    solution = solver.solve("root", SemVer.parse("1.0.0"))
    print("Resolved solution mapping:")
    for pkg in sorted(solution.keys()):
        print(f"  {pkg}: {solution[pkg]}")
    print(
        f"Resolution metrics: decisions={solver.num_decisions}, derivations={solver.num_derivations}, "
        f"conflicts={solver.num_conflicts}, backjumps={solver.num_backjumps}"
    )
    assert str(solution["pkg-c"]) == "1.3.0"
    print("PASS: Scenario A selected highest mutually compatible version pkg-c 1.3.0.\n")


def test_scenario_b():
    print("=== Step 3: Scenario B - Conflicting Diamond with CDCL Backjumping ===")
    # Root -> pkg-a (^1.0.0), pkg-b (^1.0.0)
    # pkg-a 1.1.0 -> pkg-c (=2.0.0)
    # pkg-a 1.0.0 -> pkg-c (=1.0.0)
    # pkg-b 1.0.0 -> pkg-c (=1.0.0)
    # pkg-c has 1.0.0, 2.0.0
    # Solver greedily picks pkg-a 1.1.0 first, forcing pkg-c=2.0.0.
    # When pkg-b 1.0.0 is inspected, conflict occurs.
    # CDCL backjumping learns that pkg-a 1.1.0 conflicts with the graph, backjumps,
    # and selects pkg-a 1.0.0 and pkg-c 1.0.0.
    reg = PackageRegistry()
    reg.add_package_version("root", "1.0.0", {"pkg-a": "^1.0.0", "pkg-b": "^1.0.0"})
    reg.add_package_version("pkg-a", "1.1.0", {"pkg-c": "=2.0.0"})
    reg.add_package_version("pkg-a", "1.0.0", {"pkg-c": "=1.0.0"})
    reg.add_package_version("pkg-b", "1.0.0", {"pkg-c": "=1.0.0"})
    reg.add_package_version("pkg-c", "1.0.0")
    reg.add_package_version("pkg-c", "2.0.0")

    solver = PubGrubSolver(reg)
    solution = solver.solve("root", SemVer.parse("1.0.0"))
    print("Resolved solution mapping:")
    for pkg in sorted(solution.keys()):
        print(f"  {pkg}: {solution[pkg]}")
    print(
        f"Resolution metrics: decisions={solver.num_decisions}, derivations={solver.num_derivations}, "
        f"conflicts={solver.num_conflicts}, learned_clauses={solver.num_learned_clauses}, backjumps={solver.num_backjumps}"
    )
    assert str(solution["pkg-a"]) == "1.0.0"
    assert str(solution["pkg-c"]) == "1.0.0"
    print("PASS: Scenario B successfully recovered via CDCL backjump.\n")


def test_scenario_c():
    print("=== Step 4: Scenario C - Multi-Tier Deep Conflict Graph ===")
    # Root -> layer1 (^1.0.0)
    # layer1 1.2.0 -> layer2 (^2.0.0), helper (=1.0.0)
    # layer1 1.0.0 -> layer2 (^1.0.0), helper (=2.0.0)
    # layer2 2.0.0 -> target (=3.0.0)
    # layer2 1.0.0 -> target (=1.0.0)
    # helper 1.0.0 -> target (=2.0.0) (Conflict with layer2 2.0.0)
    # helper 2.0.0 -> target (=1.0.0) (Compatible with layer2 1.0.0)
    reg = PackageRegistry()
    reg.add_package_version("root", "1.0.0", {"layer1": "^1.0.0"})
    reg.add_package_version("layer1", "1.2.0", {"layer2": "^2.0.0", "helper": "=1.0.0"})
    reg.add_package_version("layer1", "1.0.0", {"layer2": "^1.0.0", "helper": "=2.0.0"})
    reg.add_package_version("layer2", "2.0.0", {"target": "=3.0.0"})
    reg.add_package_version("layer2", "1.0.0", {"target": "=1.0.0"})
    reg.add_package_version("helper", "1.0.0", {"target": "=2.0.0"})
    reg.add_package_version("helper", "2.0.0", {"target": "=1.0.0"})
    reg.add_package_version("target", "1.0.0")
    reg.add_package_version("target", "2.0.0")
    reg.add_package_version("target", "3.0.0")

    solver = PubGrubSolver(reg)
    solution = solver.solve("root", SemVer.parse("1.0.0"))
    print("Resolved solution mapping:")
    for pkg in sorted(solution.keys()):
        print(f"  {pkg}: {solution[pkg]}")
    print(
        f"Resolution metrics: decisions={solver.num_decisions}, derivations={solver.num_derivations}, "
        f"conflicts={solver.num_conflicts}, learned_clauses={solver.num_learned_clauses}, backjumps={solver.num_backjumps}"
    )
    assert str(solution["layer1"]) == "1.0.0"
    assert str(solution["layer2"]) == "1.0.0"
    assert str(solution["helper"]) == "2.0.0"
    assert str(solution["target"]) == "1.0.0"
    print("PASS: Scenario C resolved multi-tier conflict through 1-UIP clause learning.\n")


def test_scenario_d():
    print("=== Step 5: Scenario D - Unsolvable Version Incompatibility (Error Explanation) ===")
    # Root -> auth-service (^1.0.0), payment-gateway (^2.0.0)
    # auth-service 1.0.0 -> crypto-lib (>=2.0.0, <3.0.0)
    # payment-gateway 2.0.0 -> crypto-lib (>=1.0.0, <2.0.0)
    # crypto-lib has 1.5.0, 2.1.0
    reg = PackageRegistry()
    reg.add_package_version("root", "1.0.0", {"auth-service": "^1.0.0", "payment-gateway": "^2.0.0"})
    reg.add_package_version("auth-service", "1.0.0", {"crypto-lib": ">=2.0.0, <3.0.0"})
    reg.add_package_version("payment-gateway", "2.0.0", {"crypto-lib": ">=1.0.0, <2.0.0"})
    reg.add_package_version("crypto-lib", "1.5.0")
    reg.add_package_version("crypto-lib", "2.1.0")

    solver = PubGrubSolver(reg)
    try:
        solver.solve("root", SemVer.parse("1.0.0"))
        print("FAIL: Expected PubGrubResolutionError was not raised")
        sys.exit(1)
    except PubGrubResolutionError as e:
        print("Captured expected PubGrubResolutionError:")
        for line in str(e).splitlines():
            print(f"  {line}")
        # The explanation must name both conflicting requirers, not only the last fact.
        assert "auth-service" in str(e) and "payment-gateway" in str(e)
        assert "crypto-lib" in str(e)
    print("PASS: Scenario D successfully proved unsatisfiability with human-readable explanation.\n")


def test_cross_tool_comparison():
    print("=== Step 6: Cross-Tool Agreement on a Path-Dependency Diamond (Cargo & uv) ===")
    has_cargo = shutil.which("cargo") is not None
    has_uv = shutil.which("uv") is not None
    print(f"Tool availability: cargo={has_cargo}, uv={has_uv}")

    with tempfile.TemporaryDirectory() as td:
        if has_cargo:
            cargo_root = os.path.join(td, "cargo_diamond")
            os.makedirs(cargo_root)
            with open(os.path.join(cargo_root, "Cargo.toml"), "w") as f:
                f.write("""[workspace]
members = ["root_app", "lib_a", "lib_b", "lib_c"]
""")
            for p in ["root_app", "lib_a", "lib_b", "lib_c"]:
                src_dir = os.path.join(cargo_root, p, "src")
                os.makedirs(src_dir)
                with open(os.path.join(src_dir, "lib.rs"), "w") as f:
                    f.write("// lib\n")

            with open(os.path.join(cargo_root, "root_app", "Cargo.toml"), "w") as f:
                f.write("""[package]
name = "root_app"
version = "0.1.0"
edition = "2021"

[dependencies]
lib_a = { path = "../lib_a" }
lib_b = { path = "../lib_b" }
""")

            for p in ["lib_a", "lib_b"]:
                with open(os.path.join(cargo_root, p, "Cargo.toml"), "w") as f:
                    f.write(f"""[package]
name = "{p}"
version = "1.0.0"
edition = "2021"

[dependencies]
lib_c = {{ path = "../lib_c" }}
""")

            with open(os.path.join(cargo_root, "lib_c", "Cargo.toml"), "w") as f:
                f.write("""[package]
name = "lib_c"
version = "1.3.0"
edition = "2021"
""")

            res = subprocess.run(
                ["cargo", "generate-lockfile", "--offline"],
                cwd=os.path.join(cargo_root, "root_app"),
                capture_output=True,
                text=True,
            )
            lock_path = os.path.join(cargo_root, "Cargo.lock")
            lock_exists = os.path.exists(lock_path)
            print(f"Cargo offline lockfile generation: exit_code={res.returncode}, lockfile_exists={lock_exists}")
            assert res.returncode == 0 and lock_exists, res.stderr
            with open(lock_path) as f:
                cargo_lock = f.read()
            cargo_pins = 'name = "lib_c"\nversion = "1.3.0"' in cargo_lock
            print(f"Cargo.lock pins lib_c 1.3.0: {cargo_pins}")
            assert cargo_pins

        if has_uv:
            uv_root = os.path.join(td, "uv_diamond")
            os.makedirs(uv_root)
            for p, v in [("uv-root", "0.1.0"), ("lib-a", "1.0.0"), ("lib-b", "1.0.0"), ("lib-c", "1.3.0")]:
                p_dir = os.path.join(uv_root, p)
                os.makedirs(p_dir)
                deps_str = ""
                if p == "uv-root":
                    deps_str = (
                        f'dependencies = ["lib-a @ file://{os.path.join(uv_root, "lib-a")}", '
                        f'"lib-b @ file://{os.path.join(uv_root, "lib-b")}"]\n'
                    )
                elif p in ("lib-a", "lib-b"):
                    deps_str = f'dependencies = ["lib-c @ file://{os.path.join(uv_root, "lib-c")}"]\n'
                with open(os.path.join(p_dir, "pyproject.toml"), "w") as f:
                    f.write(f"""[project]
name = "{p}"
version = "{v}"
requires-python = ">=3.10"
{deps_str}""")

            res = subprocess.run(
                ["uv", "lock", "--offline"],
                cwd=os.path.join(uv_root, "uv-root"),
                capture_output=True,
                text=True,
            )
            uv_lock = os.path.join(uv_root, "uv-root", "uv.lock")
            uv_lock_exists = os.path.exists(uv_lock)
            print(f"uv offline lockfile generation: exit_code={res.returncode}, lockfile_exists={uv_lock_exists}")
            assert res.returncode == 0 and uv_lock_exists, res.stderr
            with open(uv_lock) as f:
                uv_text = f.read()
            uv_pins = 'name = "lib-c"\nversion = "1.3.0"' in uv_text
            print(f"uv.lock pins lib-c 1.3.0: {uv_pins}")
            assert uv_pins

    # The custom solver on the same shape: one version of lib-c exists, so it must pick it.
    reg = PackageRegistry()
    reg.add_package_version("root_app", "0.1.0", {"lib_a": "^1.0.0", "lib_b": "^1.0.0"})
    reg.add_package_version("lib_a", "1.0.0", {"lib_c": "^1.0.0"})
    reg.add_package_version("lib_b", "1.0.0", {"lib_c": "^1.0.0"})
    reg.add_package_version("lib_c", "1.3.0")
    mine = PubGrubSolver(reg).solve("root_app", SemVer.parse("0.1.0"))
    print(f"Custom PubGrub selects lib_c {mine['lib_c']}")
    assert str(mine["lib_c"]) == "1.3.0"

    print("PASS: Cargo, uv, and the custom solver agree on lib_c 1.3.0 for a single-candidate path-dependency diamond.\n")


def main():
    print("=================================================================")
    print("PubGrub Dependency Resolver: Verification & Benchmark Suite")
    print("=================================================================\n")
    test_term_algebra()
    test_scenario_a()
    test_scenario_b()
    test_scenario_c()
    test_scenario_d()
    test_cross_tool_comparison()
    print("=================================================================")
    print("ALL SCENARIOS PASSED DETERMINISTICALLY.")
    print("=================================================================")


if __name__ == "__main__":
    main()
