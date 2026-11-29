"""Lab: schema registry gate, SemVer bump rule, pinned refs, consumer blocking, monorepo gate."""

from __future__ import annotations

import copy
from typing import TYPE_CHECKING, Any

import jsonschema  # type: ignore[import-untyped]
import pytest
from packaging.version import Version
from pydantic import BaseModel

from api_labs.f22_api_governance_at_organizational_scale.schema_registry import (
    Bump,
    Changeset,
    Consumer,
    Mode,
    PackageIndex,
    PublishRejected,
    Registry,
    SemVer,
    UnsupportedSchema,
    build_sdk,
    compat_reasons,
    escapes,
    monorepo_gate,
    required_bump,
)

if TYPE_CHECKING:
    from collections.abc import Callable

Schema = dict[str, Any]


def user_schema(*, closed: bool = False, email: bool = True, nick: bool = False) -> Schema:
    props: Schema = {"id": {"type": "integer"}, "name": {"type": "string"}}
    required = ["id"]
    if email:
        props["email"] = {"type": "string"}
        required.append("email")
    if nick:
        props["nick"] = {"type": "string"}
    schema: Schema = {"type": "object", "properties": props, "required": required}
    if closed:
        schema["additionalProperties"] = False
    return schema


def pin(subject: str, version: str) -> Schema:
    return {"$ref": f"registry:{subject}@{version}"}


@pytest.mark.unit
def test_semver_precedence_follows_the_spec_chain_and_ignores_build_metadata() -> None:
    chain = [
        "1.0.0-alpha",
        "1.0.0-alpha.1",
        "1.0.0-alpha.beta",
        "1.0.0-beta",
        "1.0.0-beta.2",
        "1.0.0-beta.11",
        "1.0.0-rc.1",
        "1.0.0",
        "2.0.0",
        "2.1.0",
        "2.1.1",
        "2.1.10",
    ]
    parsed = [SemVer.parse(v) for v in chain]
    assert sorted(reversed(parsed), key=SemVer.key) == parsed
    assert SemVer.parse("1.0.0+a").key() == SemVer.parse("1.0.0+b").key()
    # The last two fail only because the regex is applied with fullmatch and re.ASCII.
    bad_versions = ("01.0.0", "1.0", "1.0.0-", "1.0.0-01", "1.0.0+", "v1.0.0", "1.0.0-a..b")
    for bad in (*bad_versions, "1.0.0\n", "1.1\u0661.0"):
        with pytest.raises(ValueError, match="SemVer"):
            SemVer.parse(bad)


@pytest.mark.unit
def test_pep440_mapping_preserves_order_and_rejects_unmappable_pre_releases() -> None:
    mapped = {
        "1.0.0-alpha.1": "1.0.0a1",
        "1.0.0-beta.2": "1.0.0b2",
        "1.0.0-rc.1": "1.0.0rc1",
        "1.0.0-rc": "1.0.0rc0",
        "1.0.0": "1.0.0",
    }
    for semver, pep440 in mapped.items():
        assert SemVer.parse(semver).to_pep440() == pep440
    ordered = ["1.0.0-alpha.1", "1.0.0-beta.2", "1.0.0-rc.1", "1.0.0"]
    versions = [Version(SemVer.parse(v).to_pep440()) for v in ordered]
    assert versions == sorted(versions)
    with pytest.raises(ValueError, match="PEP 440"):
        SemVer.parse("1.0.0-x.7.z.92").to_pep440()
    with pytest.raises(ValueError, match="PEP 440"):
        SemVer.parse("1.0.0-rc.1.2").to_pep440()


def _add_property(schema: Schema, *, required: bool) -> Schema:
    out = copy.deepcopy(schema)
    out["properties"]["nick"] = {"type": "string"}
    if required:
        out["required"].append("nick")
    return out


def _drop(schema: Schema, name: str) -> Schema:
    out = copy.deepcopy(schema)
    del out["properties"][name]
    if name in out["required"]:
        out["required"].remove(name)
    return out


def _retype(schema: Schema, name: str, new: Schema) -> Schema:
    out = copy.deepcopy(schema)
    out["properties"][name] = new
    return out


