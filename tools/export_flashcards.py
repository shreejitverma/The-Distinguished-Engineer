#!/usr/bin/env python3
"""Export the notes books' interview Q&A callouts as Anki-importable TSV decks.

Writes one deck per top-level chapter folder of each book, e.g.
build/flashcards/19-Shell-and-Unix-Engineering/04-Bash.tsv (notes at the book
root go to <book>.tsv; stale decks in that folder are removed), with the columns
front, back, tags and the Anki header lines #separator:tab, #html:true and
#tags column:3. Fields are simple HTML: &, <, >, and " are escaped (the quote
so Anki never reads a field as CSV-quoted), tabs become &#9;, inline code
becomes <code>, fenced and indented code becomes <pre><code>, **bold** becomes
<b>, wikilinks become their alias or target, and newlines become <br>.

Card shapes it recognizes (the variants the vault actually uses):
- nested: a `> [!question]` callout holding a `> > [!success]` answer callout,
  optionally after extra question body lines (code, a script); the answer may
  sit deeper than one level, and lines after it in the question callout
  (a follow-up, lazy continuation lines) belong to the back;
- inline: the `> [!success]` line at the question's own depth, no blank line;
- sibling: the answer callout follows the question callout after blank lines;
- folded: a folded `> [!question]-` with no answer callout, whose title is the
  question and whose body is the answer (01-CS-Foundations self-checks); a
  title under three words, such as `Self-test` or `Unfold Solution`, is a label,
  not a question, so --check reports it instead;
- prose: a `> [!success]- Answer` callout under a plain-text question (a bold
  line, a numbered item, or a `#### Question N: ...` heading); the front is the
  text back to the previous heading, blockquote, or thematic break, titled by
  that heading when the heading holds this one answer and is not a bare level.
`[!success]` callouts titled anything but "Answer" outside a question callout,
such as a drill's `Solution`, are model solutions to a whole drill, not cards,
and are skipped.

The level tag (L3 to L8+) comes from the question title (`L5: ...`,
`Question 1 (L5)`, `Question 1 (Level 5)`) or, failing that, the nearest heading that names one
(`### L6`). Notes come from git-tracked files only; `_archive/`, `_Templates/`,
`labs/`, and `code/` trees and the private paths in tools/private_paths.py are
skipped. Math (`$...$`) and other Markdown pass through as text.

Usage (from the repo root):
    python3 tools/export_flashcards.py                  # the three notes books -> build/flashcards/<book>/
    python3 tools/export_flashcards.py 20-API-Engineering --out /tmp/decks
    python3 tools/export_flashcards.py --check          # exit 1 on a question with no or an empty answer; writes nothing
    python3 tools/export_flashcards.py --stats          # counts per book (combine with --check)
"""

from __future__ import annotations

import argparse
import re
import sys
from collections import Counter
from dataclasses import dataclass, field
from pathlib import Path, PurePosixPath

from audit_vault import ARCHIVED_RE, FENCE_RE, FRONTMATTER_RE, TEMPLATE_RE, tracked_files
from private_paths import is_private

DEFAULT_BOOKS = ("18-Developer-Toolchain", "19-Shell-and-Unix-Engineering", "20-API-Engineering")
SKIP_DIRS = {"labs", "code"}
HEADER = ("#separator:tab", "#html:true", "#tags column:3")
VARIANTS = ("nested", "inline", "sibling", "folded", "prose")

QUOTE_RE = re.compile(r"^([ \t]*)((?:>[ \t]?)+)(.*)$")
QUESTION_RE = re.compile(r"^\[!question\]([-+]?)[ \t]*(.*)$", re.IGNORECASE)
ANSWER_RE = re.compile(r"^\[!success\]([-+]?)[ \t]*(.*)$", re.IGNORECASE)
HEADING_RE = re.compile(r"^(#{1,6})[ \t]+(.*?)[ \t#]*$")
HR_RE = re.compile(r"^[ \t]*([-*_])(?:[ \t]*\1){2,}[ \t]*$")
LEVEL_RE = re.compile(r"(?:^|[(\[])[ \t*]*(?:L|Level[ \t]*)([3-8]\+?)(?![0-9A-Za-z])")
LEVEL_ONLY_RE = re.compile(r"^[ \t*]*(?:L|Level[ \t]*)[3-8]\+?[ \t*:.]*$")
SECTION_HEADING_RE = re.compile(r"^(?:\d+\.[ \t]*)?(?:interview[ \t]+)?questions?(?:[ \t]+and[ \t]+answers)?$",
                                re.IGNORECASE)
