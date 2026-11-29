"""Lightweight API design review board: scoping, readiness checks, waivers, quorum, triage.

Everything is pure and deterministic: the caller passes ``today``, nothing reads a clock,
the network, or the filesystem.
Policy numbers marked "lab policy" are choices made by this lab, not values from a specification.
"""

from __future__ import annotations

import re
from collections import deque
from dataclasses import dataclass, field
from datetime import date, timedelta
from enum import StrEnum
from typing import Literal


class Stage(StrEnum):
    ALPHA = "alpha"
    BETA = "beta"
    GA = "ga"


class Audience(StrEnum):
    GOOGLERS_ONLY = "internal-only"
    PARTNERS_FOREVER = "partners-forever"
    PARTNERS_THEN_PUBLIC = "partners-then-public"
    PUBLIC = "public"


class Requirement(StrEnum):
    REQUIRED = "required"
    RECOMMENDED = "recommended"
    FYI = "fyi"
    NOT_REQUIRED = "not-required"


def review_requirement(
    audience: Audience, stage: Stage, *, changed_since_beta: bool
) -> Requirement:
    """Encode the AIP-100 flowchart: the audience that may code against the API decides."""
    if audience is Audience.GOOGLERS_ONLY:
        return Requirement.NOT_REQUIRED
    if audience is Audience.PARTNERS_FOREVER:
        return Requirement.RECOMMENDED
    if stage is Stage.ALPHA:
        return Requirement.RECOMMENDED
    if stage is Stage.BETA:
        return Requirement.REQUIRED
    return Requirement.REQUIRED if changed_since_beta else Requirement.FYI


def can_cite_as_precedent(stage: Stage) -> bool:
    """AIP-200: only beta and GA APIs set precedent."""
    return stage is not Stage.ALPHA


class Rule(StrEnum):
    SECTIONS = "R1-sections"
    HIERARCHY = "R2-resource-hierarchy"
    STATES = "R3-state-transitions"
    IDEMPOTENCY = "R4-idempotency"
    PAGINATION = "R5-pagination"
    AUTH = "R6-auth-scopes"
    ERRORS = "R7-error-taxonomy"
    GROUNDING = "R8-grounding"
    WAIVER = "R9-waiver-validity"


UNWAIVABLE: frozenset[Rule] = frozenset({Rule.AUTH, Rule.WAIVER})  # lab policy
MAX_WAIVER_DAYS = 365  # lab policy
MAX_COLLECTION_DEPTH = 3  # lab policy
REQUIRED_SECTIONS = (
    "use cases",
    "prior art",
    "resources",
    "methods",
    "state transitions",
    "errors",
    "alternatives considered",
)
GENERIC_NOUNS = frozenset(
    {"entities", "objects", "items", "nodes", "things", "elements", "records"}
)
WAIVER_REASONS = frozenset(  # the six AIP-200 headings after "Guidance"
    {
        "local-consistency",
        "pre-existing-functionality",
        "adherence-to-external-spec",
        "adherence-to-existing-systems",
        "expediency",
        "technical-concerns",
    }
)
_PLACEHOLDER = re.compile(r"\b(TODO|TBD|FIXME)\b|<[^>]+>")
_COLLECTION = re.compile(r"^[a-z][a-z0-9-]*$")
_PARAM = re.compile(r"^\{[a-z][a-z0-9_]*\}$")
_VERSION = re.compile(r"^v\d+$")


@dataclass(frozen=True)
class Method:
    verb: str
    path: str
    attrs: dict[str, str]


@dataclass(frozen=True)
class Waiver:
    rule: str
    reason: str
    expires: date
    approver: str
    why: str


@dataclass(frozen=True)
class Proposal:
    front: dict[str, str]
    sections: dict[str, list[str]]
    methods: list[Method]
    waivers: list[Waiver]
    parse_errors: list[str] = field(default_factory=lambda: [])


def _split_attrs(line: str) -> tuple[str, dict[str, str]]:
    head, *rest = (part.strip() for part in line.split("|"))
    attrs: dict[str, str] = {}
    for part in rest:
        key, sep, value = part.partition("=")
        if sep:
            attrs[key.strip()] = value.strip()
    return head, attrs


