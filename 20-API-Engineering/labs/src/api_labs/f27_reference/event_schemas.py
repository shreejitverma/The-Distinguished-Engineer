"""The ASGI 3.0 event dictionary reference as data, plus a validator.

Every row is transcribed from asgiref 3.13.0 `specs/www.rst` (HTTP and WebSocket spec 2.5),
`specs/lifespan.rst` (2.0) and `docs/extensions.rst`.
`validate_event` implements the rules in `specs/asgi.rst` "Error Handling": unknown keys are
allowed, missing required keys and wrong Python types are errors.
"""

from __future__ import annotations

from dataclasses import dataclass
from typing import TYPE_CHECKING, Any, Final, Literal, cast

if TYPE_CHECKING:
    from collections.abc import Mapping, Sequence

Direction = Literal["receive", "send"]

_MISSING: Final = object()


@dataclass(frozen=True)
class Key:
    """One key of an event dictionary."""

    name: str
    kinds: tuple[type, ...]
    required: bool = False
    default: object = _MISSING


@dataclass(frozen=True)
class EventSpec:
    """One event type: who sends it, its keys, and where the spec defines it."""

    type: str
    direction: Direction
    keys: tuple[Key, ...]
    source: str
    extension: str | None = None


_HEADERS = (list, tuple)
_STR = (str,)
_BYTES = (bytes,)
_INT = (int,)
_BOOL = (bool,)


def _k(
    name: str, kinds: tuple[type, ...], *, required: bool = False, default: object = _MISSING
) -> Key:
    return Key(name, kinds, required, default)


_WWW = "specs/www.rst"
_LIFESPAN = "specs/lifespan.rst"
_EXT = "docs/extensions.rst"

EVENTS: Final[tuple[EventSpec, ...]] = (
    EventSpec("lifespan.startup", "receive", (), _LIFESPAN),
    EventSpec("lifespan.startup.complete", "send", (), _LIFESPAN),
    EventSpec("lifespan.startup.failed", "send", (_k("message", _STR, default=""),), _LIFESPAN),
    EventSpec("lifespan.shutdown", "receive", (), _LIFESPAN),
    EventSpec("lifespan.shutdown.complete", "send", (), _LIFESPAN),
    EventSpec("lifespan.shutdown.failed", "send", (_k("message", _STR, default=""),), _LIFESPAN),
    EventSpec(
        "http.request",
        "receive",
        (_k("body", _BYTES, default=b""), _k("more_body", _BOOL, default=False)),
        _WWW,
    ),
    EventSpec(
        "http.response.start",
        "send",
        (
            _k("status", _INT, required=True),
            _k("headers", _HEADERS, default=()),
            _k("trailers", _BOOL, default=False),
        ),
        _WWW,
    ),
    EventSpec(
        "http.response.body",
        "send",
        (_k("body", _BYTES, default=b""), _k("more_body", _BOOL, default=False)),
        _WWW,
    ),
    EventSpec("http.disconnect", "receive", (), _WWW),
    EventSpec("websocket.connect", "receive", (), _WWW),
    EventSpec(
        "websocket.accept",
        "send",
        (_k("subprotocol", (str, type(None)), default=None), _k("headers", _HEADERS, default=())),
        _WWW,
    ),
    EventSpec(
        "websocket.receive",
        "receive",
        (
            _k("bytes", (bytes, type(None)), default=None),
            _k("text", (str, type(None)), default=None),
        ),
        _WWW,
    ),
    EventSpec(
        "websocket.send",
        "send",
        (
            _k("bytes", (bytes, type(None)), default=None),
            _k("text", (str, type(None)), default=None),
        ),
        _WWW,
    ),
    EventSpec(
        "websocket.disconnect",
        "receive",
        (_k("code", _INT, required=True), _k("reason", (str, type(None)), default="")),
        _WWW,
    ),
    EventSpec(
        "websocket.close",
        "send",
        (_k("code", _INT, default=1000), _k("reason", (str, type(None)), default="")),
        _WWW,
    ),
    EventSpec(
        "websocket.http.response.start",
        "send",
        (
            _k("status", _INT, required=True),
            _k("headers", _HEADERS, default=()),
        ),
        _EXT,
        "websocket.http.response",
    ),
    EventSpec(
        "websocket.http.response.body",
        "send",
        (_k("body", _BYTES, default=b""), _k("more_body", _BOOL, default=False)),
        _EXT,
        "websocket.http.response",
    ),
    EventSpec(
        "http.response.push",
        "send",
        (_k("path", _STR, required=True), _k("headers", _HEADERS, default=())),
        _EXT,
        "http.response.push",
    ),
    EventSpec(
        "http.response.zerocopysend",
        "send",
        (
            _k("file", (object,), required=True),
            _k("offset", _INT),
            _k("count", _INT),
            _k("more_body", _BOOL, default=False),
        ),
        _EXT,
        "http.response.zerocopysend",
    ),
    EventSpec(
        "http.response.pathsend",
        "send",
        (_k("path", _STR, required=True),),
        _EXT,
        "http.response.pathsend",
    ),
    EventSpec(
        "http.response.early_hint",
        "send",
        (_k("links", _HEADERS, required=True),),
        _EXT,
        "http.response.early_hint",
    ),
    EventSpec(
        "http.response.trailers",
        "send",
        (_k("headers", _HEADERS, required=True), _k("more_trailers", _BOOL, default=False)),
        _EXT,
        "http.response.trailers",
    ),
    EventSpec(
        "http.response.debug",
        "send",
        (_k("info", (dict,), required=True),),
        _EXT,
        "http.response.debug",
    ),
)