LIST_RE = re.compile(r"^(?:[-*+]|\d+[.)])[ \t]")
CODE_SPAN_RE = re.compile(r"(?<!`)(`+)(?!`)(.+?)(?<!`)\1(?!`)")
BOLD_RE = re.compile(r"\*\*(?=\S)(.+?)(?<=\S)\*\*")
WIKILINK_RE = re.compile(r"!?\[\[([^\[\]|\\\n]+?)(?:\\?\|([^\[\]\n]+?))?\]\]")


@dataclass(frozen=True)
class Card:
    path: str
    line: int
    variant: str
    front: str  # Markdown
    back: str  # Markdown
    level: str | None


@dataclass
class Parsed:
    cards: list[Card] = field(default_factory=list)
    problems: list[str] = field(default_factory=list)  # "path:line: message"
    skipped_solutions: int = 0


def quote_depth(line: str) -> int:
    m = QUOTE_RE.match(line)
    return m.group(2).count(">") if m else 0


def strip_quote(line: str, levels: int) -> str:
    """Drop the indent and up to `levels` blockquote markers, each with one following space."""
    if not QUOTE_RE.match(line):
        return line if line.strip() else ""
    rest = line.lstrip(" \t")
    for _ in range(levels):
        if not rest.startswith(">"):
            break
        rest = rest[1:]
        if rest[:1] in (" ", "\t"):
            rest = rest[1:]
    return rest


def level_of(text: str) -> str | None:
    m = LEVEL_RE.search(text)
    return f"L{m.group(1)}" if m else None


def trim(lines: list[str]) -> list[str]:
    """Drop leading and trailing blank lines and the common indentation."""
    while lines and not lines[0].strip():
        lines = lines[1:]
    while lines and not lines[-1].strip():
        lines = lines[:-1]
    indents = [len(s) - len(s.lstrip(" ")) for s in lines if s.strip()]
    cut = min(indents, default=0)
    return [s[cut:] if s.strip() else "" for s in lines]


def classify(lines: list[str]) -> list[str]:
    """Per line: frontmatter, fence, heading, hr, quote, blank, or text (top-level Markdown only)."""
    kinds = ["text"] * len(lines)
    start = 0
    fm = FRONTMATTER_RE.match("\n".join(lines) + "\n")
    if fm:
        start = fm.group(0).count("\n")
        kinds[:start] = ["frontmatter"] * start
    fence: str | None = None
    for i in range(start, len(lines)):
        s = lines[i]
        m = FENCE_RE.match(s)
        if fence:
            kinds[i] = "fence"
            if m and m.group(2)[0] == fence[0] and len(m.group(2)) >= len(fence):
                fence = None
        elif m:
            kinds[i], fence = "fence", m.group(2)
        elif not s.strip():
            kinds[i] = "blank"
        elif QUOTE_RE.match(s):
            kinds[i] = "quote"
        elif HEADING_RE.match(s):
            kinds[i] = "heading"
        elif HR_RE.match(s):
            kinds[i] = "hr"
    return kinds


def callout_title(line: str, regex: re.Pattern[str]) -> re.Match[str] | None:
    m = QUOTE_RE.match(line)
    return regex.match(m.group(3)) if m else None


def ends_question(line: str, depth: int) -> bool:
    """A shallower line, or the next question at the same depth, ends a question callout of `depth`."""
    d = quote_depth(line)
    return d < depth or (d == depth and callout_title(line, QUESTION_RE) is not None)