def parse_proposal(text: str) -> Proposal:
    """Parse the machine-readable proposal template: front matter, ``##`` sections, bullet lines."""
    front: dict[str, str] = {}
    sections: dict[str, list[str]] = {}
    lines = text.splitlines()
    index = 0
    if lines and lines[0].strip() == "---":
        index = 1
        while index < len(lines) and lines[index].strip() != "---":
            key, _, value = lines[index].partition(":")
            front[key.strip()] = value.strip()
            index += 1
        index += 1
    current: str | None = None
    for raw in lines[index:]:
        line = raw.strip()
        if line.startswith("## "):
            current = line[3:].strip().lower()
            sections.setdefault(current, [])
        elif current is not None and line.startswith("- "):
            sections[current].append(line[2:].strip())
    errors: list[str] = []
    methods: list[Method] = []
    for line in sections.get("methods", []):
        head, attrs = _split_attrs(line)
        verb, _, path = head.partition(" ")
        if not path.startswith("/"):
            errors.append(f"unparseable method line: {line!r}")
            continue
        methods.append(Method(verb.upper(), path.strip(), attrs))
    waivers: list[Waiver] = []
    for line in sections.get("waivers", []):
        head, attrs = _split_attrs(line)
        try:
            expires = date.fromisoformat(attrs.get("expires", ""))
        except ValueError:
            errors.append(f"waiver for {head} has no valid ISO expires date")
            continue
        waivers.append(
            Waiver(
                head,
                attrs.get("reason", ""),
                expires,
                attrs.get("approver", ""),
                attrs.get("why", ""),
            )
        )
    return Proposal(front, sections, methods, waivers, errors)


Severity = Literal["blocking", "warning"]


@dataclass(frozen=True)
class Finding:
    rule: Rule
    where: str
    message: str
    severity: Severity = "blocking"
    waived_by: str | None = None


class Verdict(StrEnum):
    READY = "ready"
    READY_WITH_WAIVERS = "ready-with-waivers"
    BLOCKED = "blocked"


@dataclass(frozen=True)
class Report:
    findings: list[Finding]

    @property
    def blocking(self) -> list[Finding]:
        return [f for f in self.findings if f.severity == "blocking" and f.waived_by is None]

    @property
    def verdict(self) -> Verdict:
        if self.blocking:
            return Verdict.BLOCKED
        if any(f.waived_by for f in self.findings):
            return Verdict.READY_WITH_WAIVERS
        return Verdict.READY


def normalize_path(path: str) -> str:
    """Drop the version prefix and custom-method suffix, and erase parameter names."""
    segments = [s for s in path.strip("/").split("/") if s]
    if segments and _VERSION.match(segments[0]):
        segments = segments[1:]
    if segments and ":" in segments[-1]:
        segments[-1] = segments[-1].split(":", 1)[0]
    return "/".join("{}" if _PARAM.match(s) else s for s in segments)


def _usable(section: list[str]) -> bool:
    return bool(section) and not any(_PLACEHOLDER.search(line) for line in section)


def _check_sections(p: Proposal) -> list[Finding]:
    found = [
        Finding(Rule.SECTIONS, name, "section is missing, empty, or still a template placeholder")
        for name in REQUIRED_SECTIONS
        if not _usable(p.sections.get(name, []))
    ]
    return found + [Finding(Rule.SECTIONS, "parse", e) for e in p.parse_errors]


def _check_hierarchy(p: Proposal) -> list[Finding]:
    out: list[Finding] = []
    for pattern in p.sections.get("resources", []):
        parts = pattern.split("/")
        collections = parts[0::2]
        params = parts[1::2]
        ok_shape = len(parts) % 2 == 0 and all(_PARAM.match(x) for x in params)
        if not ok_shape or not all(_COLLECTION.match(c) for c in collections):
            out.append(Finding(Rule.HIERARCHY, pattern, "must alternate collection/{param}"))
        elif len(collections) > MAX_COLLECTION_DEPTH:
            out.append(
                Finding(
                    Rule.HIERARCHY, pattern, f"{len(collections)} levels > {MAX_COLLECTION_DEPTH}"
                )
            )
        out += [
            Finding(Rule.HIERARCHY, pattern, f"generic collection name {c!r}")
            for c in collections
            if c in GENERIC_NOUNS
        ]
    return out


