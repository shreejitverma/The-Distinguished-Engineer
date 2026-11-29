"""Executable arithmetic and classifiers behind the staff-plus API interview bar.

Four small, deterministic mechanisms that a senior answer must be able to derive on a whiteboard:

* retry amplification across layers, and the gRPC A6 retry-throttling token bucket that bounds it;
* a timeout ladder check (an outer layer must outlive the worst case of the inner layer);
* error-budget burn-rate arithmetic from the Google SRE Workbook;
* a request/response direction-aware JSON Schema compatibility classifier, cross-checked by an
  independent validation oracle, plus the closed-enum client trap it predicts.
"""

from __future__ import annotations

import itertools
import random
from collections.abc import Callable, Mapping, Sequence
from dataclasses import dataclass
from enum import Enum, StrEnum
from typing import Any, Literal

from jsonschema import Draft202012Validator  # type: ignore[import-untyped]
from pydantic import BaseModel, ConfigDict, ValidationError

# ---------------------------------------------------------------------------
# 1. Retry amplification and the gRPC A6 retry throttle
# ---------------------------------------------------------------------------


def attempt_amplification(attempts_per_layer: Sequence[int]) -> int:
    """Worst-case attempts on the deepest dependency for one top-level request.

    Every layer that retries multiplies the work of the layers below it, so the worst case is the
    product of per-layer attempt counts (attempts include the original try).
    """
    if any(a < 1 for a in attempts_per_layer):
        raise ValueError("attempts per layer must be >= 1")
    total = 1
    for attempts in attempts_per_layer:
        total *= attempts
    return total


class RetryThrottle:
    """Per-server token bucket from gRPC proposal A6 (`retryThrottling`).

    The count starts at `max_tokens`, a failed RPC subtracts 1, a successful RPC adds
    `token_ratio`, and retries are refused while the count is <= `max_tokens / 2`.
    """

    def __init__(self, max_tokens: int = 10, token_ratio: float = 0.1) -> None:
        if not 0 < max_tokens <= 1000:
            raise ValueError("max_tokens must be in (0, 1000]")
        if token_ratio <= 0:
            raise ValueError("token_ratio must be > 0")
        self.max_tokens = float(max_tokens)
        self.token_ratio = token_ratio
        self.tokens = float(max_tokens)

    def allows_retry(self) -> bool:
        return self.tokens > self.max_tokens / 2

    def record_failure(self) -> None:
        self.tokens = max(0.0, self.tokens - 1.0)

    def record_success(self) -> None:
        self.tokens = min(self.max_tokens, self.tokens + self.token_ratio)


@dataclass(frozen=True)
class StormResult:
    """Outcome of replaying `requests` top-level calls through a retrying call chain."""

    requests: int
    bottom_attempts: int
    user_successes: int

    @property
    def amplification(self) -> float:
        return self.bottom_attempts / self.requests


def simulate_retry_chain(
    attempts_per_layer: Sequence[int],
    bottom_failure_rate: float,
    requests: int,
    *,
    throttle: bool,
    seed: int = 0,
) -> StormResult:
    """Replay `requests` calls through a chain of retrying layers over a flaky dependency.

    Each layer retries its callee up to its attempt budget. With `throttle=True` every layer owns
    its own `RetryThrottle`. The bottom dependency fails independently with `bottom_failure_rate`,
    drawn from `random.Random(seed)`, so a run is reproducible.
    """
    rng = random.Random(seed)  # noqa: S311 - deterministic simulation, not security
    throttles = [RetryThrottle() if throttle else None for _ in attempts_per_layer]
    bottom_attempts = 0

    def bottom() -> bool:
        nonlocal bottom_attempts
        bottom_attempts += 1
        return rng.random() >= bottom_failure_rate

    def call(depth: int) -> bool:
        if depth == len(attempts_per_layer):
            return bottom()
        layer_throttle = throttles[depth]
        for attempt in range(attempts_per_layer[depth]):
            if attempt > 0 and layer_throttle is not None and not layer_throttle.allows_retry():
                break
            ok = call(depth + 1)
            if layer_throttle is not None:
                if ok:
                    layer_throttle.record_success()
                else:
                    layer_throttle.record_failure()
            if ok:
                return True
        return False

    successes = sum(1 for _ in range(requests) if call(0))
    return StormResult(requests, bottom_attempts, successes)


def misaligned_timeouts(per_attempt_s: Sequence[float], attempts: Sequence[int]) -> list[int]:
    """Return indexes of layers whose timeout is shorter than their callee's worst case.

    Layer `i` waits `per_attempt_s[i]` for layer `i + 1`, which may spend
    `attempts[i + 1] * per_attempt_s[i + 1]` before it gives up (backoff ignored, so this is a
    lower bound). When the outer wait is shorter, the outer layer abandons a call that the inner
    layer keeps working on.
    """
    if len(per_attempt_s) != len(attempts):
        raise ValueError("per_attempt_s and attempts must have the same length")
    return [
        i
        for i in range(len(per_attempt_s) - 1)
        if per_attempt_s[i] < attempts[i + 1] * per_attempt_s[i + 1]
    ]


