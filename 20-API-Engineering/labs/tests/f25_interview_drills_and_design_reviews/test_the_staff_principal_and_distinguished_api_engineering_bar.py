"""Lab for The-Staff-Principal-and-Distinguished-API-Engineering-Bar."""

from __future__ import annotations

import copy
from dataclasses import dataclass
from typing import Any

import pytest

from api_labs.f25_interview_drills_and_design_reviews.seniority_bar import (
    Change,
    Direction,
    OrderStatus,
    RetryThrottle,
    StrictOrder,
    TolerantOrder,
    Verdict,
    allowed_downtime_minutes,
    attempt_amplification,
    burn_rate_for,
    classify,
    hours_to_exhaust,
    is_breaking,
    littles_law_in_flight,
    misaligned_timeouts,
    mm1_mean_response_s,
    oracle_breaks,
    parse_with,
    serial_availability,
    simulate_retry_chain,
)

# ---------------------------------------------------------------------------
# retry amplification and throttling
# ---------------------------------------------------------------------------


@pytest.mark.unit
def test_attempt_amplification_is_the_product_of_per_layer_attempts() -> None:
    assert attempt_amplification([4, 4, 4]) == 64  # SRE book: 3 retries at 3 layers
    assert attempt_amplification([3, 3, 3, 3, 3]) == 243  # AWS Builders' Library: 243x
    assert attempt_amplification([4, 4, 4, 4, 4]) == 1024
    assert attempt_amplification([1, 1, 1]) == 1
    with pytest.raises(ValueError, match="attempts"):
        attempt_amplification([0])


@pytest.mark.unit
def test_unthrottled_chain_hits_the_bottom_64x_during_a_total_outage() -> None:
    result = simulate_retry_chain([4, 4, 4], 1.0, 100, throttle=False)
    assert result.bottom_attempts == 64 * 100
    assert result.amplification == 64.0
    assert result.user_successes == 0


@pytest.mark.unit
def test_throttle_bounds_amplification_during_a_total_outage() -> None:
    result = simulate_retry_chain([4, 4, 4], 1.0, 1000, throttle=True)
    assert result.user_successes == 0
    assert result.amplification < 1.05
    # the first request still pays a one-time burst while every bucket drains from 10 to 5
    first = simulate_retry_chain([4, 4, 4], 1.0, 1, throttle=True)
    assert first.bottom_attempts > 1


@pytest.mark.unit
def test_healthy_dependency_sees_no_retries_with_or_without_throttle() -> None:
    for throttle in (False, True):
        result = simulate_retry_chain([4, 4, 4], 0.0, 500, throttle=throttle)
        assert result.amplification == 1.0
        assert result.user_successes == 500


@pytest.mark.unit
def test_throttle_costs_availability_above_its_break_even_failure_rate() -> None:
    # break-even failure fraction is token_ratio / (1 + token_ratio) = 0.1 / 1.1 = 9.09%
    low_free = simulate_retry_chain([4, 4, 4], 0.05, 5000, throttle=False)
    low_thr = simulate_retry_chain([4, 4, 4], 0.05, 5000, throttle=True)
    assert low_free.user_successes == low_thr.user_successes == 5000
    high_free = simulate_retry_chain([4, 4, 4], 0.30, 5000, throttle=False)
    high_thr = simulate_retry_chain([4, 4, 4], 0.30, 5000, throttle=True)
    assert high_free.user_successes == 5000
    assert high_thr.user_successes < 0.8 * 5000
    assert high_thr.amplification < high_free.amplification


@pytest.mark.unit
def test_retry_throttle_follows_grpc_a6_token_rules() -> None:
    throttle = RetryThrottle(max_tokens=10, token_ratio=0.1)
    assert throttle.allows_retry()
    for _ in range(4):
        throttle.record_failure()
    assert throttle.tokens == 6.0
    assert throttle.allows_retry()
    throttle.record_failure()
    assert throttle.tokens == 5.0
    assert not throttle.allows_retry()  # <= max_tokens / 2 blocks retries
    throttle.record_success()
    assert throttle.allows_retry()  # 5.1 > 5
    for _ in range(1000):
        throttle.record_success()
    assert throttle.tokens == 10.0  # capped at max_tokens
    for _ in range(100):
        throttle.record_failure()
    assert throttle.tokens == 0.0  # floored at zero
    with pytest.raises(ValueError, match="max_tokens"):
        RetryThrottle(max_tokens=1001)
    with pytest.raises(ValueError, match="token_ratio"):
        RetryThrottle(token_ratio=0)