def parse_note(path: str, text: str) -> Parsed:
    lines = text.splitlines()
    kinds = classify(lines)
    out = Parsed()
    headings: list[tuple[int, str]] = []  # (rank, text) stack
    consumed: set[int] = set()
    heading_level: list[str | None] = [None] * len(lines)

    for i, s in enumerate(lines):
        if kinds[i] == "heading":
            m = HEADING_RE.match(s)
            rank = len(m.group(1))
            headings = [h for h in headings if h[0] < rank] + [(rank, m.group(2))]
        heading_level[i] = next((lv for _, t in reversed(headings) if (lv := level_of(t))), None)

    def block_end(start: int) -> int:
        """First line after the blockquote that starts at `start`."""
        j = start + 1
        while j < len(lines) and kinds[j] == "quote":
            j += 1
        return j

    i = 0
    while i < len(lines):
        if kinds[i] != "quote" or (i > 0 and kinds[i - 1] == "quote"):
            i += 1
            continue
        # i starts a blockquote; a question callout may also start mid-block, so scan its lines.
        end = block_end(i)
        j = i
        while j < end:
            q = callout_title(lines[j], QUESTION_RE)
            if not q:
                if j == i and callout_title(lines[j], ANSWER_RE) and j not in consumed:
                    prose_answer(path, lines, kinds, j, end, heading_level, out)
                    j = end
                    continue
                j += 1
                continue
            depth = quote_depth(lines[j])
            folded, title = q.group(1) == "-", q.group(2).strip()
            k = j + 1
            while k < end and not ends_question(lines[k], depth) and not callout_title(lines[k], ANSWER_RE):
                k += 1
            q_end = k
            if k < end and not ends_question(lines[k], depth):
                a_depth = quote_depth(lines[k])
                q_end = k + 1
                while q_end < end and not ends_question(lines[q_end], depth):
                    q_end += 1
                body = [strip_quote(s, max(depth, a_depth - 1)) for s in lines[j + 1:k]]
                back = [strip_quote(s, a_depth) for s in lines[k + 1:q_end]]
                variant = "inline" if a_depth == depth else "nested"
                add_card(path, j, variant, title, body, back, heading_level[j], out)
                j = q_end
                continue
            body = [strip_quote(s, depth) for s in lines[j + 1:q_end]]
            nxt = q_end
            if q_end == end:
                while nxt < len(lines) and kinds[nxt] == "blank":
                    nxt += 1
            if q_end == end and nxt > end and nxt < len(lines) and kinds[nxt] == "quote" \
                    and callout_title(lines[nxt], ANSWER_RE):
                a_end = block_end(nxt)
                a_depth = quote_depth(lines[nxt])
                back = [strip_quote(s, a_depth) for s in lines[nxt + 1:a_end]]
                consumed.add(nxt)
                add_card(path, j, "sibling", title, body, back, heading_level[j], out)
            elif folded and len(re.sub(r"\(.*?\)", "", title).split()) >= 3 and any(s.strip() for s in body):
                add_card(path, j, "folded", title, [], body, heading_level[j], out)
            else:
                out.problems.append(f"{path}:{j + 1}: question callout has no answer callout")
            j = q_end
        i = end
    return out


def prose_answer(path: str, lines: list[str], kinds: list[str], at: int, end: int,
                 heading_level: list[str | None], out: Parsed) -> None:
    """A top-level `[!success]` callout outside any question callout."""
    title = callout_title(lines[at], ANSWER_RE).group(2).strip()
    if not title.lower().startswith("answer"):
        out.skipped_solutions += 1
        return
    k = at - 1
    while k >= 0 and kinds[k] in ("text", "fence", "blank"):
        k -= 1
    front = trim(lines[k + 1:at])
    if k >= 0 and kinds[k] == "heading":
        heading = HEADING_RE.match(lines[k]).group(2).strip("* ")
        n = k + 1
        while n < len(lines) and kinds[n] != "heading":
            n += 1
        answers = sum(1 for a in range(k + 1, n) if kinds[a] == "quote" and kinds[a - 1] != "quote"
                      and callout_title(lines[a], ANSWER_RE))
        if answers == 1 and not LEVEL_ONLY_RE.match(heading) and not SECTION_HEADING_RE.match(heading):
            # a per-question heading titles the card; a bare level or an "Interview Questions" section does not
            front = [f"**{heading}**", *([""] + front if front else [])]
    a_depth = quote_depth(lines[at])
    back = [strip_quote(s, a_depth) for s in lines[at + 1:end]]
    if not front:
        out.problems.append(f"{path}:{at + 1}: answer callout has no question text before it")
        return
    add_card(path, at, "prose", "", front, back, heading_level[at], out)


def add_card(path: str, at: int, variant: str, title: str, body: list[str], back: list[str],
             heading_level: str | None, out: Parsed) -> None:
    level = level_of(title) or level_of(next((s for s in body if s.strip()), "")) or heading_level
    if LEVEL_ONLY_RE.match(title):
        title = ""  # a bare "L6" title is a label; the level tag carries it
    front = trim(([title] if title else []) + body)
    back = trim(back)
    if not any(s.strip() for s in back):
        out.problems.append(f"{path}:{at + 1}: answer callout is empty")
        return
    if not front:
        out.problems.append(f"{path}:{at + 1}: question callout has no question text")
        return
    out.cards.append(Card(path, at + 1, variant, "\n".join(front), "\n".join(back), level))