# (label, build(old) -> new, open BW, open FW, closed BW, closed FW), per the Confluent
# strict-policy tables "Open content model" and "Closed content model" (as of 2026-11).
# "retype scalar" (integer -> string shares no values) is not a Confluent row.
CHANGES: list[tuple[str, Callable[[Schema], Schema], bool, bool, bool, bool]] = [
    ("add optional", lambda s: _add_property(s, required=False), False, True, True, False),
    ("remove optional", lambda s: _drop(s, "name"), True, False, False, True),
    ("add required", lambda s: _add_property(s, required=True), False, True, False, False),
    ("remove required", lambda s: _drop(s, "id"), True, False, False, False),
    ("widen scalar", lambda s: _retype(s, "id", {"type": "number"}), True, False, True, False),
    ("retype scalar", lambda s: _retype(s, "id", {"type": "string"}), False, False, False, False),
    (
        "add union variant",
        lambda s: _retype(s, "name", {"anyOf": [{"type": "string"}, {"type": "null"}]}),
        True,
        False,
        True,
        False,
    ),
]


REVERSED = frozenset({"widen scalar", "add union variant"})


@pytest.mark.unit
@pytest.mark.parametrize("closed", [False, True], ids=["open", "closed"])
def test_containment_reproduces_the_confluent_strict_json_schema_tables(closed: bool) -> None:
    old = user_schema(closed=closed, email=False)
    for label, build, o_bw, o_fw, c_bw, c_fw in CHANGES:
        new = build(old)
        want_bw, want_fw = (c_bw, c_fw) if closed else (o_bw, o_fw)
        got_bw = not compat_reasons(old, new, "backward")
        got_fw = not compat_reasons(old, new, "forward")
        assert (got_bw, got_fw) == (want_bw, want_fw), (label, closed)
        if label in REVERSED:
            # "Narrow a scalar type" and "Remove union/oneof variant" are the reverse changes:
            # FW only in both tables, which is the widen and add rows with directions swapped.
            back_bw = not compat_reasons(new, old, "backward")
            back_fw = not compat_reasons(new, old, "forward")
            assert (back_bw, back_fw) == (want_fw, want_bw), (label, "reversed", closed)


@pytest.mark.unit
def test_narrowing_integer_to_a_subset_is_forward_only() -> None:
    old = {"type": "object", "properties": {"n": {"type": "number"}}}
    new = {"type": "object", "properties": {"n": {"type": "integer"}}}
    assert not compat_reasons(old, new, "forward")
    assert compat_reasons(old, new, "backward")
    assert compat_reasons(old, new, "full")


@pytest.mark.unit
@pytest.mark.parametrize(
    ("old", "new", "witness"),
    [
        (
            user_schema(email=False),
            _add_property(user_schema(email=False), required=False),
            {"id": 1, "nick": 5},
        ),
        (
            user_schema(closed=True),
            _drop(user_schema(closed=True), "name"),
            {"id": 1, "email": "e", "name": "n"},
        ),
        (user_schema(), _retype(user_schema(), "id", {"type": "string"}), {"id": 1, "email": "e"}),
    ],
    ids=["open-add-optional", "closed-remove-optional", "retype"],
)
def test_every_backward_verdict_has_a_witness_the_real_validator_confirms(
    old: Schema, new: Schema, witness: Schema
) -> None:
    assert compat_reasons(old, new, "backward")
    old_validator: Any = jsonschema.Draft202012Validator(old)
    new_validator: Any = jsonschema.Draft202012Validator(new)
    assert old_validator.is_valid(witness)
    assert not new_validator.is_valid(witness)


@pytest.mark.unit
def test_unsupported_keywords_and_recursive_refs_fail_closed() -> None:
    patterned: Schema = {
        "type": "object",
        "properties": {"id": {"type": "string", "pattern": "^a"}},
    }
    with pytest.raises(UnsupportedSchema, match="pattern"):
        escapes(patterned, patterned)
    registry = Registry(mode=Mode.FORWARD)
    registry.publish("p", "1.0.0", {"type": "string"})
    rejected = registry.check("p", SemVer.parse("1.1.0"), {"type": "string", "pattern": "^a"})
    assert rejected
    assert "unsupported schema" in rejected[0]
    node: Schema = {
        "$defs": {"node": {"type": "object", "properties": {"next": {"$ref": "#/$defs/node"}}}},
        "$ref": "#/$defs/node",
    }
    assert "recursive" in registry.check("tree", SemVer.parse("1.0.0"), node)[0]