# ---------------------------------------------------------------------------
# 2. Error budgets, burn rates, availability, and queueing arithmetic
# ---------------------------------------------------------------------------


def burn_rate_for(budget_fraction: float, window_hours: float, period_days: int = 30) -> float:
    """Burn rate that spends `budget_fraction` of the period's error budget in `window_hours`."""
    if not 0 < budget_fraction <= 1:
        raise ValueError("budget_fraction must be in (0, 1]")
    if window_hours <= 0:
        raise ValueError("window_hours must be > 0")
    return budget_fraction * (period_days * 24) / window_hours


def hours_to_exhaust(burn_rate: float, period_days: int = 30) -> float:
    """Hours until a constant `burn_rate` consumes the whole budget (burn rate 1 = the period)."""
    if burn_rate <= 0:
        raise ValueError("burn_rate must be > 0")
    return period_days * 24 / burn_rate


def allowed_downtime_minutes(slo: float, period_days: int = 30) -> float:
    """Minutes of full outage an availability SLO permits in the period."""
    if not 0 < slo < 1:
        raise ValueError("slo must be in (0, 1)")
    return (1 - slo) * period_days * 24 * 60


def serial_availability(availabilities: Sequence[float]) -> float:
    """Availability of a request that needs every dependency in series (independent failures)."""
    result = 1.0
    for availability in availabilities:
        if not 0 <= availability <= 1:
            raise ValueError("availability must be in [0, 1]")
        result *= availability
    return result


def mm1_mean_response_s(service_time_s: float, utilization: float) -> float:
    """Mean response time of an M/M/1 queue: `S / (1 - rho)`."""
    if service_time_s <= 0:
        raise ValueError("service_time_s must be > 0")
    if not 0 <= utilization < 1:
        raise ValueError("utilization must be in [0, 1)")
    return service_time_s / (1 - utilization)


def littles_law_in_flight(requests_per_s: float, latency_s: float) -> float:
    """Little's law: mean requests in flight `L = lambda * W`."""
    return requests_per_s * latency_s


# ---------------------------------------------------------------------------
# 3. Direction-aware contract compatibility
# ---------------------------------------------------------------------------

Schema = Mapping[str, Any]


class Direction(Enum):
    """Who produces the payload: a client sending a request or a server sending a response."""

    REQUEST = "request"
    RESPONSE = "response"


class Verdict(Enum):
    SAFE = "safe"
    RISKY = "risky"
    BREAKING = "breaking"


@dataclass(frozen=True)
class Change:
    path: str
    rule: str
    verdict: Verdict


def _types(prop: Schema) -> frozenset[str] | None:
    raw = prop.get("type")
    if raw is None:
        return None
    return frozenset([raw] if isinstance(raw, str) else raw)


def _enum(prop: Schema) -> frozenset[Any] | None:
    raw = prop.get("enum")
    return None if raw is None else frozenset(raw)


def _open(schema: Schema) -> bool:
    return bool(schema.get("additionalProperties", True))


def _verdict(breaking: bool) -> Verdict:
    return Verdict.BREAKING if breaking else Verdict.SAFE


def _property_changes(
    name: str, old: Schema, new: Schema, was_required: bool, now_required: bool, d: Direction
) -> list[Change]:
    out: list[Change] = []
    request = d is Direction.REQUEST
    if was_required != now_required:
        # request: optional -> required rejects old payloads; response: required -> optional
        # lets the server omit a field that old clients may assume is present.
        breaking = now_required if request else was_required
        out.append(Change(name, "required-changed", _verdict(breaking)))
    old_t, new_t = _types(old), _types(new)
    if old_t != new_t:
        widened = new_t is None if old_t is None or new_t is None else old_t < new_t
        # request: widening is safe; response: widening lets the server emit new types.
        out.append(
            Change(
                name, "type-widened" if widened else "type-narrowed", _verdict(widened != request)
            )
        )
    old_e, new_e = _enum(old), _enum(new)
    if old_e != new_e:
        if old_e is not None and new_e is not None and (new_e - old_e) and (old_e - new_e):
            out.append(Change(name, "enum-replaced", Verdict.BREAKING))
            return out
        widened = new_e is None if old_e is None or new_e is None else old_e < new_e
        rule = "enum-value-added" if widened else "enum-value-removed"
        out.append(Change(name, rule, _verdict(widened != request)))
    return out