def escape(s: str) -> str:
    return (s.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")
            .replace('"', "&quot;").replace("\t", "&#9;"))


def inline(s: str) -> str:
    """One line of prose: code spans to <code>, wikilinks to their alias or target, **bold** to <b>."""
    spans: list[str] = []

    def stash(m: re.Match[str]) -> str:
        code = m.group(2)
        spans.append(f"<code>{escape(code.strip() if code.strip() else code)}</code>")
        return f"\x00{len(spans) - 1}\x00"

    s = CODE_SPAN_RE.sub(stash, s)
    s = WIKILINK_RE.sub(lambda m: (m.group(2) or m.group(1)).strip(), s)
    s = BOLD_RE.sub(r"<b>\1</b>", escape(s))
    return re.sub(r"\x00(\d+)\x00", lambda m: spans[int(m.group(1))], s)


def to_html(markdown: str) -> str:
    """Render the subset of Markdown the Q&A uses as single-line HTML for an Anki field."""
    lines = markdown.split("\n")
    parts: list[tuple[str, str]] = []  # (kind, html) with kind text | blank | pre
    i = 0
    while i < len(lines):
        s = lines[i]
        m = FENCE_RE.match(s)
        if m:
            fence, indent = m.group(2), len(m.group(1))
            code, i = [], i + 1
            while i < len(lines):
                c = FENCE_RE.match(lines[i])
                if c and c.group(2)[0] == fence[0] and len(c.group(2)) >= len(fence) \
                        and not lines[i].strip()[len(c.group(2)):].strip():
                    break
                code.append(lines[i][indent:] if lines[i][:indent].strip() == "" else lines[i].lstrip())
                i += 1
            parts.append(("pre", "<pre><code>" + "<br>".join(escape(c) for c in code) + "</code></pre>"))
            i += 1
            continue
        prev_text = next((t for t in reversed(lines[:i]) if t.strip()), None)
        in_list = prev_text is not None and (prev_text[:1] in (" ", "\t") or LIST_RE.match(prev_text))
        if s.startswith(("    ", "\t")) and (not parts or parts[-1][0] in ("blank", "pre")) \
                and not in_list:
            code = []
            while i < len(lines) and (lines[i].startswith(("    ", "\t")) or not lines[i].strip()):
                code.append(lines[i][4:] if lines[i].startswith("    ") else lines[i][1:])
                i += 1
            while code and not code[-1].strip():
                code.pop()
            parts.append(("pre", "<pre><code>" + "<br>".join(escape(c) for c in code) + "</code></pre>"))
            continue
        if not s.strip():
            if parts and parts[-1][0] != "blank":
                parts.append(("blank", ""))
        else:
            parts.append(("text", inline(s)))
        i += 1
    while parts and parts[-1][0] == "blank":
        parts.pop()
    html = ""
    for n, (kind, h) in enumerate(parts):
        prev = parts[n - 1][0] if n else None
        if prev is not None and kind != "pre" and prev != "pre":
            html += "<br>"
        html += h
    return html


def tag(s: str) -> str:
    return re.sub(r"\s+", "_", s.strip())


@dataclass
class Book:
    folder: str
    notes: int = 0
    notes_with_cards: int = 0
    decks: dict[str, list[str]] = field(default_factory=dict)  # deck name -> TSV rows
    variants: Counter = field(default_factory=Counter)
    levels: Counter = field(default_factory=Counter)
    problems: list[str] = field(default_factory=list)
    skipped_solutions: int = 0

    @property
    def name(self) -> str:
        return PurePosixPath(self.folder).name

    @property
    def cards(self) -> int:
        return sum(len(rows) for rows in self.decks.values())


def note_paths(files: list[str], folder: str) -> list[str]:
    prefix = folder.rstrip("/") + "/"
    out = []
    for p in files:
        if not p.startswith(prefix) or not p.endswith(".md") or is_private(p) or ARCHIVED_RE.search(p) \
                or TEMPLATE_RE.search(p):
            continue
        if SKIP_DIRS & set(PurePosixPath(p[len(prefix):]).parts[:-1]):
            continue
        out.append(p)
    return sorted(out)