def _check_states(p: Proposal) -> list[Finding]:
    lines = p.sections.get("state transitions", [])
    if lines and lines[0].lower().startswith("n/a:") and len(lines[0]) >= 15:
        return []
    edges: dict[str, list[str]] = {}
    order: list[str] = []
    for line in lines:
        src, arrow, dst = (x.strip() for x in line.partition("->"))
        if not arrow or not src or not dst:
            continue
        for name in (src, dst):
            if name not in order:
                order.append(name)
        edges.setdefault(src, []).append(dst)
    if not edges:
        return [
            Finding(
                Rule.STATES, "state transitions", "no 'a -> b' transitions and no 'n/a:' reason"
            )
        ]
    seen = {order[0]}
    queue = deque([order[0]])
    while queue:
        for nxt in edges.get(queue.popleft(), []):
            if nxt not in seen:
                seen.add(nxt)
                queue.append(nxt)
    return [
        Finding(Rule.STATES, name, f"state unreachable from initial state {order[0]!r}")
        for name in order
        if name not in seen
    ]


def _check_methods(p: Proposal) -> list[Finding]:
    out: list[Finding] = []
    declared = {
        slug.strip(): status.strip()
        for slug, _, status in (line.partition(":") for line in p.sections.get("errors", []))
    }
    for slug, status in declared.items():
        if not (status.isdigit() and 400 <= int(status) <= 599):
            out.append(Finding(Rule.ERRORS, slug, f"status {status!r} is not a 4xx or 5xx code"))
    for m in p.methods:
        where = f"{m.verb} {m.path}"
        custom = ":" in m.path.rsplit("/", 1)[-1]
        if (m.verb in {"POST", "PATCH"} or custom) and not m.attrs.get("idempotency"):
            out.append(
                Finding(
                    Rule.IDEMPOTENCY,
                    where,
                    "non-idempotent method declares no retry-safety strategy",
                )
            )
        last = normalize_path(m.path).rsplit("/", 1)[-1]
        if (
            m.verb == "GET"
            and last != "{}"
            and not custom
            and "page_token" not in m.attrs.get("pagination", "")
        ):
            out.append(
                Finding(Rule.PAGINATION, where, "collection read declares no page_token pagination")
            )
        scope = m.attrs.get("scope", "")
        if not scope or scope == "*":
            out.append(Finding(Rule.AUTH, where, "missing or wildcard auth scope"))
        listed = [e for e in m.attrs.get("errors", "").split(",") if e]
        if not listed:
            out.append(Finding(Rule.ERRORS, where, "no error types declared"))
        out += [
            Finding(Rule.ERRORS, where, f"error type {e!r} is not declared in Errors")
            for e in listed
            if e not in declared
        ]
    return out


def _check_grounding(p: Proposal) -> list[Finding]:
    cases = {
        line.split(":", 1)[0].strip() for line in p.sections.get("use cases", []) if ":" in line
    }
    touched = {normalize_path(m.path) for m in p.methods}
    touched |= {t.rsplit("/", 1)[0] for t in touched if t.endswith("/{}") and "/" in t}
    out = [
        Finding(
            Rule.GROUNDING, m.path, f"uses={m.attrs.get('uses', '')!r} names no declared use case"
        )
        for m in p.methods
        if not (set(m.attrs.get("uses", "").split(",")) & cases)
    ]
    for pattern in p.sections.get("resources", []):
        if normalize_path(pattern) not in touched:
            out.append(
                Finding(Rule.GROUNDING, pattern, "resource is touched by no method (speculative)")
            )
    return out


