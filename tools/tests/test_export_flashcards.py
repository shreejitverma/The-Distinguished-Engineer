"""Behavior tests for tools/export_flashcards.py: run `python3 -m unittest discover tools/tests`."""

import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

TOOLS_DIR = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(TOOLS_DIR))
import export_flashcards as ef  # noqa: E402

TOOL = TOOLS_DIR / "export_flashcards.py"
FRONTMATTER = "---\ntype: concept\ntrack: [sde]\nlevel:\nstatus: solid\nlast_reviewed:\nsources: []\n---\n\n# Note\n\n"


def cards(text: str) -> ef.Parsed:
    return ef.parse_note("Book/01-Ch/Note.md", FRONTMATTER + text)


def one(text: str) -> ef.Card:
    parsed = cards(text)
    if len(parsed.cards) != 1 or parsed.problems:
        raise AssertionError(f"expected one card and no problems, got {parsed}")
    return parsed.cards[0]


class VariantTest(unittest.TestCase):
    def test_nested_answer_with_follow_up(self):
        c = one("> [!question] L5: What is `$$` in `( )`?\n>\n> > [!success]- Answer\n> > The parent PID.\n"
                "> > Second line.\n> >\n> > Follow-up: And `$BASHPID`?\n")
        self.assertEqual((c.variant, c.level), ("nested", "L5"))
        self.assertEqual(c.front, "L5: What is `$$` in `( )`?")
        self.assertEqual(c.back, "The parent PID.\nSecond line.\n\nFollow-up: And `$BASHPID`?")

    def test_question_body_lines_go_to_the_front(self):
        c = one("> [!question] L6: Predict the output.\n>\n> ```bash\n> echo $((1+1))\n> ```\n>\n"
                "> > [!success]- Answer\n> > `2`\n")
        self.assertEqual(c.front, "L6: Predict the output.\n\n```bash\necho $((1+1))\n```")
        self.assertEqual(c.back, "`2`")

    def test_answer_deeper_than_one_level_below_a_quoted_body(self):
        c = one("> [!question] L5: Predict the output of this call.\n>\n> > ```python\n> > pick([1, 2])\n> > ```\n"
                "> >\n> > > [!success]- Answer\n> > > It returns `1`.\n")
        self.assertEqual(c.variant, "nested")
        self.assertEqual(c.front, "L5: Predict the output of this call.\n\n```python\npick([1, 2])\n```")
        self.assertEqual(c.back, "It returns `1`.")

    def test_body_and_answer_quoted_deeper_than_their_callout_lose_every_marker(self):
        c = one("> [!question] L5: Predict.\n>\n> > ```bash\n> > echo hi\n> > ```\n>\n> > [!success]- Answer\n"
                "> > > ```text\n> > > hi\n> > > ```\n")
        self.assertEqual(c.front, "L5: Predict.\n\n```bash\necho hi\n```")
        self.assertEqual(c.back, "```text\nhi\n```")
        self.assertEqual(ef.to_html(c.front), "L5: Predict.<br><pre><code>echo hi</code></pre>")

    def test_sibling_and_prose_answers_quoted_deeper_lose_every_marker(self):
        sibling = one("> [!question] L5: Why?\n> > Quoted body.\n\n> [!success]- Answer\n> > Quoted back.\n")
        self.assertEqual((sibling.variant, sibling.front, sibling.back), ("sibling", "L5: Why?\nQuoted body.", "Quoted back."))
        prose = one("**Why?**\n\n> [!success]- Answer\n> > Quoted back.\n>\n> > Second para.\n")
        self.assertEqual((prose.variant, prose.back), ("prose", "Quoted back.\n\nSecond para."))

    def test_lazy_continuation_lines_stay_in_the_back(self):
        c = one("> [!question] L8+: Design it.\n>\n> > [!success]- Answer\n> > 1. **Baseline:** do this.\n"
                "> Measure first.\n> 2. **Rollout:** canary.\n")
        self.assertEqual(c.level, "L8+")
        self.assertEqual(c.back, "1. **Baseline:** do this.\nMeasure first.\n2. **Rollout:** canary.")

    def test_inline_answer_at_the_question_depth(self):
        c = one("> [!question] 2. A tarball contains `configure`.\n> Is that a finding?\n> [!success]- Answer\n"
                "> Not by itself.\n")
        self.assertEqual(c.variant, "inline")
        self.assertEqual(c.front, "2. A tarball contains `configure`.\nIs that a finding?")
        self.assertEqual(c.back, "Not by itself.")

    def test_sibling_answer_after_blank_lines(self):
        for prefix in ("> ", "> > "):
            with self.subTest(prefix=prefix):
                c = one(f"> [!question] Question 1 (L5)\n> Why does it fail?\n\n{prefix}[!success]- Answer:\n"
                        f"{prefix}Because of the header.\n")
                self.assertEqual((c.variant, c.level), ("sibling", "L5"))
                self.assertEqual(c.front, "Question 1 (L5)\nWhy does it fail?")
                self.assertEqual(c.back, "Because of the header.")

    def test_folded_question_without_answer_callout_is_a_problem(self):
        for text in ("> [!question]- Why can a DFA not match balanced parentheses?\n> It has finitely many states.\n",
                     "> [!question]- Self-test\n> 1. **Q?**\n>    *Answer*: A.\n"):
            with self.subTest(text=text):
                parsed = cards(text)
                self.assertEqual(parsed.cards, [])
                self.assertEqual(parsed.problems, ["Book/01-Ch/Note.md:12: question callout has no answer callout"])

    def test_prose_question_with_a_bold_line(self):
        c = one("## Interview Questions\n\n### L5\n\n**Q1. Why one shadow byte per 8 bytes?**\n\n"
                "> [!success]- Answer\n> Alignment.\n")
        self.assertEqual((c.variant, c.level, c.front, c.back),
                         ("prose", "L5", "**Q1. Why one shadow byte per 8 bytes?**", "Alignment."))

    def test_prose_questions_in_a_numbered_list(self):
        parsed = cards("### L5\n\n1. What is `pull_request_target`?\n\n   > [!success]- Answer\n   > It runs with secrets.\n\n"
                       "2. Predict the output.\n   A workflow runs `echo`.\n\n   > [!success]- Answer\n   > `hello`\n")
        self.assertEqual(parsed.problems, [])
        self.assertEqual([(c.front, c.back) for c in parsed.cards],
                         [("1. What is `pull_request_target`?", "It runs with secrets."),
                          ("2. Predict the output.\n   A workflow runs `echo`.", "`hello`")])

    def test_a_per_question_heading_titles_the_card_but_a_group_heading_does_not(self):
        parsed = cards("### L6: Systems Internals\n\nFirst question?\n\n> [!success]- Answer\n> One.\n\n"
                       "Second question?\n\n> [!success]- Answer\n> Two.\n\n"
                       "#### Question 3 (Level 7): The key function\nWhat is it?\n\n> [!success]- Answer\n> Three.\n\n"
                       "#### Question 4: Only a heading?\n\n> [!success]- Answer\n> Four.\n")
        self.assertEqual(parsed.problems, [])
        self.assertEqual([(c.front, c.level) for c in parsed.cards],
                         [("First question?", "L6"), ("Second question?", "L6"),
                          ("**Question 3 (Level 7): The key function**\n\nWhat is it?", "L7"),
                          ("**Question 4: Only a heading?**", "L6")])

    def test_prose_front_keeps_fenced_code_with_hash_lines(self):
        c = one("## Interview Questions\n\nPredict the output:\n\n```bash\n# not a heading\necho hi\n```\n\n"
                "> [!success]- Answer\n> `hi`\n")
        self.assertEqual(c.front, "Predict the output:\n\n```bash\n# not a heading\necho hi\n```")

    def test_drill_solutions_are_skipped(self):
        parsed = cards("## 4. Model Solution\n\n> [!success]- Solution: Root Cause\n> Long remediation.\n")
        self.assertEqual((parsed.cards, parsed.problems, parsed.skipped_solutions), ([], [], 1))

    def test_bare_level_title_is_dropped_from_the_front(self):
        c = one("> [!question] L6\n> Predict the output.\n>\n> > [!success]- Answer\n> > 42\n")
        self.assertEqual((c.front, c.level), ("Predict the output.", "L6"))

    def test_level_is_not_read_from_prose_mentions(self):
        c = one("> [!question] What does the L3 cache hold?\n>\n> > [!success]- Answer\n> > Lines.\n")
        self.assertIsNone(c.level)

    def test_question_without_answer_and_empty_answer_are_problems(self):
        parsed = cards("> [!question] L5: Orphan?\n\nText.\n\n> [!question] L5: Empty?\n>\n> > [!success]- Answer\n> >\n")
        self.assertEqual(parsed.cards, [])
        self.assertEqual(parsed.problems, ["Book/01-Ch/Note.md:12: question callout has no answer callout",
                                           "Book/01-Ch/Note.md:16: answer callout is empty"])

    def test_two_questions_in_one_blockquote(self):
        parsed = cards("> [!question] L5: One?\n> > [!success]- Answer\n> > A.\n> [!question] L6: Two?\n"
                       "> > [!success]- Answer\n> > B.\n")
        self.assertEqual([(c.front, c.back, c.level) for c in parsed.cards], [("L5: One?", "A.", "L5"),
                                                                              ("L6: Two?", "B.", "L6")])

    def test_callouts_inside_fenced_code_are_ignored(self):
        parsed = cards("```markdown\n> [!question] L5: Template?\n> > [!success]- Answer\n> > X.\n```\n")
        self.assertEqual((parsed.cards, parsed.problems), ([], []))


