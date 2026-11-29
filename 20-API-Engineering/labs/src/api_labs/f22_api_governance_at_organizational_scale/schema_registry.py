"""Deterministic in-memory schema registry: SemVer, containment, pinned refs, consumer gate.

The registry stores immutable, content-addressed JSON Schema versions per subject.
A publish is accepted only when the version is valid SemVer 2.0.0, every `$ref` is an exact pin
to an already published version, the declared bump covers the change class, and no registered
consumer pinned to the same major line would be broken.
"""

from __future__ import annotations

import hashlib
import json
import re
from dataclasses import dataclass, field
from enum import StrEnum
from typing import Any, Literal, cast

import jsonschema  # type: ignore[import-untyped]

Schema = dict[str, Any]

# Official regular expression from https://semver.org/spec/v2.0.0.html, applied with
# `fullmatch` and `re.ASCII`: in Python `$` also matches before a trailing newline and `\d`
# matches non-ASCII digits, so a plain `match` would accept "1.0.0\n" and an Arabic-Indic digit.
_SEMVER = re.compile(
    r"^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)"
    r"(?:-((?:0|[1-9]\d*|\d*[a-zA-Z-][0-9a-zA-Z-]*)(?:\.(?:0|[1-9]\d*|\d*[a-zA-Z-][0-9a-zA-Z-]*))*))?"
    r"(?:\+([0-9a-zA-Z-]+(?:\.[0-9a-zA-Z-]+)*))?$",
    re.ASCII,
)
_PIN = re.compile(r"^registry:([A-Za-z0-9._-]+)@(.+)\Z")
_ANNOTATIONS = frozenset({"$schema", "$id", "$comment", "$defs", "title", "description", "default"})
_ALL_TYPES = frozenset({"null", "boolean", "integer", "number", "string", "array", "object"})
_SUPPORTED = _ANNOTATIONS | {
    "type",
    "enum",
    "properties",
    "required",
    "additionalProperties",
    "items",
    "minimum",
    "maximum",
    "minLength",
    "maxLength",
    "anyOf",
    "$ref",
}


class Bump(StrEnum):
    """Smallest SemVer increment that is allowed to ship a change."""

    NONE = "none"
    PATCH = "patch"
    MINOR = "minor"
    MAJOR = "major"


_BUMP_RANK = {Bump.NONE: 0, Bump.PATCH: 1, Bump.MINOR: 2, Bump.MAJOR: 3}


class Mode(StrEnum):
    """Confluent-style compatibility modes, defined by language containment of instances."""

    NONE = "NONE"
    BACKWARD = "BACKWARD"
    FORWARD = "FORWARD"
    FULL = "FULL"
    BACKWARD_TRANSITIVE = "BACKWARD_TRANSITIVE"
    FORWARD_TRANSITIVE = "FORWARD_TRANSITIVE"
    FULL_TRANSITIVE = "FULL_TRANSITIVE"

    @property
    def transitive(self) -> bool:
        return self.value.endswith("_TRANSITIVE")

    @property
    def direction(self) -> Literal["none", "backward", "forward", "full"]:
        name = self.value.removesuffix("_TRANSITIVE")
        return cast('Literal["none", "backward", "forward", "full"]', name.lower())


@dataclass(frozen=True)
class SemVer:
    """A SemVer 2.0.0 version; build metadata is kept but never compared."""

    major: int
    minor: int
    patch: int
    pre: tuple[str, ...] = ()
    build: tuple[str, ...] = ()

    @classmethod
    def parse(cls, text: str) -> SemVer:
        match = _SEMVER.fullmatch(text)
        if match is None:
            raise ValueError(f"not a SemVer 2.0.0 version: {text!r}")
        major, minor, patch, pre, build = match.groups()
        return cls(
            int(major),
            int(minor),
            int(patch),
            tuple(pre.split(".")) if pre else (),
            tuple(build.split(".")) if build else (),
        )

    def key(self) -> tuple[Any, ...]:
        """Precedence key (SemVer 2.0.0 item 11); a pre-release sorts below its normal version."""
        ids = tuple((0, int(i), "") if i.isdigit() else (1, 0, i) for i in self.pre)
        return (self.major, self.minor, self.patch, 0 if self.pre else 1, ids)

    def __lt__(self, other: SemVer) -> bool:
        return self.key() < other.key()

    def __str__(self) -> str:
        core = f"{self.major}.{self.minor}.{self.patch}"
        pre = "-" + ".".join(self.pre) if self.pre else ""
        build = "+" + ".".join(self.build) if self.build else ""
        return core + pre + build

    @property
    def stable(self) -> bool:
        return not self.pre

    def bumped(self, bump: Bump) -> SemVer:
        if bump is Bump.MAJOR:
            return SemVer(self.major + 1, 0, 0)
        if bump is Bump.MINOR:
            return SemVer(self.major, self.minor + 1, 0)
        if bump is Bump.PATCH:
            return SemVer(self.major, self.minor, self.patch + 1)
        return self

    def bump_from(self, older: SemVer) -> Bump:
        """The increment that turns `older` into `self` (the highest changed component)."""
        if self.major != older.major:
            return Bump.MAJOR
        if self.minor != older.minor:
            return Bump.MINOR
        return Bump.PATCH if self.patch != older.patch else Bump.NONE

    def to_pep440(self) -> str:
        """Map to a PEP 440 public version; only alpha, beta, and rc pre-releases translate."""
        base = f"{self.major}.{self.minor}.{self.patch}"
        if not self.pre:
            return base
        tag = {"alpha": "a", "beta": "b", "rc": "rc"}.get(self.pre[0])
        if tag is None or len(self.pre) > 2 or (len(self.pre) == 2 and not self.pre[1].isdigit()):
            raise ValueError(f"no PEP 440 spelling for pre-release {'.'.join(self.pre)!r}")
        return f"{base}{tag}{self.pre[1] if len(self.pre) == 2 else 0}"