def _apply_waivers(p: Proposal, findings: list[Finding], today: date) -> list[Finding]:
    owner = p.front.get("owner", "")
    problems: list[Finding] = []
    valid: dict[str, Waiver] = {}
    for w in p.waivers:
        why_not = None
        if w.reason not in WAIVER_REASONS:
            why_not = f"reason {w.reason!r} is not an AIP-200 category"
        elif w.expires < today:
            why_not = f"expired on {w.expires.isoformat()}"
        elif w.expires > today + timedelta(days=MAX_WAIVER_DAYS):
            why_not = f"expires more than {MAX_WAIVER_DAYS} days out"
        elif not w.approver or w.approver == owner:
            why_not = "approver is missing or is the proposal owner"
        elif len(w.why) < 20:
            why_not = "rationale shorter than 20 characters"
        elif any(w.rule == r.value.split("-", 1)[0] for r in UNWAIVABLE):
            why_not = "rule is not waivable"
        if why_not:
            problems.append(Finding(Rule.WAIVER, w.rule, why_not))
        else:
            valid[w.rule] = w
    result = [
        Finding(
            f.rule, f.where, f.message, f.severity, valid[f.rule.value.split("-", 1)[0]].approver
        )
        if f.rule.value.split("-", 1)[0] in valid and f.rule not in UNWAIVABLE
        else f
        for f in findings
    ]
    return result + problems


def check_readiness(p: Proposal, today: date) -> Report:
    """Run R1-R8 and then apply waivers; R9 findings describe waivers that did not apply."""
    findings = (
        _check_sections(p)
        + _check_hierarchy(p)
        + _check_states(p)
        + _check_methods(p)
        + _check_grounding(p)
    )
    return Report(_apply_waivers(p, findings, today))


class State(StrEnum):
    DRAFT = "draft"
    REVIEWING = "reviewing"
    APPROVED = "approved"


@dataclass(frozen=True)
class Signoff:
    reviewer: str
    verdict: Literal["approve", "changes_requested"]


def next_state(state: State, signoffs: list[Signoff], author: str) -> State:
    """Advance on distinct non-author approvals (1 to reviewing, 2 to approved), none objecting.

    A reviewer's latest signoff replaces their earlier one; the author's own signoff is ignored.
    """
    latest = {s.reviewer: s.verdict for s in signoffs if s.reviewer != author}
    if "changes_requested" in latest.values():
        return state
    approvals = sum(1 for v in latest.values() if v == "approve")
    if state is State.DRAFT and approvals >= 1:
        return State.REVIEWING
    if state is State.REVIEWING and approvals >= 2:
        return State.APPROVED
    return state


@dataclass(frozen=True)
class ReviewRequest:
    ident: str
    stage: Stage
    targets_current_milestone: bool
    changed_lines: int
    requested_on: date


_MATURITY_RANK = {Stage.GA: 0, Stage.BETA: 1, Stage.ALPHA: 2}


def triage(requests: list[ReviewRequest]) -> list[ReviewRequest]:
    """Order: current milestone, GA > beta > alpha, small, then oldest (lab policy)."""
    return sorted(
        requests,
        key=lambda r: (
            not r.targets_current_milestone,
            _MATURITY_RANK[r.stage],
            r.changed_lines,
            r.requested_on,
            r.ident,
        ),
    )


@dataclass(frozen=True)
class Schedule:
    queued_by: date
    first_review_by: date
    subsequent_review_by: date
    decided_by: date


def review_schedule(requested_on: date) -> Schedule:
    """The Kubernetes API review timetable: t+1, t+3, t+4, t+6 weeks."""
    week = timedelta(weeks=1)
    return Schedule(
        requested_on + week,
        requested_on + 3 * week,
        requested_on + 4 * week,
        requested_on + 6 * week,
    )


def overdue(schedule: Schedule, today: date, done: frozenset[str]) -> list[str]:
    """Milestones past their date and not yet done."""
    due = {
        "queued": schedule.queued_by,
        "first_review": schedule.first_review_by,
        "subsequent_review": schedule.subsequent_review_by,
        "decided": schedule.decided_by,
    }
    return [name for name, when in due.items() if today > when and name not in done]
