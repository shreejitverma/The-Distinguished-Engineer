"""Tests for the lightweight API design review board lab."""

from __future__ import annotations

from datetime import date

import pytest

from api_labs.f22_api_governance_at_organizational_scale.review_board import (
    Audience,
    Requirement,
    ReviewRequest,
    Rule,
    Signoff,
    Stage,
    State,
    Verdict,
    can_cite_as_precedent,
    check_readiness,
    next_state,
    normalize_path,
    overdue,
    parse_proposal,
    review_requirement,
    review_schedule,
    triage,
)

TODAY = date(2026, 11, 26)

GOOD = """---
id: 1042
stage: beta
owner: alice
---
# Payouts API

## Use cases
- U1: finance reconciles payouts nightly
- U2: support cancels a stuck payout

## Prior art
- AIP-158 pagination, RFC 9457 problem details

## Resources
- payouts/{payout}

## Methods
- POST /v1/payouts | scope=payouts.write | idempotency=Idempotency-Key | errors=invalid | uses=U1
- GET /v1/payouts | scope=payouts.read | pagination=page_size,page_token | errors=invalid | uses=U1
- GET /v1/payouts/{payout} | scope=payouts.read | errors=missing | uses=U1
- PUT /v1/payouts/{payout} | scope=payouts.write | errors=missing | uses=U1
- POST /v1/payouts/{payout}:cancel | scope=payouts.write | idempotency=request_id | errors=conflict | uses=U2

## State transitions
- pending -> paid
- pending -> cancelled

## Errors
- invalid: 400
- missing: 404
- conflict: 409

## Alternatives considered
- A generic transfers resource was rejected: no use case needs it
"""  # noqa: E501


def _edit(old: str, new: str, text: str = GOOD) -> str:
    assert old in text, old
    return text.replace(old, new)


def _rules(text: str, today: date = TODAY) -> set[Rule]:
    return {f.rule for f in check_readiness(parse_proposal(text), today).blocking}


@pytest.mark.unit
def test_complete_proposal_is_ready() -> None:
    report = check_readiness(parse_proposal(GOOD), TODAY)
    assert report.findings == []
    assert report.verdict is Verdict.READY


@pytest.mark.unit
def test_missing_idempotency_on_post_and_custom_method_blocks() -> None:
    text = _edit("| idempotency=Idempotency-Key", "")
    text = _edit("| idempotency=request_id", "", text)
    report = check_readiness(parse_proposal(text), TODAY)
    where = {f.where for f in report.blocking if f.rule is Rule.IDEMPOTENCY}
    assert where == {"POST /v1/payouts", "POST /v1/payouts/{payout}:cancel"}


@pytest.mark.unit
def test_put_get_and_delete_need_no_idempotency_declaration() -> None:
    text = _edit(
        "- PUT /v1/payouts/{payout} |",
        "- DELETE /v1/payouts/{payout} |",
    )
    assert Rule.IDEMPOTENCY not in _rules(text)
    assert Rule.IDEMPOTENCY in _rules(
        _edit("- PUT /v1/payouts/{payout} |", "- PATCH /v1/payouts/{payout} |")
    )


@pytest.mark.unit
def test_collection_read_without_page_token_blocks_but_item_read_does_not() -> None:
    text = _edit("| pagination=page_size,page_token", "")
    findings = [f for f in check_readiness(parse_proposal(text), TODAY).blocking]
    assert [(f.rule, f.where) for f in findings] == [(Rule.PAGINATION, "GET /v1/payouts")]


@pytest.mark.unit
def test_missing_or_wildcard_scope_blocks() -> None:
    assert Rule.AUTH in _rules(_edit("scope=payouts.read | pagination", "scope=* | pagination"))
    assert Rule.AUTH in _rules(_edit("scope=payouts.read | errors=missing", "errors=missing"))


@pytest.mark.unit
def test_undeclared_error_type_and_non_error_status_block() -> None:
    assert Rule.ERRORS in _rules(_edit("errors=conflict", "errors=teapot"))
    assert Rule.ERRORS in _rules(_edit("- conflict: 409", "- conflict: 200"))
    assert Rule.ERRORS in _rules(_edit("errors=missing | uses=U1\n- PUT", "uses=U1\n- PUT"))