class UnsupportedSchema(ValueError):
    """The schema uses a construct this checker cannot decide; callers must fail closed."""


def _types(schema: Schema) -> frozenset[str]:
    if "enum" in schema:
        found = {_json_type(v) for v in schema["enum"]}
    else:
        raw = schema.get("type")
        found = set(_ALL_TYPES) if raw is None else {raw} if isinstance(raw, str) else set(raw)
    return frozenset(found | {"integer"} if "number" in found else found)


def _as_list(node: Any) -> list[Any]:
    return cast("list[Any]", node)


def _json_type(value: Any) -> str:
    if value is None:
        return "null"
    if isinstance(value, bool):
        return "boolean"
    if isinstance(value, int):
        return "integer"
    if isinstance(value, float):
        return "number"
    if isinstance(value, str):
        return "string"
    return "array" if isinstance(value, list) else "object"


def _closed(schema: Schema) -> bool:
    extra = schema.get("additionalProperties", True)
    if not isinstance(extra, bool):
        raise UnsupportedSchema("additionalProperties must be a boolean")
    return not extra


def _escapes(sub: Schema, sup: Schema, path: str, out: list[str]) -> None:
    """Append one reason per way an instance of `sub` can fail `sup` (sound, not complete)."""
    for schema in (sub, sup):
        unknown = set(schema) - _SUPPORTED
        if unknown:
            raise UnsupportedSchema(f"{path or '/'}: unsupported keyword {sorted(unknown)[0]!r}")
        if "$ref" in schema:
            raise UnsupportedSchema(f"{path or '/'}: unresolved $ref")
    if "anyOf" in sub:
        for index, branch in enumerate(sub["anyOf"]):
            _escapes(branch, sup, f"{path}/anyOf/{index}", out)
        return
    if "anyOf" in sup:
        attempts: list[list[str]] = []
        for branch in sup["anyOf"]:
            trial: list[str] = []
            _escapes(sub, branch, path, trial)
            attempts.append(trial)
        if all(attempts):
            out.append(f"{path or '/'}: not contained in any anyOf branch")
        return
    if "enum" in sub:
        validator: Any = jsonschema.Draft202012Validator(sup)
        out.extend(
            f"{path or '/'}: enum value {v!r} is not accepted"
            for v in sub["enum"]
            if not validator.is_valid(v)
        )
    elif "enum" in sup:
        out.append(f"{path or '/'}: enum added")
        return
    elif not _types(sub) <= _types(sup):
        gained = sorted(_types(sub) - _types(sup))
        out.append(f"{path or '/'}: type {gained} is not accepted")
        return
    for key, is_lower in (
        ("minimum", True),
        ("minLength", True),
        ("maximum", False),
        ("maxLength", False),
    ):
        if key not in sup:
            continue
        looser = key not in sub or (sub[key] < sup[key] if is_lower else sub[key] > sup[key])
        if looser:
            out.append(f"{path or '/'}: {key} bound loosened")
    if "object" in _types(sub) and "object" in _types(sup):
        _object_escapes(sub, sup, path, out)
    if "array" in _types(sub) and "array" in _types(sup):
        _escapes(sub.get("items", {}), sup.get("items", {}), f"{path}/items", out)