def build_book(repo: Path, files: list[str], folder: str) -> Book:
    book = Book(folder.rstrip("/"))
    prefix = book.folder + "/"
    for path in note_paths(files, book.folder):
        book.notes += 1
        parsed = parse_note(path, (repo / path).read_text(encoding="utf-8", errors="replace"))
        book.problems += parsed.problems
        book.skipped_solutions += parsed.skipped_solutions
        if not parsed.cards:
            continue
        book.notes_with_cards += 1
        rel = PurePosixPath(path[len(prefix):])
        chapter = rel.parts[0] if len(rel.parts) > 1 else book.name
        for card in parsed.cards:
            tags = [book.name, chapter, PurePosixPath(path).stem] + ([card.level] if card.level else [])
            row = "\t".join((to_html(card.front), to_html(card.back), " ".join(tag(t) for t in tags)))
            if "\n" in row or "\r" in row or row.count("\t") != 2:
                raise ValueError(f"{path}:{card.line}: rendered card would break the TSV row")
            book.decks.setdefault(chapter, []).append(row)
            book.variants[card.variant] += 1
            book.levels[card.level or "none"] += 1
    return book


def write_decks(book: Book, out_dir: Path) -> None:
    out_dir.mkdir(parents=True, exist_ok=True)
    wanted = {f"{deck}.tsv" for deck in book.decks}
    for stale in sorted(out_dir.glob("*.tsv")):
        if stale.name not in wanted:
            stale.unlink()
    for deck, rows in sorted(book.decks.items()):
        (out_dir / f"{deck}.tsv").write_text("\n".join((*HEADER, *rows)) + "\n", encoding="utf-8")


def print_stats(books: list[Book]) -> None:
    print("book\tnotes\tnotes_with_cards\tcards\tdecks\tfindings\tskipped_solutions")
    for b in books:
        print(f"{b.name}\t{b.notes}\t{b.notes_with_cards}\t{b.cards}\t{len(b.decks)}\t{len(b.problems)}"
              f"\t{b.skipped_solutions}")
        print(f"  variants: {', '.join(f'{v}={b.variants[v]}' for v in VARIANTS)}")
        print(f"  levels: {', '.join(f'{k}={v}' for k, v in sorted(b.levels.items()))}")
    if len(books) > 1:
        print(f"total\t{sum(b.notes for b in books)}\t{sum(b.notes_with_cards for b in books)}"
              f"\t{sum(b.cards for b in books)}\t{sum(len(b.decks) for b in books)}"
              f"\t{sum(len(b.problems) for b in books)}\t{sum(b.skipped_solutions for b in books)}")


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("folders", nargs="*", default=list(DEFAULT_BOOKS), help="vault folders (books) to export")
    ap.add_argument("--repo", type=Path, default=Path(__file__).resolve().parent.parent)
    ap.add_argument("--out", type=Path, help="output root; decks go to <out>/<book>/ (default: <repo>/build/flashcards)")
    ap.add_argument("--check", action="store_true", help="report questions without answers (exit 1 if any); write nothing")
    ap.add_argument("--stats", action="store_true", help="print counts per book")
    args = ap.parse_args(argv)
    repo = args.repo.resolve()
    files = tracked_files(repo)
    books = []
    for folder in args.folders:
        folder = folder.rstrip("/")
        if is_private(folder + "/"):
            print(f"error: {folder}/ is private data (tools/private_paths.py)", file=sys.stderr)
            return 2
        if not (repo / folder).is_dir():
            print(f"error: {folder}/ is not a folder in {repo}", file=sys.stderr)
            return 2
        books.append(build_book(repo, files, folder))
    problems = sorted(p for b in books for p in b.problems)
    if args.stats:
        print_stats(books)
    if args.check:
        for p in problems:
            print(f"FAIL {p}")
        print(f"check: {sum(b.cards for b in books)} cards, {len(problems)} findings")
        print(f"result: {'FAIL' if problems else 'PASS'}")
        return 1 if problems else 0
    out_root = args.out if args.out else repo / "build" / "flashcards"
    for b in books:
        write_decks(b, out_root / b.name)
        print(f"wrote {b.cards} cards in {len(b.decks)} decks to {out_root / b.name}")
    if problems:
        print(f"note: {len(problems)} questions were not exported; run --check to list them", file=sys.stderr)
    return 0


if __name__ == "__main__":
    sys.exit(main())