@pytest.mark.unit
@pytest.mark.parametrize(
    "pattern",
    ["payouts/{payout}/lines/{line}/notes/{note}/tags/{tag}", "payouts", "objects/{object}"],
)
def test_bad_resource_patterns_block(pattern: str) -> None:
    text = _edit("- payouts/{payout}\n", f"- payouts/{{payout}}\n- {pattern}\n")
    assert Rule.HIERARCHY in _rules(text)


@pytest.mark.unit
def test_three_level_hierarchy_is_allowed() -> None:
    text = _edit("- payouts/{payout}\n", "- payouts/{payout}\n- payouts/{payout}/lines/{line}\n")
    assert Rule.HIERARCHY not in _rules(text)


@pytest.mark.unit
def test_unreachable_state_blocks() -> None:
    text = _edit("- pending -> cancelled", "- pending -> cancelled\n- archived -> deleted")
    findings = check_readiness(parse_proposal(text), TODAY).blocking
    assert {(f.rule, f.where) for f in findings} == {
        (Rule.STATES, "archived"),
        (Rule.STATES, "deleted"),
    }


@pytest.mark.unit
def test_stateless_resource_needs_an_explained_na() -> None:
    ok = _edit("- pending -> paid\n- pending -> cancelled", "- n/a: payouts never change state")
    bad = _edit("- pending -> paid\n- pending -> cancelled", "- n/a")
    assert Rule.STATES not in _rules(ok)
    assert Rule.STATES in _rules(bad)


@pytest.mark.unit
def test_unreferenced_resource_and_unknown_use_case_are_speculative() -> None:
    text = _edit("- payouts/{payout}\n", "- payouts/{payout}\n- ledgers/{ledger}\n")
    f = check_readiness(parse_proposal(text), TODAY).blocking
    assert [(x.rule, x.where) for x in f] == [(Rule.GROUNDING, "ledgers/{ledger}")]
    assert Rule.GROUNDING in _rules(_edit("uses=U2", "uses=U9"))


@pytest.mark.unit
@pytest.mark.parametrize("marker", ["TODO", "TBD", "<describe alternatives>"])
def test_placeholder_section_is_not_content(marker: str) -> None:
    text = _edit("- A generic transfers resource was rejected: no use case needs it", f"- {marker}")
    f = check_readiness(parse_proposal(text), TODAY).blocking
    assert [(x.rule, x.where) for x in f] == [(Rule.SECTIONS, "alternatives considered")]


@pytest.mark.unit
def test_missing_prior_art_section_blocks() -> None:
    f = check_readiness(parse_proposal(_edit("## Prior art\n", "## Notes\n")), TODAY).blocking
    assert [(x.rule, x.where) for x in f] == [(Rule.SECTIONS, "prior art")]


def _waived(line: str, base: str = GOOD) -> str:
    return base + "\n## Waivers\n" + line + "\n"


GOOD_WAIVER = (
    "- R5 | reason=expediency | expires=2027-03-01 | approver=bob | "
    "why=Partner launch on 2026-12-01 cannot wait for cursor support"
)


@pytest.mark.unit
def test_valid_waiver_unblocks_only_its_rule() -> None:
    broken = _edit("| pagination=page_size,page_token", "")
    assert check_readiness(parse_proposal(broken), TODAY).verdict is Verdict.BLOCKED
    report = check_readiness(parse_proposal(_waived(GOOD_WAIVER, broken)), TODAY)
    assert report.verdict is Verdict.READY_WITH_WAIVERS
    assert [f.waived_by for f in report.findings] == ["bob"]
    other = _edit(
        "scope=payouts.write | idempotency=Idempotency-Key", "scope=payouts.write", broken
    )
    still = check_readiness(parse_proposal(_waived(GOOD_WAIVER, other)), TODAY)
    assert still.verdict is Verdict.BLOCKED
    assert {f.rule for f in still.blocking} == {Rule.IDEMPOTENCY}