def _object_escapes(sub: Schema, sup: Schema, path: str, out: list[str]) -> None:
    sub_props: Schema = sub.get("properties", {})
    sup_props: Schema = sup.get("properties", {})
    out.extend(
        f"{path}/{name}: required by the target but not guaranteed"
        for name in sorted(set(sup.get("required", [])) - set(sub.get("required", [])))
    )
    for name, schema in sub_props.items():
        if name in sup_props:
            _escapes(schema, sup_props[name], f"{path}/{name}", out)
        elif _closed(sup):
            out.append(f"{path}/{name}: property is not allowed by the closed target")
    if _closed(sup) and not _closed(sub):
        out.append(f"{path or '/'}: open content model against a closed target")
    if not _closed(sub):
        for name in sorted(set(sup_props) - set(sub_props)):
            _escapes({}, sup_props[name], f"{path}/{name}", out)


def escapes(sub: Schema, sup: Schema) -> list[str]:
    """Reasons `sub` is not provably contained in `sup`; empty means every `sub` instance fits."""
    out: list[str] = []
    _escapes(sub, sup, "", out)
    return out


def compat_reasons(old: Schema, new: Schema, direction: str) -> list[str]:
    """Why `new` violates `direction` against `old` (backward: old data fits new)."""
    reasons: list[str] = []
    if direction in ("backward", "full"):
        reasons += [f"backward: {r}" for r in escapes(old, new)]
    if direction in ("forward", "full"):
        reasons += [f"forward: {r}" for r in escapes(new, old)]
    return reasons


def required_bump(old: Schema, new: Schema, direction: str) -> Bump:
    """Smallest increment for the change under the contract's safe direction."""
    if compat_reasons(old, new, direction):
        return Bump.MAJOR
    if canonical(old) == canonical(new):
        return Bump.NONE
    mutual = not escapes(old, new) and not escapes(new, old)
    return Bump.PATCH if mutual else Bump.MINOR


def canonical(schema: Schema) -> str:
    return json.dumps(schema, sort_keys=True, separators=(",", ":"), ensure_ascii=True)


def digest(schema: Schema) -> str:
    return hashlib.sha256(canonical(schema).encode("ascii")).hexdigest()


class PublishRejected(Exception):
    def __init__(self, reasons: list[str]) -> None:
        super().__init__("; ".join(reasons))
        self.reasons = reasons


@dataclass(frozen=True)
class Entry:
    subject: str
    version: SemVer
    schema: Schema
    refs: tuple[tuple[str, SemVer], ...]

    @property
    def digest(self) -> str:
        return digest(self.schema)


@dataclass(frozen=True)
class Consumer:
    """A registered downstream: `reader` is what it relies on, `writer` is what it sends."""

    name: str
    subject: str
    major: int
    schema: Schema
    role: Literal["reader", "writer"] = "reader"


@dataclass(frozen=True)
class Planned:
    subject: str
    version: SemVer
    schema: Schema
    bump: Bump


