"""Behavior tests for tools/check_manifest.py and the lab-tree vendoring exemption in tools/audit_vault.py.

Run `python3 -m unittest discover tools/tests`.
"""

import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

TOOLS_DIR = Path(__file__).resolve().parent.parent
MANIFEST_TOOL = TOOLS_DIR / "check_manifest.py"
AUDIT_TOOL = TOOLS_DIR / "audit_vault.py"
BOOK = "18-Developer-Toolchain"
HEADER = "order\tpillar_label\tpillar_title\tnote_id\tkind\tpath"


def note(kind: str) -> str:
    return f"---\ntype: {kind}\ntrack: [sde]\nlevel:\nstatus: seed\nlast_reviewed:\nsources: []\n---\n\n# Note\n"


NOTES = {
    "README.md": "moc",
    "00-Program-Execution/README.md": "moc",
    "00-Program-Execution/ELF-and-Mach-O.md": "concept",
    "00-Program-Execution/Drill-Program-Execution-Broken-Rpath.md": "problem",
}


def rows(notes: dict[str, str]) -> list[str]:
    return [f"{i}\t00\tProgram Execution\t{p[:-3]}\t{k}\t{p}" for i, (p, k) in enumerate(notes.items(), start=1)]


class ManifestTest(unittest.TestCase):
    def make_repo(self, notes: dict[str, str], manifest_lines: list[str] | None) -> Path:
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        repo = Path(tmp.name)
        for rel, kind in notes.items():
            path = repo / BOOK / rel
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(note(kind))
        if manifest_lines is not None:
            (repo / BOOK / "manifest.tsv").write_text("\n".join(manifest_lines) + "\n")
        subprocess.run(["git", "init", "-q", str(repo)], check=True)
        subprocess.run(["git", "-C", str(repo), "add", "."], check=True)
        return repo

    def run_tool(self, repo: Path) -> subprocess.CompletedProcess:
        return subprocess.run([sys.executable, str(MANIFEST_TOOL), "--repo", str(repo), "--book", BOOK],
                              capture_output=True, text=True)

    def test_complete_manifest_passes(self):
        result = self.run_tool(self.make_repo(NOTES, [HEADER, *rows(NOTES)]))
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertIn("result: PASS", result.stdout)

    def test_missing_book_folder_fails(self):
        result = self.run_tool(self.make_repo({}, None))
        self.assertEqual(result.returncode, 1)
        self.assertIn("does not exist", result.stdout)

    def test_missing_manifest_fails(self):
        result = self.run_tool(self.make_repo(NOTES, None))
        self.assertEqual(result.returncode, 1)
        self.assertIn("manifest.tsv is missing", result.stdout)

    def test_unlisted_note_fails(self):
        listed = dict(list(NOTES.items())[:-1])
        result = self.run_tool(self.make_repo(NOTES, [HEADER, *rows(listed)]))
        self.assertEqual(result.returncode, 1)
        self.assertIn("Drill-Program-Execution-Broken-Rpath.md is not in manifest.tsv", result.stdout)

    def test_row_for_missing_note_fails(self):
        extra = {**NOTES, "00-Program-Execution/Ghost.md": "concept"}
        result = self.run_tool(self.make_repo(NOTES, [HEADER, *rows(extra)]))
        self.assertEqual(result.returncode, 1)
        self.assertIn("Ghost.md is not a tracked note", result.stdout)

    def test_duplicate_row_and_order_gap_fail(self):
        lines = rows(NOTES)
        lines.append(lines[1].replace("2\t", "6\t", 1))
        result = self.run_tool(self.make_repo(NOTES, [HEADER, *lines]))
        self.assertEqual(result.returncode, 1)
        self.assertIn("listed more than once", result.stdout)
        self.assertIn("expected 5", result.stdout)

    def test_kind_must_match_frontmatter_type(self):
        lines = rows(NOTES)
        lines[2] = lines[2].replace("\tconcept\t", "\tplaybook\t")
        result = self.run_tool(self.make_repo(NOTES, [HEADER, *lines]))
        self.assertEqual(result.returncode, 1)
        self.assertIn("does not match frontmatter type 'concept'", result.stdout)

    def test_wrong_header_fails(self):
        result = self.run_tool(self.make_repo(NOTES, ["order\tpath", *rows(NOTES)]))
        self.assertEqual(result.returncode, 1)
        self.assertIn("header must be", result.stdout)

    def test_markdown_in_the_lab_tree_is_not_a_note(self):
        # A Rust crate's README.md (named by its Cargo.toml) under code/ is lab content; counting it as a note made
        # every note in the same wave fail the manifest check (2026-11-29, capstone_polyglot_packaging).
        repo = self.make_repo(NOTES, [HEADER, *rows(NOTES)])
        readme = repo / BOOK / "code/11-Arena-and-Capstones/capstone_polyglot_packaging/crates/tensor-core/README.md"
        readme.parent.mkdir(parents=True)
        readme.write_text("# tensor-core\n\nA crate readme with no frontmatter.\n")
        subprocess.run(["git", "-C", str(repo), "add", "."], check=True)
        result = self.run_tool(repo)
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertIn(f"{len(NOTES)} rows, {len(NOTES)} tracked notes", result.stdout)

    def test_the_lab_tree_entry_note_is_still_required(self):
        # code/README.md is the lab tree's own MOC and stays in the manifest; only files inside a lab are exempt.
        notes = {**NOTES, "code/README.md": "moc"}
        result = self.run_tool(self.make_repo(notes, [HEADER, *rows(NOTES)]))
        self.assertEqual(result.returncode, 1, result.stdout)
        self.assertIn("code/README.md is not in manifest.tsv", result.stdout)
        result = self.run_tool(self.make_repo(notes, [HEADER, *rows(notes)]))
        self.assertEqual(result.returncode, 0, result.stdout)

    def test_a_note_outside_the_lab_tree_is_still_required(self):
        # Only Markdown inside a lab (code/<pillar>/<lab>/...) is exempt: a note whose file or folder name merely
        # contains "code", a nested code/ folder inside a pillar, and a pillar-level note under code/ all count.
        for extra in ("00-Program-Execution/code-Signing.md", "00-Program-Execution/code/Note.md",
                      "code-Signing/Note.md", "code/05-Profiling/README.md"):
            with self.subTest(extra=extra):
                notes = {**NOTES, extra: "concept"}
                result = self.run_tool(self.make_repo(notes, [HEADER, *rows(NOTES)]))
                self.assertEqual(result.returncode, 1, result.stdout)
                self.assertIn(f"{extra} is not in manifest.tsv", result.stdout)

    def test_archived_notes_are_not_required(self):
        notes = {**NOTES, "00-Program-Execution/_archive/Old.md": "concept"}
        result = self.run_tool(self.make_repo(notes, [HEADER, *rows(NOTES)]))
        self.assertEqual(result.returncode, 0, result.stdout)