class RenderTest(unittest.TestCase):
    def test_escaping_and_inline_markup(self):
        self.assertEqual(ef.to_html('a < b && c > "d"\tz'), "a &lt; b &amp;&amp; c &gt; &quot;d&quot;&#9;z")
        self.assertEqual(ef.to_html("**Use `<T>` & [[Note\\|Alias]] or [[Other]]**"),
                         "<b>Use <code>&lt;T&gt;</code> &amp; Alias or Other</b>")
        self.assertEqual(ef.to_html("``a`b``"), "<code>a`b</code>")

    def test_newlines_paragraphs_and_code_blocks(self):
        md = "Line one\nLine two\n\nPara\n```bash\nif [ \"$a\" ]; then\n\techo <x>\nfi\n```\nAfter\n"
        self.assertEqual(ef.to_html(md),
                         "Line one<br>Line two<br><br>Para<pre><code>if [ &quot;$a&quot; ]; then<br>&#9;echo &lt;x&gt;<br>"
                         "fi</code></pre>After")

    def test_indented_lines_are_text_not_code(self):
        self.assertEqual(ef.to_html("1. **Step:**\n\n    - nested item"), "1. <b>Step:</b><br><br>    - nested item")
        self.assertEqual(ef.to_html("1. First sentence.\nSecond sentence.\n\n    - sub-item"),
                         "1. First sentence.<br>Second sentence.<br><br>    - sub-item")

    def test_bold_and_code_spans_wrap_across_lines_of_one_paragraph_only(self):
        self.assertEqual(ef.to_html("**First sentence.\nSecond sentence.**"), "<b>First sentence.<br>Second sentence.</b>")
        self.assertEqual(ef.to_html("Run `make\nall` now."), "Run <code>make<br>all</code> now.")
        self.assertEqual(ef.to_html("**a\n\nb**"), "**a<br><br>b**")
        self.assertEqual(ef.to_html("**a\n```\nx\n```\nb**"), "**a<pre><code>x</code></pre>b**")