@pytest.mark.unit
def test_refs_must_be_exact_pins_to_published_versions() -> None:
    registry = Registry()
    registry.publish(
        "address", "1.0.0", {"type": "object", "properties": {"zip": {"type": "string"}}}
    )
    holder: Schema = {"type": "object", "properties": {"home": pin("address", "1.0.0")}}
    entry = registry.publish("user", "1.0.0", holder)
    assert [(n, str(v)) for n, v in entry.refs] == [("address", "1.0.0")]
    for bad in (
        pin("address", "9.9.9"),
        pin("ghost", "1.0.0"),
        {"$ref": "https://example.test/a.json"},
    ):
        with pytest.raises(PublishRejected):
            registry.publish("user", "1.0.1", {"type": "object", "properties": {"home": bad}})
    assert (
        "dangling"
        in registry.check("u2", SemVer.parse("1.0.0"), {"$ref": "registry:address@7.0.0"})[0]
    )
    assert [str(e.version) for e in registry.subjects["user"]] == ["1.0.0"]


@pytest.mark.unit
def test_versions_are_immutable_and_identical_republish_is_a_noop() -> None:
    registry = Registry()
    first = registry.publish("user", "1.0.0", user_schema())
    again = registry.publish("user", "1.0.0", user_schema())
    assert again is first
    assert len(registry.subjects["user"]) == 1
    with pytest.raises(PublishRejected, match="immutable"):
        registry.publish("user", "1.0.0", user_schema(nick=True))
    assert registry.subjects["user"][0].schema == user_schema()


@pytest.mark.unit
def test_bump_class_follows_the_change_for_a_response_contract() -> None:
    old = user_schema(email=False)
    assert required_bump(old, _add_property(old, required=False), "forward") is Bump.MINOR
    assert required_bump(old, _add_property(old, required=True), "forward") is Bump.MINOR
    assert required_bump(old, _drop(old, "id"), "forward") is Bump.MAJOR
    assert required_bump(old, {**old, "description": "docs only"}, "forward") is Bump.PATCH
    assert required_bump(old, copy.deepcopy(old), "forward") is Bump.NONE
    # The same additive change is breaking when the schema is a request (backward direction).
    assert required_bump(old, _add_property(old, required=True), "backward") is Bump.MAJOR


@pytest.mark.unit
def test_registry_rejects_an_under_declared_bump_and_accepts_the_right_one() -> None:
    registry = Registry(mode=Mode.FORWARD)
    registry.publish("user", "1.0.0", user_schema())
    breaking = _drop(user_schema(), "email")
    with pytest.raises(PublishRejected, match="needs a major bump, got minor"):
        registry.publish("user", "1.1.0", breaking)
    with pytest.raises(PublishRejected, match="needs a major bump, got patch"):
        registry.publish("user", "1.0.1", breaking)
    assert str(registry.publish("user", "2.0.0", breaking).version) == "2.0.0"
    # A backport to the 1.x line is judged against 1.0.0, not against 2.0.0.
    registry.publish("user", "1.1.0", user_schema(nick=True))
    with pytest.raises(PublishRejected, match=r"does not exceed the latest stable 1\.1\.0"):
        registry.publish("user", "1.0.9", user_schema(nick=True))


@pytest.mark.unit
def test_additive_change_needs_minor_and_documentation_change_needs_patch() -> None:
    registry = Registry(mode=Mode.FORWARD)
    registry.publish("user", "1.0.0", user_schema())
    additive = user_schema(nick=True)
    with pytest.raises(PublishRejected, match="needs a minor bump, got patch"):
        registry.publish("user", "1.0.1", additive)
    registry.publish("user", "1.1.0", additive)
    documented = {**additive, "description": "A user."}
    registry.publish("user", "1.1.1", documented)
    registry.publish("user", "1.2.0", documented)  # over-bumping is safe, just noisy