@dataclass
class Registry:
    mode: Mode = Mode.FORWARD
    subjects: dict[str, list[Entry]] = field(default_factory=lambda: {})
    consumers: list[Consumer] = field(default_factory=lambda: [])

    def get(self, subject: str, version: SemVer) -> Entry:
        for entry in self.subjects.get(subject, []):
            if entry.version.key() == version.key() and entry.version.build == version.build:
                return entry
        raise PublishRejected([f"dangling $ref: {subject}@{version} is not registered"])

    def latest(self, subject: str) -> Entry | None:
        stable = [e for e in self.subjects.get(subject, []) if e.version.stable]
        return max(stable, key=lambda e: e.version.key(), default=None)

    def _baseline(self, subject: str, version: SemVer) -> Entry | None:
        """Latest stable in the same major line, else the latest stable overall (a new line)."""
        stable = [e for e in self.subjects.get(subject, []) if e.version.stable]
        same = [e for e in stable if e.version.major == version.major]
        return max(same or stable, key=lambda e: e.version.key(), default=None)

    def pins(self, schema: Schema) -> tuple[tuple[str, SemVer], ...]:
        """Every `$ref` must be an exact `registry:<subject>@<version>` pin or a local `#/$defs`."""
        found: list[tuple[str, SemVer]] = []

        def walk(node: Any) -> None:
            if isinstance(node, dict):
                obj = cast("Schema", node)
                ref: Any = obj.get("$ref")
                if isinstance(ref, str) and not ref.startswith("#"):
                    match = _PIN.match(ref)
                    if match is None:
                        raise PublishRejected([f"$ref {ref!r} is not an exact registry pin"])
                    pin = (match.group(1), SemVer.parse(match.group(2)))
                    self.get(*pin)
                    found.append(pin)
                for value in obj.values():
                    walk(value)
            elif isinstance(node, list):
                for value in _as_list(node):
                    walk(value)

        walk(schema)
        return tuple(found)

    def resolve(self, schema: Schema) -> Schema:
        """Inline pinned and local refs so containment sees one self-contained schema."""
        result: Schema = self._inline(schema, schema, ())
        return result

    def _inline(self, node: Any, root: Schema, stack: tuple[str, ...]) -> Any:
        if isinstance(node, list):
            return [self._inline(v, root, stack) for v in _as_list(node)]
        if not isinstance(node, dict):
            return node
        obj = cast("Schema", node)
        ref: Any = obj.get("$ref")
        if not isinstance(ref, str):
            return {k: self._inline(v, root, stack) for k, v in obj.items() if k != "$defs"}
        if ref in stack:
            raise UnsupportedSchema(f"recursive $ref {ref!r}")
        if ref.startswith("#/$defs/"):
            return self._inline(root["$defs"][ref.removeprefix("#/$defs/")], root, (*stack, ref))
        match = _PIN.match(ref)
        if match is None:
            raise UnsupportedSchema(f"unsupported $ref {ref!r}")
        pinned = self.get(match.group(1), SemVer.parse(match.group(2))).schema
        return self._inline(pinned, pinned, (*stack, ref))

    def register_consumer(self, consumer: Consumer) -> None:
        self.consumers.append(consumer)

    def check(self, subject: str, version: SemVer, schema: Schema) -> list[str]:
        """Return every reason this publish must be rejected; an empty list means accept."""
        existing = [e for e in self.subjects.get(subject, []) if e.version.key() == version.key()]
        if existing:
            same = existing[0].digest == digest(schema)
            return [] if same else [f"{subject}@{version} is immutable and its content differs"]
        reasons: list[str] = []
        try:
            self.pins(schema)
            fresh = self.resolve(schema)
        except PublishRejected as err:
            return err.reasons
        except UnsupportedSchema as err:
            return [f"unsupported schema: {err}"]
        if not version.stable:
            return reasons
        latest = self._baseline(subject, version)
        if latest is not None and not latest.version < version:
            reasons.append(f"{version} does not exceed the latest stable {latest.version}")
        direction = self.mode.direction
        if latest is not None and direction != "none":
            try:
                old = self.resolve(latest.schema)
                needed = required_bump(old, fresh, direction)
                have = version.bump_from(latest.version)
                if _BUMP_RANK[have] < _BUMP_RANK[needed]:
                    detail = compat_reasons(old, fresh, direction)[:3]
                    reasons.append(f"change needs a {needed} bump, got {have}: {detail}")
                if have is not Bump.MAJOR and self.mode.transitive:
                    for prior in self.subjects[subject]:
                        if prior.version.stable and prior.version.major == version.major:
                            reasons += [
                                f"vs {prior.version}: {r}"
                                for r in compat_reasons(
                                    self.resolve(prior.schema), fresh, direction
                                )
                            ]
            except UnsupportedSchema as err:
                reasons.append(f"unsupported schema: {err}")
        reasons += self._consumer_reasons(subject, version, fresh)
        return reasons

    def _consumer_reasons(self, subject: str, version: SemVer, fresh: Schema) -> list[str]:
        out: list[str] = []
        for consumer in self.consumers:
            if consumer.subject != subject or consumer.major != version.major:
                continue
            wants = self.resolve(consumer.schema)
            problems = escapes(fresh, wants) if consumer.role == "reader" else escapes(wants, fresh)
            out += [f"breaks consumer {consumer.name}: {p}" for p in problems]
        return out

    def publish(self, subject: str, version: str, schema: Schema) -> Entry:
        """Validate, then store; republishing identical content is an idempotent no-op."""
        parsed = SemVer.parse(version)
        reasons = self.check(subject, parsed, schema)
        if reasons:
            raise PublishRejected(reasons)
        for entry in self.subjects.get(subject, []):
            if entry.version.key() == parsed.key():
                return entry
        entry = Entry(subject, parsed, schema, self.pins(schema))
        self.subjects.setdefault(subject, []).append(entry)
        return entry

    def dependents(self, subject: str, version: SemVer) -> list[Entry]:
        """Transitive reverse pins of `subject@version`, nearest dependents first."""
        found: list[Entry] = []
        frontier = [(subject, version)]
        while frontier:
            name, ver = frontier.pop(0)
            for entries in self.subjects.values():
                for entry in entries:
                    pinned = any(n == name and v.key() == ver.key() for n, v in entry.refs)
                    if pinned and entry not in found:
                        found.append(entry)
                        frontier.append((entry.subject, entry.version))
        return found

    def plan_cascade(self, subject: str, version: SemVer) -> list[Planned]:
        """Re-pin the latest version of every affected subject, dependencies before dependents."""
        before = self.previous(subject, version).version
        affected = {e.subject for e in self.dependents(subject, before)} - {subject}
        plan: list[Planned] = []
        repinned: dict[str, SemVer] = {subject: version}
        scratch = Registry(
            self.mode, {k: list(v) for k, v in self.subjects.items()}, self.consumers
        )
        while affected:
            ready = sorted(
                name
                for name in affected
                if not {n for n, _ in self._latest_entry(name).refs} & (affected - {name})
            )
            if not ready:
                raise UnsupportedSchema("dependency cycle among dependents")
            for name in ready:
                latest = self._latest_entry(name)
                schema = _repin(latest.schema, repinned)
                old, new = scratch.resolve(latest.schema), scratch.resolve(schema)
                needed = required_bump(old, new, self.mode.direction)
                step = needed if needed is not Bump.NONE else Bump.PATCH
                planned = Planned(name, latest.version.bumped(step), schema, needed)
                plan.append(planned)
                repinned[name] = planned.version
                refs = scratch.pins(schema)
                scratch.subjects[name].append(Entry(name, planned.version, schema, refs))
            affected -= set(ready)
        return plan

    def _latest_entry(self, subject: str) -> Entry:
        entry = self.latest(subject)
        if entry is None:
            raise PublishRejected([f"{subject} has no stable version"])
        return entry

    def previous(self, subject: str, version: SemVer) -> Entry:
        older = [e for e in self.subjects[subject] if e.version.stable and e.version < version]
        return max(older, key=lambda e: e.version.key())