BY_TYPE: Final[Mapping[str, EventSpec]] = {spec.type: spec for spec in EVENTS}

# Messages the spec allows an application or server to carry; only these Python types are legal.
_WIRE_TYPES: Final = (bytes, str, int, float, list, tuple, dict, bool, type(None))


def validate_event(message: Mapping[str, Any], direction: Direction) -> list[str]:
    """Return a list of problems with `message`; an empty list means it conforms."""
    problems: list[str] = []
    event_type = message.get("type")
    if not isinstance(event_type, str):
        return ["missing or non-str 'type'"]
    spec = BY_TYPE.get(event_type)
    if spec is None:
        return [f"unknown event type {event_type!r}"]
    if spec.direction != direction:
        problems.append(f"{event_type} is a {spec.direction} event, seen on {direction}")
    for key in spec.keys:
        if key.name not in message:
            if key.required:
                problems.append(f"{event_type}: missing required key {key.name!r}")
            continue
        value = message[key.name]
        if not isinstance(value, key.kinds):
            problems.append(f"{event_type}: {key.name!r} has type {type(value).__name__}")
        elif key.name == "headers":
            problems.extend(_check_headers(event_type, cast("Sequence[object]", value), direction))
    if event_type in {"websocket.receive", "websocket.send"}:
        present = [n for n in ("bytes", "text") if message.get(n) is not None]
        if len(present) != 1:
            problems.append(f"{event_type}: exactly one of bytes/text must be non-None")
    return problems


def _check_headers(event_type: str, headers: Sequence[object], direction: Direction) -> list[str]:
    problems: list[str] = []
    for item in headers:
        if not (isinstance(item, (list, tuple)) and len(cast("Sequence[object]", item)) == 2):
            problems.append(f"{event_type}: header item is not a 2-item pair")
            continue
        name, value = cast("Sequence[object]", item)
        if not (isinstance(name, bytes) and isinstance(value, bytes)):
            problems.append(f"{event_type}: header {name!r} is not a bytes pair")
        elif direction == "send" and name != name.lower():
            problems.append(f"{event_type}: header name {name!r} is not lowercase")
    return problems


def defaults_for(event_type: str) -> dict[str, object]:
    """The documented default of every optional key that has one."""
    spec = BY_TYPE[event_type]
    return {k.name: k.default for k in spec.keys if k.default is not _MISSING}


def is_wire_serializable(value: object) -> bool:
    """True when `value` uses only the types asgi.rst "Events" allows, recursively."""
    if isinstance(value, bool):
        return True
    if isinstance(value, int):
        return -(2**63) <= value < 2**63
    if isinstance(value, float):
        return value == value and value not in (float("inf"), float("-inf"))
    if isinstance(value, (list, tuple)):
        return all(is_wire_serializable(v) for v in cast("Sequence[object]", value))
    if isinstance(value, dict):
        return all(
            isinstance(k, str) and is_wire_serializable(v)
            for k, v in cast("dict[object, object]", value).items()
        )
    return isinstance(value, (bytes, str, type(None)))