@pytest.mark.unit
def test_expired_waiver_stops_waiving_and_is_reported() -> None:
    broken = _edit("| pagination=page_size,page_token", "")
    text = _waived(GOOD_WAIVER, broken)
    report = check_readiness(parse_proposal(text), date(2027, 3, 2))
    assert report.verdict is Verdict.BLOCKED
    assert {f.rule for f in report.blocking} == {Rule.PAGINATION, Rule.WAIVER}
    on_last_day = check_readiness(parse_proposal(text), date(2027, 3, 1))
    assert on_last_day.verdict is Verdict.READY_WITH_WAIVERS


@pytest.mark.unit
@pytest.mark.parametrize(
    ("old", "new"),
    [
        ("reason=expediency", "reason=because"),
        ("approver=bob", "approver=alice"),
        ("approver=bob", "approver="),
        ("expires=2027-03-01", "expires=2027-11-27"),
        ("why=Partner launch on 2026-12-01 cannot wait for cursor support", "why=too hard"),
    ],
)
def test_invalid_waivers_do_not_waive(old: str, new: str) -> None:
    broken = _edit("| pagination=page_size,page_token", "")
    text = _waived(_edit(old, new, GOOD_WAIVER), broken)
    report = check_readiness(parse_proposal(text), TODAY)
    assert report.verdict is Verdict.BLOCKED
    assert Rule.WAIVER in {f.rule for f in report.blocking}
    assert Rule.PAGINATION in {f.rule for f in report.blocking}


@pytest.mark.unit
def test_waiver_horizon_boundary_is_365_days() -> None:
    broken = _edit("| pagination=page_size,page_token", "")
    line = _edit("expires=2027-03-01", "expires=2027-11-26", GOOD_WAIVER)
    assert check_readiness(parse_proposal(_waived(line, broken)), TODAY).verdict is (
        Verdict.READY_WITH_WAIVERS
    )


@pytest.mark.unit
def test_auth_scope_findings_cannot_be_waived() -> None:
    broken = _edit("scope=payouts.read | pagination", "scope=* | pagination")
    line = _edit("R5", "R6", GOOD_WAIVER)
    report = check_readiness(parse_proposal(_waived(line, broken)), TODAY)
    assert report.verdict is Verdict.BLOCKED
    assert {f.rule for f in report.blocking} == {Rule.AUTH, Rule.WAIVER}


@pytest.mark.unit
def test_waiver_with_bad_date_is_a_parse_error_not_a_crash() -> None:
    text = _waived(_edit("expires=2027-03-01", "expires=next-quarter", GOOD_WAIVER))
    proposal = parse_proposal(text)
    assert proposal.waivers == []
    assert Rule.SECTIONS in _rules(text)


@pytest.mark.unit
def test_parse_extracts_front_matter_methods_and_attrs() -> None:
    p = parse_proposal(GOOD)
    assert p.front == {"id": "1042", "stage": "beta", "owner": "alice"}
    assert len(p.methods) == 5
    assert p.methods[0].verb == "POST"
    assert p.methods[1].attrs["pagination"] == "page_size,page_token"


@pytest.mark.unit
def test_normalize_path_strips_version_params_and_custom_verbs() -> None:
    assert normalize_path("/v1/payouts/{payout}:cancel") == "payouts/{}"
    assert normalize_path("/v2/a/{x}/b/{y_z}") == "a/{}/b/{}"
    assert normalize_path("/payouts") == "payouts"


@pytest.mark.unit
@pytest.mark.parametrize(
    ("audience", "stage", "changed", "expected"),
    [
        (Audience.PUBLIC, Stage.ALPHA, False, Requirement.RECOMMENDED),
        (Audience.PUBLIC, Stage.BETA, False, Requirement.REQUIRED),
        (Audience.PUBLIC, Stage.GA, True, Requirement.REQUIRED),
        (Audience.PUBLIC, Stage.GA, False, Requirement.FYI),
        (Audience.PARTNERS_FOREVER, Stage.GA, True, Requirement.RECOMMENDED),
        (Audience.PARTNERS_THEN_PUBLIC, Stage.BETA, False, Requirement.REQUIRED),
        (Audience.GOOGLERS_ONLY, Stage.GA, True, Requirement.NOT_REQUIRED),
    ],
)
def test_review_requirement_follows_the_aip_100_flowchart(
    audience: Audience, stage: Stage, changed: bool, expected: Requirement
) -> None:
    assert review_requirement(audience, stage, changed_since_beta=changed) is expected