@pytest.mark.unit
def test_consumer_pinned_to_a_major_blocks_a_breaking_publish_in_that_major_only() -> None:
    registry = Registry(mode=Mode.NONE)
    registry.publish("user", "1.0.0", user_schema())
    reader: Schema = {
        "type": "object",
        "required": ["id", "email"],
        "properties": {"id": {"type": "integer"}, "email": {"type": "string"}},
    }
    registry.register_consumer(Consumer("billing", "user", 1, reader))
    breaking = _drop(user_schema(), "email")
    with pytest.raises(PublishRejected, match="breaks consumer billing") as err:
        registry.publish("user", "1.1.0", breaking)
    assert any("email" in reason for reason in err.value.reasons)
    registry.publish("user", "2.0.0", breaking)
    assert registry.latest("user") is not None
    assert str(registry.subjects["user"][-1].version) == "2.0.0"
    registry.publish("user", "1.2.0", user_schema(nick=True))


@pytest.mark.unit
def test_writer_consumer_blocks_a_publish_that_stops_accepting_what_it_sends() -> None:
    registry = Registry(mode=Mode.NONE)
    registry.publish(
        "order", "1.0.0", {"type": "object", "properties": {"qty": {"type": "number"}}}
    )
    sender: Schema = {"type": "object", "properties": {"qty": {"type": "number"}}}
    registry.register_consumer(Consumer("mobile", "order", 1, sender, role="writer"))
    narrowed: Schema = {"type": "object", "properties": {"qty": {"type": "integer"}}}
    with pytest.raises(PublishRejected, match="breaks consumer mobile"):
        registry.publish("order", "1.1.0", narrowed)


@pytest.mark.unit
def test_containment_is_transitive_so_transitive_modes_decide_the_same_way() -> None:
    chain = [user_schema(), user_schema(nick=True), {**user_schema(nick=True), "description": "d"}]
    for plain, transitive in (
        (Mode.FORWARD, Mode.FORWARD_TRANSITIVE),
        (Mode.FULL, Mode.FULL_TRANSITIVE),
    ):
        outcomes: list[list[tuple[str, bool]]] = []
        for mode in (plain, transitive):
            registry = Registry(mode=mode)
            registry.publish("user", "1.0.0", chain[0])
            seen: list[tuple[str, bool]] = []
            for version, schema in (("1.1.0", chain[1]), ("1.1.1", chain[2])):
                try:
                    registry.publish(version=version, subject="user", schema=schema)
                    seen.append((version, True))
                except PublishRejected:
                    seen.append((version, False))
            outcomes.append(seen)
        assert outcomes[0] == outcomes[1]
    assert not escapes(chain[2], chain[0])
    assert not escapes(chain[1], chain[0])
    assert Mode.FULL_TRANSITIVE.transitive
    assert Mode.FULL_TRANSITIVE.direction == "full"
    assert not Mode.BACKWARD.transitive
    assert Mode.NONE.direction == "none"


@pytest.mark.unit
def test_cascade_repins_dependents_in_dependency_order_and_propagates_majors() -> None:
    registry = Registry(mode=Mode.FORWARD)
    registry.publish(
        "address",
        "1.0.0",
        {"type": "object", "properties": {"zip": {"type": "string"}}, "required": ["zip"]},
    )
    registry.publish(
        "user", "1.0.0", {"type": "object", "properties": {"home": pin("address", "1.0.0")}}
    )
    registry.publish(
        "order",
        "1.0.0",
        {
            "type": "object",
            "properties": {"buyer": pin("user", "1.0.0"), "ship_to": pin("address", "1.0.0")},
        },
    )
    assert [e.subject for e in registry.dependents("address", SemVer.parse("1.0.0"))] == [
        "user",
        "order",
    ]
    additive: Schema = {
        "type": "object",
        "properties": {"zip": {"type": "string"}, "city": {"type": "string"}},
        "required": ["zip"],
    }
    registry.publish("address", "1.1.0", additive)
    plan = registry.plan_cascade("address", SemVer.parse("1.1.0"))
    assert [(p.subject, str(p.version), p.bump) for p in plan] == [
        ("user", "1.1.0", Bump.MINOR),
        ("order", "1.1.0", Bump.MINOR),
    ]
    assert plan[1].schema["properties"]["buyer"] == pin("user", "1.1.0")
    assert plan[1].schema["properties"]["ship_to"] == pin("address", "1.1.0")
    for step in plan:
        registry.publish(step.subject, str(step.version), step.schema)
    breaking: Schema = {"type": "object", "properties": {"zip": {"type": "string"}}}
    registry.publish("address", "2.0.0", breaking)
    major = registry.plan_cascade("address", SemVer.parse("2.0.0"))
    assert [(p.subject, str(p.version), p.bump) for p in major] == [
        ("user", "2.0.0", Bump.MAJOR),
        ("order", "2.0.0", Bump.MAJOR),
    ]