def git(repo: Path, *args: str) -> None:
    subprocess.run(["git", "-C", str(repo), *args], check=True, capture_output=True)


QA = "> [!question] {q}\n>\n> > [!success]- Answer\n> > {a}\n\n"


class ExportTest(unittest.TestCase):
    def make_repo(self, files: dict[str, str]) -> Path:
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        repo = Path(tmp.name)
        for rel, text in files.items():
            (repo / rel).parent.mkdir(parents=True, exist_ok=True)
            (repo / rel).write_text(text)
        git(repo, "init", "-q")
        git(repo, "add", ".")
        return repo

    def run_tool(self, repo: Path, *args: str) -> subprocess.CompletedProcess:
        return subprocess.run([sys.executable, str(TOOL), "--repo", str(repo), *args], capture_output=True, text=True,
                              check=False)

    def book(self) -> dict[str, str]:
        return {
            "Book/README.md": FRONTMATTER + QA.format(q="L5: Root question?", a="Root."),
            "Book/02-Second/B.md": FRONTMATTER + QA.format(q="L6: B one?", a="B1."),
            "Book/01-First/Z.md": FRONTMATTER + QA.format(q="L7+: Z one?", a="Z1."),
            "Book/01-First/Sub/A.md": FRONTMATTER + QA.format(q="L5: A one?", a="A1.") + QA.format(q="A two?", a="A2."),
            "Book/01-First/_archive/Old.md": FRONTMATTER + QA.format(q="Archived?", a="X."),
            "Book/01-First/_Templates/T.md": FRONTMATTER + "> [!question] {{title}}\n",
            "Book/labs/Lab.md": FRONTMATTER + QA.format(q="Lab?", a="X."),
            "Book/code/pillar/lab/README.md": FRONTMATTER + QA.format(q="Code?", a="X."),
        }

    def test_writes_one_sorted_deck_per_chapter(self):
        repo = self.make_repo(self.book())
        (repo / "Book/01-First/Untracked.md").write_text(FRONTMATTER + QA.format(q="Untracked?", a="X."))
        out = repo / "build/flashcards"
        result = self.run_tool(repo, "Book")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(sorted(p.name for p in (out / "Book").iterdir()), ["01-First.tsv", "02-Second.tsv", "Book.tsv"])
        lines = (out / "Book/01-First.tsv").read_text().splitlines()
        self.assertEqual(lines, ["#separator:tab", "#html:true", "#tags column:3",
                                 "L5: A one?\tA1.\tBook 01-First A L5",
                                 "A two?\tA2.\tBook 01-First A",
                                 "L7+: Z one?\tZ1.\tBook 01-First Z L7+"])
        self.assertIn("L5: Root question?\tRoot.\tBook Book README L5", (out / "Book/Book.tsv").read_text())
        first = (out / "Book/01-First.tsv").read_bytes()
        self.assertEqual(self.run_tool(repo, "Book").returncode, 0)
        self.assertEqual((out / "Book/01-First.tsv").read_bytes(), first)

    def test_default_output_dir_is_build_flashcards_and_stale_decks_go(self):
        repo = self.make_repo(self.book())
        stale = repo / "build/flashcards/Book/99-Gone.tsv"
        stale.parent.mkdir(parents=True)
        stale.write_text("old\n")
        self.assertEqual(self.run_tool(repo, "Book").returncode, 0)
        self.assertTrue((repo / "build/flashcards/Book/02-Second.tsv").is_file())
        self.assertFalse(stale.exists())

    def test_check_fails_on_a_question_without_an_answer_and_writes_nothing(self):
        files = self.book()
        files["Book/02-Second/Broken.md"] = FRONTMATTER + "> [!question] L5: No answer?\n"
        repo = self.make_repo(files)
        result = self.run_tool(repo, "Book", "--check")
        self.assertEqual(result.returncode, 1, result.stdout)
        self.assertIn("FAIL Book/02-Second/Broken.md:12: question callout has no answer callout", result.stdout)
        self.assertIn("result: FAIL", result.stdout)
        self.assertFalse((repo / "build").exists())

    def test_check_passes_and_stats_count_per_book(self):
        repo = self.make_repo(self.book())
        result = self.run_tool(repo, "Book", "--check", "--stats")
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertIn("Book\t4\t4\t5\t3\t0\t0", result.stdout)
        self.assertIn("variants: nested=5, inline=0, sibling=0, prose=0", result.stdout)
        self.assertIn("result: PASS", result.stdout)

    def test_private_paths_are_skipped_and_refused(self):
        files = {
            "16-Interview-Command-Center/01-Public/Note.md": FRONTMATTER + QA.format(q="Public?", a="Yes."),
            "16-Interview-Command-Center/02-Companies/Acme.md": FRONTMATTER + QA.format(q="Private?", a="No."),
        }
        repo = self.make_repo(files)
        result = self.run_tool(repo, "16-Interview-Command-Center", "--check", "--stats")
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertIn("16-Interview-Command-Center\t1\t1\t1\t", result.stdout)
        result = self.run_tool(repo, "16-Interview-Command-Center/02-Companies", "--check")
        self.assertEqual(result.returncode, 2)
        self.assertIn("private", result.stderr)

    def test_folder_arguments_are_normalized_relative_to_the_repo(self):
        files = self.book()
        files["16-Interview-Command-Center/02-Companies/Acme.md"] = FRONTMATTER + QA.format(q="Private?", a="No.")
        repo = self.make_repo(files)
        for arg in ("./Book", "Book/", "Book/01-First/..", str(repo.resolve() / "Book")):
            with self.subTest(arg=arg):
                result = self.run_tool(repo, arg, "--check", "--stats")
                self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
                self.assertIn("Book\t4\t4\t5\t3\t0\t0", result.stdout)
        self.assertEqual(self.run_tool(repo, "./Book").returncode, 0)
        self.assertEqual(sorted(p.name for p in (repo / "build/flashcards").iterdir()), ["Book"])
        result = self.run_tool(repo, "./16-Interview-Command-Center/02-Companies", "--check")
        self.assertEqual(result.returncode, 2)
        self.assertIn("private", result.stderr)
        for arg in (".", "./", "..", "../Book", "/"):
            with self.subTest(arg=arg):
                result = self.run_tool(repo, arg)
                self.assertEqual(result.returncode, 2, result.stdout)
                self.assertIn("not a folder inside", result.stderr)
        self.assertIn("code\t0\t0\t0\t", self.run_tool(repo, "Book/code", "--check", "--stats").stdout)

    def test_missing_folder_is_an_error(self):
        result = self.run_tool(self.make_repo(self.book()), "Nope", "--check")
        self.assertEqual(result.returncode, 2)
        self.assertIn("not a folder", result.stderr)


if __name__ == "__main__":
    unittest.main()