def classify(old: Schema, new: Schema, direction: Direction) -> list[Change]:
    """Classify the change from `old` to `new` for clients that were built against `old`.

    The schemas are an object-schema subset: `properties` (each with optional `type` and `enum`),
    `required`, and `additionalProperties`. `REQUEST` asks whether every payload the old server
    accepted is still accepted; `RESPONSE` asks whether every payload the new server emits still
    satisfies a client written against `old`.
    """
    request = direction is Direction.REQUEST
    old_props: Mapping[str, Schema] = old.get("properties", {})
    new_props: Mapping[str, Schema] = new.get("properties", {})
    old_req = frozenset(old.get("required", ()))
    new_req = frozenset(new.get("required", ()))
    changes: list[Change] = []

    for name in sorted(old_props.keys() | new_props.keys()):
        if name not in old_props:
            breaking = name in new_req if request else not _open(old)
            rule = "property-added-required" if name in new_req else "property-added"
            verdict = _verdict(breaking)
            constrained = bool(new_props[name].keys() & {"type", "enum"})
            if request and verdict is Verdict.SAFE and _open(old) and constrained:
                # a client may already send an undeclared field with this name and another type
                verdict = Verdict.RISKY
            changes.append(Change(name, rule, verdict))
        elif name not in new_props:
            if request:
                # a closed new schema rejects it; an open one accepts and silently ignores it
                verdict = Verdict.RISKY if _open(new) else Verdict.BREAKING
            else:
                verdict = Verdict.BREAKING if name in old_req else Verdict.RISKY
            changes.append(Change(name, "property-removed", verdict))
        else:
            changes.extend(
                _property_changes(
                    name,
                    old_props[name],
                    new_props[name],
                    name in old_req,
                    name in new_req,
                    direction,
                )
            )

    if _open(old) != _open(new):
        opens = _open(new)
        changes.append(
            Change("*", "additional-properties-changed", _verdict(not opens if request else opens))
        )
    return changes


def is_breaking(changes: Sequence[Change]) -> bool:
    return any(c.verdict is Verdict.BREAKING for c in changes)


_SAMPLE_VALUES: tuple[Any, ...] = (1, "a", "z", None)


def _instances(old: Schema, new: Schema) -> list[dict[str, Any]]:
    names = sorted(set(old.get("properties", {})) | set(new.get("properties", {})) | {"extra"})
    candidates: list[list[Any]] = []
    absent = object()
    for name in names:
        values: list[Any] = [absent, *_SAMPLE_VALUES]
        for schema in (old, new):
            enum = schema.get("properties", {}).get(name, {}).get("enum")
            if enum:
                values.extend(v for v in enum if v not in values)
        candidates.append(values)
    out: list[dict[str, Any]] = []
    for combo in itertools.product(*candidates):
        out.append({n: v for n, v in zip(names, combo, strict=True) if v is not absent})
    return out


def oracle_breaks(old: Schema, new: Schema, direction: Direction) -> bool:
    """Independent check: find a concrete instance that the compatibility direction forbids.

    REQUEST: an instance valid under `old` that `new` rejects. RESPONSE: an instance valid under
    `new` that `old` rejects. Instances are drawn from a finite product of sample values, so a
    `False` result means "no counterexample in the corpus". The oracle models an undeclared
    property as unconstrained, so it is deliberately more pessimistic than the classifier for
    some removed and newly declared properties, which the classifier reports as `RISKY`.
    """
    full_old = {"type": "object", **old}
    full_new = {"type": "object", **new}
    old_v: Any = Draft202012Validator(full_old)
    new_v: Any = Draft202012Validator(full_new)
    producer, consumer = (old_v, new_v) if direction is Direction.REQUEST else (new_v, old_v)
    return any(
        producer.is_valid(instance) and not consumer.is_valid(instance)
        for instance in _instances(old, new)
    )


# ---------------------------------------------------------------------------
# 4. The closed-enum client trap and the tolerant reader that avoids it
# ---------------------------------------------------------------------------


class OrderStatus(StrEnum):
    """Enum with a protobuf-style UNKNOWN fallback via `_missing_`."""

    PENDING = "pending"
    PAID = "paid"
    UNKNOWN = "unknown"

    @classmethod
    def _missing_(cls, value: object) -> OrderStatus:
        return cls.UNKNOWN


class StrictOrder(BaseModel):
    """A client model written the way many generated SDKs are: closed enum, no extras."""

    model_config = ConfigDict(extra="forbid")

    id: int
    status: Literal["pending", "paid"]


class TolerantOrder(BaseModel):
    """Tolerant reader: ignores unknown fields (pydantic default) and maps unknown enum values."""

    id: int
    status: OrderStatus


def parse_with(model: Callable[..., BaseModel], payload: Mapping[str, Any]) -> BaseModel | None:
    """Return the parsed model, or `None` when validation rejects the payload."""
    try:
        return model(**payload)
    except ValidationError:
        return None