@pytest.mark.unit
def test_prerelease_skips_the_compat_gate_but_not_ref_integrity() -> None:
    registry = Registry(mode=Mode.FORWARD)
    registry.publish("user", "1.0.0", user_schema())
    breaking = _drop(user_schema(), "email")
    registry.publish("user", "2.0.0-rc.1", breaking)
    latest = registry.latest("user")
    assert latest is not None
    assert str(latest.version) == "1.0.0"
    with pytest.raises(PublishRejected, match="dangling"):
        registry.publish("user", "2.0.0-rc.2", {"$ref": "registry:ghost@1.0.0"})
    with pytest.raises(PublishRejected, match="needs a major bump"):
        registry.publish("user", "1.1.0", breaking)


@pytest.mark.unit
def test_monorepo_gate_checks_the_post_commit_world_and_needs_no_versions() -> None:
    registry = Registry(mode=Mode.NONE)
    registry.publish("user", "1.0.0", user_schema())
    reader: Schema = {
        "type": "object",
        "required": ["id", "email"],
        "properties": {"email": {"type": "string"}},
    }
    registry.register_consumer(Consumer("billing", "user", 1, reader))
    producer = {"user": _drop(user_schema(), "email")}
    stale = monorepo_gate(registry, Changeset(producer))
    assert stale
    assert all("billing" in line for line in stale)
    fixed_reader: Schema = {
        "type": "object",
        "required": ["id"],
        "properties": {"id": {"type": "integer"}},
    }
    assert monorepo_gate(registry, Changeset(producer, {"billing": fixed_reader})) == []
    still_wrong = {"billing": {**fixed_reader, "required": ["id", "name"]}}
    assert monorepo_gate(registry, Changeset(producer, still_wrong))


@pytest.mark.unit
def test_sdk_publish_is_idempotent_and_a_version_never_changes_its_digest() -> None:
    registry = Registry(mode=Mode.FORWARD)
    entry = registry.publish("user", "1.0.0-rc.1", user_schema())
    artifact = build_sdk(entry)
    assert (artifact.name, artifact.version) == ("acme-user-sdk", "1.0.0rc1")
    index = PackageIndex()
    assert index.upload(artifact) == "uploaded"
    assert index.upload(artifact) == "unchanged"
    other = build_sdk(registry.publish("user", "1.0.0-rc.2", user_schema(nick=True)))
    assert index.upload(other) == "uploaded"
    tampered = type(artifact)(artifact.name, artifact.version, other.digest)
    with pytest.raises(PublishRejected, match="already exists with a different digest"):
        index.upload(tampered)


class UserV1(BaseModel):
    id: int
    email: str


class UserV2Additive(BaseModel):
    id: int
    email: str
    nick: str | None = None


class UserV2Breaking(BaseModel):
    id: int


@pytest.mark.unit
def test_pydantic_generated_schemas_flow_through_the_gate() -> None:
    registry = Registry(mode=Mode.FORWARD)
    registry.publish("user", "1.0.0", UserV1.model_json_schema())
    with pytest.raises(PublishRejected, match="needs a minor bump, got patch"):
        registry.publish("user", "1.0.1", UserV2Additive.model_json_schema())
    registry.publish("user", "1.1.0", UserV2Additive.model_json_schema())
    with pytest.raises(PublishRejected, match="needs a major bump"):
        registry.publish("user", "1.2.0", UserV2Breaking.model_json_schema())
    registry.publish("user", "2.0.0", UserV2Breaking.model_json_schema())