@pytest.mark.unit
def test_misaligned_timeouts_flags_outer_layers_that_give_up_early() -> None:
    assert misaligned_timeouts([1.0, 0.5, 0.2], [1, 3, 3]) == [0, 1]
    assert misaligned_timeouts([2.5, 0.7, 0.2], [1, 3, 3]) == []
    assert misaligned_timeouts([2.0, 0.5, 0.2], [1, 3, 3]) == [1]
    with pytest.raises(ValueError, match="same length"):
        misaligned_timeouts([1.0], [1, 2])


# ---------------------------------------------------------------------------
# SLO, availability, and queueing arithmetic
# ---------------------------------------------------------------------------


@pytest.mark.unit
def test_burn_rates_match_the_sre_workbook_table() -> None:
    assert burn_rate_for(0.02, 1) == pytest.approx(14.4)
    assert burn_rate_for(0.05, 6) == pytest.approx(6.0)
    assert burn_rate_for(0.10, 72) == pytest.approx(1.0)
    assert burn_rate_for(0.05, 1) == pytest.approx(36.0)
    assert hours_to_exhaust(1.0) == 720.0
    assert hours_to_exhaust(35.0) == pytest.approx(20.571, abs=0.001)
    with pytest.raises(ValueError, match="budget_fraction"):
        burn_rate_for(0, 1)


@pytest.mark.unit
def test_availability_and_queueing_arithmetic() -> None:
    assert allowed_downtime_minutes(0.999) == pytest.approx(43.2)
    assert serial_availability([0.999, 0.999, 0.999]) == pytest.approx(0.997002999)
    assert serial_availability([0.999, 0.999, 0.999]) < 0.999
    assert mm1_mean_response_s(0.01, 0.5) == pytest.approx(0.02)
    assert mm1_mean_response_s(0.01, 0.9) == pytest.approx(0.10)
    assert mm1_mean_response_s(0.01, 0.99) == pytest.approx(1.0)
    assert littles_law_in_flight(2000, 0.05) == pytest.approx(100.0)
    with pytest.raises(ValueError, match="utilization"):
        mm1_mean_response_s(0.01, 1.0)


# ---------------------------------------------------------------------------
# direction-aware contract compatibility, cross-checked by a validation oracle
# ---------------------------------------------------------------------------

BASE: dict[str, Any] = {
    "properties": {
        "id": {"type": "integer"},
        "status": {"enum": ["pending", "paid"]},
        "note": {"type": ["string", "null"]},
    },
    "required": ["id"],
}


def _mutated(**edits: Any) -> dict[str, Any]:
    schema = copy.deepcopy(BASE)
    for key, value in edits.items():
        schema[key] = value
    return schema


def _with_props(**props: dict[str, Any]) -> dict[str, Any]:
    schema = copy.deepcopy(BASE)
    schema["properties"].update(props)
    return schema


def _without(name: str) -> dict[str, Any]:
    schema = copy.deepcopy(BASE)
    del schema["properties"][name]
    return schema


CLOSED: dict[str, Any] = {**copy.deepcopy(BASE), "additionalProperties": False}


@dataclass(frozen=True)
class Case:
    label: str
    old: dict[str, Any]
    new: dict[str, Any]
    direction: Direction
    verdict: Verdict
    rule: str