@pytest.mark.unit
def test_alpha_never_sets_precedent() -> None:
    assert not can_cite_as_precedent(Stage.ALPHA)
    assert can_cite_as_precedent(Stage.BETA)
    assert can_cite_as_precedent(Stage.GA)


@pytest.mark.unit
def test_quorum_one_approval_to_reviewing_two_to_approved() -> None:
    a = Signoff("bob", "approve")
    b = Signoff("carol", "approve")
    assert next_state(State.DRAFT, [], "alice") is State.DRAFT
    assert next_state(State.DRAFT, [a], "alice") is State.REVIEWING
    assert next_state(State.REVIEWING, [a], "alice") is State.REVIEWING
    assert next_state(State.REVIEWING, [a, b], "alice") is State.APPROVED


@pytest.mark.unit
def test_author_and_duplicate_approvals_do_not_count() -> None:
    own = Signoff("alice", "approve")
    twice = [Signoff("bob", "approve"), Signoff("bob", "approve")]
    assert next_state(State.DRAFT, [own], "alice") is State.DRAFT
    assert next_state(State.REVIEWING, [own, *twice], "alice") is State.REVIEWING


@pytest.mark.unit
def test_changes_requested_blocks_until_the_same_reviewer_approves() -> None:
    ok = Signoff("bob", "approve")
    stop = Signoff("carol", "changes_requested")
    assert next_state(State.REVIEWING, [ok, Signoff("dan", "approve"), stop], "alice") is (
        State.REVIEWING
    )
    flipped = [ok, Signoff("dan", "approve"), stop, Signoff("carol", "approve")]
    assert next_state(State.REVIEWING, flipped, "alice") is State.APPROVED
    reverse = [Signoff("carol", "approve"), Signoff("carol", "changes_requested"), ok]
    assert next_state(State.DRAFT, reverse, "alice") is State.DRAFT


@pytest.mark.unit
def test_triage_orders_milestone_then_maturity_then_size_then_age() -> None:
    d = date(2026, 11, 1)
    reqs = [
        ReviewRequest("alpha-now", Stage.ALPHA, True, 10, d),
        ReviewRequest("ga-later", Stage.GA, False, 10, d),
        ReviewRequest("beta-now-big", Stage.BETA, True, 900, d),
        ReviewRequest("beta-now-small", Stage.BETA, True, 20, d),
        ReviewRequest("ga-now", Stage.GA, True, 500, d),
        ReviewRequest("beta-now-small-old", Stage.BETA, True, 20, date(2026, 10, 1)),
    ]
    assert [r.ident for r in triage(reqs)] == [
        "ga-now",
        "beta-now-small-old",
        "beta-now-small",
        "beta-now-big",
        "alpha-now",
        "ga-later",
    ]


@pytest.mark.unit
def test_schedule_is_one_three_four_six_weeks() -> None:
    s = review_schedule(date(2026, 11, 2))
    assert (s.queued_by, s.first_review_by, s.subsequent_review_by, s.decided_by) == (
        date(2026, 11, 9),
        date(2026, 11, 23),
        date(2026, 11, 30),
        date(2026, 12, 14),
    )


@pytest.mark.unit
def test_overdue_lists_only_unfinished_past_due_milestones() -> None:
    s = review_schedule(date(2026, 11, 2))
    assert overdue(s, date(2026, 11, 9), frozenset()) == []
    assert overdue(s, date(2026, 11, 24), frozenset({"queued"})) == ["first_review"]
    assert overdue(s, date(2026, 11, 24), frozenset()) == ["queued", "first_review"]
    assert overdue(s, date(2026, 12, 15), frozenset({"queued", "first_review"})) == [
        "subsequent_review",
        "decided",
    ]