class LabTreeVendoringTest(unittest.TestCase):
    def test_lab_cargo_toml_is_not_a_vendored_repo(self):
        with tempfile.TemporaryDirectory() as tmp:
            repo = Path(tmp)
            files = {
                f"{BOOK}/README.md": note("moc"),
                f"{BOOK}/code/version-control/mini_git/Cargo.toml": "[package]\nname = \"mini_git\"\n",
                "Imported/thing/Cargo.toml": "[package]\nname = \"thing\"\n",
            }
            for rel, text in files.items():
                (repo / rel).parent.mkdir(parents=True, exist_ok=True)
                (repo / rel).write_text(text)
            subprocess.run(["git", "init", "-q", str(repo)], check=True)
            subprocess.run(["git", "-C", str(repo), "add", "."], check=True)
            subprocess.run(["git", "-C", str(repo), "-c", "user.name=t", "-c", "user.email=t@example.com",
                            "commit", "-q", "--no-gpg-sign", "-m", "fixture"], check=True)
            out = subprocess.run([sys.executable, str(AUDIT_TOOL), "--repo", str(repo), "--out", "-", "--json"],
                                 capture_output=True, text=True, check=True).stdout
            self.assertEqual(json.loads(out)["vendored_dirs"], 1)

    def test_markdown_inside_a_lab_is_not_audited_as_a_note(self):
        # A crate README.md inside a lab has no frontmatter, no inbound links, and sits in folders without entry notes;
        # it must not count as an orphan, a note without frontmatter, an invalid status, or a folder without README.
        # A note-like file outside a lab (directly in a pillar folder) still does.
        with tempfile.TemporaryDirectory() as tmp:
            repo = Path(tmp)
            files = {
                "README.md": f"# Vault\n\n[book]({BOOK}/README.md)\n",
                f"{BOOK}/README.md": note("moc") + "\n[code](code/README.md)\n",
                f"{BOOK}/code/README.md": note("moc"),
                f"{BOOK}/code/11-Arena/capstone_polyglot/crates/tensor-core/README.md": "# tensor-core\n",
                f"{BOOK}/code/11-Arena/capstone_polyglot/crates/tensor-core/Cargo.toml": "[package]\nname = \"t\"\n",
            }
            for rel, text in files.items():
                (repo / rel).parent.mkdir(parents=True, exist_ok=True)
                (repo / rel).write_text(text)
            subprocess.run(["git", "init", "-q", str(repo)], check=True)
            subprocess.run(["git", "-C", str(repo), "add", "."], check=True)
            subprocess.run(["git", "-C", str(repo), "-c", "user.name=t", "-c", "user.email=t@example.com",
                            "commit", "-q", "--no-gpg-sign", "-m", "fixture"], check=True)

            def audit() -> dict:
                out = subprocess.run([sys.executable, str(AUDIT_TOOL), "--repo", str(repo), "--out", "-", "--json"],
                                     capture_output=True, text=True, check=True).stdout
                return json.loads(out)

            s = audit()
            for key in ("orphans", "no_frontmatter", "invalid_status", "folders_without_readme"):
                self.assertEqual(s[key], 0, key)
            stray = repo / BOOK / "code/Stray-Note.md"
            stray.write_text("# stray\n")
            subprocess.run(["git", "-C", str(repo), "add", "."], check=True)
            s = audit()
            self.assertEqual(s["no_frontmatter"], 1)
            self.assertEqual(s["orphans"], 1)
            pillar_note = repo / BOOK / "code/11-Arena/Stray.md"
            pillar_note.write_text("# pillar stray\n")
            subprocess.run(["git", "-C", str(repo), "add", "."], check=True)
            s = audit()
            self.assertEqual(s["no_frontmatter"], 2)
            self.assertEqual(s["orphans"], 2)


if __name__ == "__main__":
    unittest.main()