CASES = [
    Case(
        "req add optional constrained",
        BASE,
        _with_props(coupon={"type": "string"}),
        Direction.REQUEST,
        Verdict.RISKY,
        "property-added",
    ),
    Case(
        "req add optional unconstrained",
        BASE,
        _with_props(coupon={}),
        Direction.REQUEST,
        Verdict.SAFE,
        "property-added",
    ),
    Case(
        "req add optional to closed schema",
        CLOSED,
        {**_with_props(coupon={"type": "string"}), "additionalProperties": False},
        Direction.REQUEST,
        Verdict.SAFE,
        "property-added",
    ),
    Case(
        "req add required",
        BASE,
        {**_with_props(currency={"type": "string"}), "required": ["id", "currency"]},
        Direction.REQUEST,
        Verdict.BREAKING,
        "property-added-required",
    ),
    Case(
        "req remove enum value",
        BASE,
        _with_props(status={"enum": ["pending"]}),
        Direction.REQUEST,
        Verdict.BREAKING,
        "enum-value-removed",
    ),
    Case(
        "req add enum value",
        BASE,
        _with_props(status={"enum": ["pending", "paid", "refunded"]}),
        Direction.REQUEST,
        Verdict.SAFE,
        "enum-value-added",
    ),
    Case(
        "req narrow type",
        BASE,
        _with_props(note={"type": "string"}),
        Direction.REQUEST,
        Verdict.BREAKING,
        "type-narrowed",
    ),
    Case(
        "req widen type",
        BASE,
        _with_props(note={"type": ["string", "null", "integer"]}),
        Direction.REQUEST,
        Verdict.SAFE,
        "type-widened",
    ),
    Case(
        "req optional to required",
        BASE,
        _mutated(required=["id", "note"]),
        Direction.REQUEST,
        Verdict.BREAKING,
        "required-changed",
    ),
    Case(
        "req required to optional",
        BASE,
        _mutated(required=[]),
        Direction.REQUEST,
        Verdict.SAFE,
        "required-changed",
    ),
    Case(
        "req remove property open",
        BASE,
        _without("note"),
        Direction.REQUEST,
        Verdict.RISKY,
        "property-removed",
    ),
    Case(
        "req remove property closed",
        CLOSED,
        {**_without("note"), "additionalProperties": False},
        Direction.REQUEST,
        Verdict.BREAKING,
        "property-removed",
    ),
    Case(
        "req close the schema",
        BASE,
        CLOSED,
        Direction.REQUEST,
        Verdict.BREAKING,
        "additional-properties-changed",
    ),
    Case(
        "req replace enum values",
        BASE,
        _with_props(status={"enum": ["pending", "refunded"]}),
        Direction.REQUEST,
        Verdict.BREAKING,
        "enum-replaced",
    ),
    Case(
        "resp add property open",
        BASE,
        _with_props(coupon={"type": "string"}),
        Direction.RESPONSE,
        Verdict.SAFE,
        "property-added",
    ),
    Case(
        "resp add property closed",
        CLOSED,
        {**_with_props(coupon={"type": "string"}), "additionalProperties": False},
        Direction.RESPONSE,
        Verdict.BREAKING,
        "property-added",
    ),
    Case(
        "resp add enum value",
        BASE,
        _with_props(status={"enum": ["pending", "paid", "refunded"]}),
        Direction.RESPONSE,
        Verdict.BREAKING,
        "enum-value-added",
    ),
    Case(
        "resp remove enum value",
        BASE,
        _with_props(status={"enum": ["pending"]}),
        Direction.RESPONSE,
        Verdict.SAFE,
        "enum-value-removed",
    ),
    Case(
        "resp remove required property",
        BASE,
        _without("id"),
        Direction.RESPONSE,
        Verdict.BREAKING,
        "property-removed",
    ),
    Case(
        "resp remove optional property",
        BASE,
        _without("note"),
        Direction.RESPONSE,
        Verdict.RISKY,
        "property-removed",
    ),
    Case(
        "resp required to optional",
        BASE,
        _mutated(required=[]),
        Direction.RESPONSE,
        Verdict.BREAKING,
        "required-changed",
    ),
    Case(
        "resp optional to required",
        BASE,
        _mutated(required=["id", "note"]),
        Direction.RESPONSE,
        Verdict.SAFE,
        "required-changed",
    ),
    Case(
        "resp widen type",
        BASE,
        _with_props(note={"type": ["string", "null", "integer"]}),
        Direction.RESPONSE,
        Verdict.BREAKING,
        "type-widened",
    ),
    Case(
        "resp narrow type",
        BASE,
        _with_props(note={"type": "string"}),
        Direction.RESPONSE,
        Verdict.SAFE,
        "type-narrowed",
    ),
    Case(
        "resp open the schema",
        CLOSED,
        BASE,
        Direction.RESPONSE,
        Verdict.BREAKING,
        "additional-properties-changed",
    ),
]