def _repin(schema: Schema, pins: dict[str, SemVer]) -> Schema:
    def walk(node: Any) -> Any:
        if isinstance(node, list):
            return [walk(v) for v in _as_list(node)]
        if not isinstance(node, dict):
            return node
        out: Schema = {}
        for key, value in cast("Schema", node).items():
            match = _PIN.match(value) if key == "$ref" and isinstance(value, str) else None
            if match is not None and match.group(1) in pins:
                out[key] = f"registry:{match.group(1)}@{pins[match.group(1)]}"
            else:
                out[key] = walk(value)
        return out

    result: Schema = walk(schema)
    return result


@dataclass(frozen=True)
class Changeset:
    """One monorepo commit: new producer schemas and the consumer schemas updated alongside."""

    producers: dict[str, Schema]
    consumers: dict[str, Schema] = field(default_factory=lambda: {})


def monorepo_gate(registry: Registry, change: Changeset) -> list[str]:
    """Check the post-commit world: every in-repo consumer must accept the new schema HEAD."""
    out: list[str] = []
    for consumer in registry.consumers:
        if consumer.subject not in change.producers:
            continue
        head = registry.resolve(change.producers[consumer.subject])
        wants = registry.resolve(change.consumers.get(consumer.name, consumer.schema))
        problems = escapes(head, wants) if consumer.role == "reader" else escapes(wants, head)
        out += [f"consumer {consumer.name} not updated: {p}" for p in problems]
    return out


@dataclass(frozen=True)
class SdkArtifact:
    """What an SDK publish step uploads: name, PEP 440 version, content digest."""

    name: str
    version: str
    digest: str


def build_sdk(entry: Entry) -> SdkArtifact:
    return SdkArtifact(f"acme-{entry.subject}-sdk", entry.version.to_pep440(), entry.digest)


@dataclass
class PackageIndex:
    """A PyPI-like index: a name and version, once uploaded, is bound to one digest forever."""

    files: dict[tuple[str, str], str] = field(default_factory=lambda: {})

    def upload(self, artifact: SdkArtifact) -> Literal["uploaded", "unchanged"]:
        key = (artifact.name, artifact.version)
        if key not in self.files:
            self.files[key] = artifact.digest
            return "uploaded"
        if self.files[key] != artifact.digest:
            raise PublishRejected([f"{key[0]} {key[1]} already exists with a different digest"])
        return "unchanged"


__all__ = [
    "Bump",
    "Changeset",
    "Consumer",
    "Entry",
    "Mode",
    "PackageIndex",
    "Planned",
    "PublishRejected",
    "Registry",
    "SdkArtifact",
    "SemVer",
    "UnsupportedSchema",
    "build_sdk",
    "canonical",
    "compat_reasons",
    "digest",
    "escapes",
    "monorepo_gate",
    "required_bump",
]