SCHEMA_PESSIMISTIC = {"req add optional constrained", "resp remove optional property"}


def _single(changes: list[Change]) -> Change:
    assert len(changes) == 1, changes
    return changes[0]


@pytest.mark.unit
@pytest.mark.parametrize("case", CASES, ids=[c.label for c in CASES])
def test_classifier_verdict_and_rule(case: Case) -> None:
    change = _single(classify(case.old, case.new, case.direction))
    assert (change.verdict, change.rule) == (case.verdict, case.rule)


@pytest.mark.unit
@pytest.mark.parametrize("case", CASES, ids=[c.label for c in CASES])
def test_classifier_agrees_with_the_validation_oracle(case: Case) -> None:
    broken = oracle_breaks(case.old, case.new, case.direction)
    if case.verdict is Verdict.BREAKING:
        assert broken, "classifier cried wolf: no counterexample instance exists"
    elif case.verdict is Verdict.SAFE:
        assert not broken, "classifier missed a counterexample instance"
    else:
        # RISKY is the gap between schema validity and consumer reality: either the oracle is
        # pessimistic about an undeclared field, or the schema accepts a silent behavior loss.
        assert broken == (case.label in SCHEMA_PESSIMISTIC)


@pytest.mark.unit
def test_oracle_finds_the_hyrum_break_that_a_naive_additive_rule_misses() -> None:
    new = _with_props(coupon={"type": "string"})
    assert oracle_breaks(BASE, new, Direction.REQUEST)  # a client already sending coupon=1
    assert not oracle_breaks(BASE, _with_props(coupon={}), Direction.REQUEST)


@pytest.mark.unit
def test_the_same_change_flips_verdict_with_direction() -> None:
    widened = _with_props(status={"enum": ["pending", "paid", "refunded"]})
    request = _single(classify(BASE, widened, Direction.REQUEST))
    response = _single(classify(BASE, widened, Direction.RESPONSE))
    assert request.verdict is Verdict.SAFE
    assert response.verdict is Verdict.BREAKING
    assert not oracle_breaks(BASE, widened, Direction.REQUEST)
    assert oracle_breaks(BASE, widened, Direction.RESPONSE)


@pytest.mark.unit
def test_identical_schemas_have_no_changes() -> None:
    assert classify(BASE, copy.deepcopy(BASE), Direction.REQUEST) == []
    assert not oracle_breaks(BASE, copy.deepcopy(BASE), Direction.RESPONSE)


# ---------------------------------------------------------------------------
# the closed-enum client trap and the tolerant reader
# ---------------------------------------------------------------------------

NEW_VALUE: dict[str, Any] = {"id": 1, "status": "refunded"}
NEW_FIELD: dict[str, Any] = {"id": 1, "status": "paid", "coupon": "X"}


@pytest.mark.unit
def test_closed_enum_client_rejects_a_value_the_server_just_added() -> None:
    assert parse_with(StrictOrder, {"id": 1, "status": "paid"}) is not None
    assert parse_with(StrictOrder, NEW_VALUE) is None


@pytest.mark.unit
def test_forbid_extra_client_rejects_a_field_the_server_just_added() -> None:
    assert parse_with(StrictOrder, NEW_FIELD) is None


@pytest.mark.unit
def test_tolerant_reader_survives_both_additive_changes() -> None:
    value = parse_with(TolerantOrder, NEW_VALUE)
    assert isinstance(value, TolerantOrder)
    assert value.status is OrderStatus.UNKNOWN
    field = parse_with(TolerantOrder, NEW_FIELD)
    assert isinstance(field, TolerantOrder)
    assert field.status is OrderStatus.PAID
    assert not hasattr(field, "coupon")


@pytest.mark.unit
def test_classifier_predicts_the_client_failures() -> None:
    old = {"properties": {"status": {"enum": ["pending", "paid"]}}, "required": ["status"]}
    new = {
        "properties": {"status": {"enum": ["pending", "paid", "refunded"]}},
        "required": ["status"],
    }
    assert is_breaking(classify(old, new, Direction.RESPONSE))
    assert parse_with(StrictOrder, NEW_VALUE) is None
