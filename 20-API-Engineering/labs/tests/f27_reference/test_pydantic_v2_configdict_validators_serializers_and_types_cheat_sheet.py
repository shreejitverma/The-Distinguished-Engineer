"""Unit tests for the Pydantic 2.14.3 / pydantic-core 2.50.4 cheat sheet."""

from __future__ import annotations

from typing import TYPE_CHECKING, Any, cast

import pytest
from pydantic import (
    BaseModel,
    ConfigDict,
    PydanticDeprecatedSince212,
    PydanticUserError,
    ValidationError,
    create_model,
    field_serializer,
    field_validator,
    model_validator,
    validate_call,
)
from pydantic.errors import PydanticSchemaGenerationError

from api_labs.f27_reference import pydantic_v2_cheat_sheet as cs

if TYPE_CHECKING:
    from collections.abc import Callable


@pytest.mark.unit
def test_surface_counts_match_the_pinned_releases() -> None:
    keys = cs.config_keys()
    assert len(keys) == 48
    assert keys == set(cs.config_defaults())
    assert cs.error_code_count() == 49
    catalogue = cs.core_error_catalogue()
    assert len(catalogue) == 112
    assert frozenset(catalogue) == cs.core_error_type_names()
    assert catalogue["missing"] == "Field required"
    assert catalogue["too_short"].startswith("{field_type} should have at least")


@pytest.mark.unit
def test_defaults_that_surprise() -> None:
    defaults = cs.config_defaults()
    assert defaults["extra"] is None  # the model decides; the effective behavior is 'ignore'
    assert defaults["validate_by_alias"] is True
    assert defaults["validate_by_name"] is False
    assert defaults["serialize_by_alias"] is False
    assert defaults["ser_json_inf_nan"] == "null"
    assert defaults["cache_strings"] is True
    assert defaults["protected_namespaces"] == ("model_validate", "model_dump")
    assert defaults["regex_engine"] == "rust-regex"


@pytest.mark.unit
def test_str_options_strip_then_case_then_length() -> None:
    assert cs.StrPipeline(a="  ab ").a == "AB"
    assert cs.attempt(lambda: cs.StrPipeline(a=" a ")) == [("string_too_short", ("a",))]
    assert cs.attempt(lambda: cs.StrPipeline(a="abcde")) == [("string_too_long", ("a",))]


@pytest.mark.unit
def test_extra_modes_and_per_call_override() -> None:
    stored, forbidden = cs.extra_overrides()
    assert stored == {"b": 2}
    assert forbidden == [("extra_forbidden", ("z",))]
    assert cs.Allowing.model_validate({"a": 1, "b": 2}).model_dump() == {"a": 1, "b": 2}


@pytest.mark.unit
def test_frozen_validate_assignment_and_use_enum_values() -> None:
    frozen = cs.Frozen(a=1)
    assert cs.attempt(lambda: setattr(frozen, "a", 2)) == [("frozen_instance", ("a",))]
    assert hash(frozen) == hash(cs.Frozen(a=1))

    checked = cs.Assigning(a=1)
    assert cs.attempt(lambda: setattr(checked, "a", "x")) == [("int_parsing", ("a",))]
    cast("Any", checked).a = "5"
    assert checked.a == 5

    assert cast("object", cs.EnumValues(color=cs.Color.RED).color) == "red"
    assert cast("object", cs.EnumValues.model_validate({"color": "red"}).color) == "red"


@pytest.mark.unit
def test_revalidate_instances_is_read_from_the_inner_model() -> None:
    lazy = cs.Lazy(a=1)
    cast("Any", lazy).a = "bad"
    assert (
        cast("object", cs.LazyOuter(lazy=lazy).lazy.a) == "bad"
    )  # default 'never' trusts the instance

    inner = cs.Inner(a=1)
    cast("Any", inner).a = "bad"
    assert cs.attempt(lambda: cs.Outer(inner=inner)) == [("int_parsing", ("inner", "a"))]


@pytest.mark.unit
def test_strict_rejects_coercion_in_python_and_json_but_a_call_can_relax_it() -> None:
    assert cs.attempt(lambda: cs.Strict.model_validate({"a": "1"})) == [("int_type", ("a",))]
    assert cs.attempt(lambda: cs.Strict.model_validate_json('{"a":"1"}')) == [("int_type", ("a",))]
    assert cs.Strict.model_validate({"a": "1"}, strict=False).a == 1


@pytest.mark.unit
def test_hide_input_and_validation_error_cause() -> None:
    with pytest.raises(ValidationError) as hidden:
        cs.Hidden.model_validate({"a": "secret"})
    assert "secret" not in str(hidden.value)
    assert "input_value" not in str(hidden.value)
    # Only the string form is redacted: the structured forms still carry the raw input.
    assert hidden.value.errors(include_url=False)[0]["input"] == "secret"
    assert "secret" in hidden.value.json()

    with pytest.raises(ValidationError) as caused:
        cs.Caused(a=1)
    cause = caused.value.__cause__
    assert isinstance(cause, ExceptionGroup)
    assert [type(e) for e in cast("ExceptionGroup[Exception]", cause).exceptions] == [ValueError]


@pytest.mark.unit
def test_alias_options_control_validation_dump_and_error_loc() -> None:
    assert cs.Aliased.model_validate({"FOO": 1}).model_dump() == {"FOO": 1}
    assert cs.Aliased(foo=1).foo == 1
    assert cs.attempt(lambda: cs.Aliased.model_validate({"FOO": "x"})) == [
        ("int_parsing", ("foo",))
    ]
    assert cs.attempt(lambda: cs.AliasOnly.model_validate({"foo": 1})) == [("missing", ("FOO",))]
    assert cs.attempt(lambda: cs.NameOnly.model_validate({"FOO": 1})) == [("missing", ("foo",))]
    assert cs.NameOnly(foo=1).foo == 1


@pytest.mark.unit
def test_both_validation_directions_off_is_a_schema_time_error() -> None:
    def define_impossible() -> type[BaseModel]:
        class Impossible(BaseModel):
            model_config = ConfigDict(validate_by_alias=False, validate_by_name=False)
            a: int

        return Impossible

    with pytest.raises(PydanticUserError) as caught:
        define_impossible()

    assert caught.value.code == "validate-by-alias-and-name-false"


@pytest.mark.unit
def test_json_wire_options_round_trip() -> None:
    text, back = cs.wire_json()
    assert text == '{"d":90.0,"b":"aGk=","f":Infinity}'
    assert back.b == b"hi"
    assert back.f == float("inf")
    assert back.d.total_seconds() == 90.0


@pytest.mark.unit
def test_temporal_options_apply_to_datetime_but_val_unit_ignores_timedelta() -> None:
    text, back = cs.temporal_json()
    assert text == '{"dt":1577836800000.0,"td":1000.0}'
    assert back.dt.year == 2020
    assert back.td.total_seconds() == 1000.0  # 1000 is seconds, not milliseconds, for timedelta


@pytest.mark.unit
def test_validate_default_and_attribute_docstrings_and_titles() -> None:
    assert (
        cast("object", cs.DefaultsUnchecked().x) == "not-an-int"
    )  # defaults are trusted by default
    assert cs.attempt(lambda: cs.DefaultsChecked.model_validate({})) == [("int_parsing", ("x",))]
    assert cs.Documented.model_fields["a"].description == "The a field."
    schema = cs.Titled.model_json_schema()
    assert schema["title"] == "Renamed"
    assert schema["properties"]["a"]["title"] == "Field a"


@pytest.mark.unit
def test_url_preserve_empty_path_changes_the_string_form() -> None:
    assert str(cs.UrlDrop.model_validate({"u": "https://example.com"}).u) == "https://example.com/"
    assert str(cs.UrlKeep.model_validate({"u": "https://example.com"}).u) == "https://example.com"


@pytest.mark.unit
def test_polymorphic_serialization_and_duck_typing() -> None:
    assert cs.PlainHolder(x=cs.PlainSub()).model_dump() == {"x": {"a": 1}}
    assert cs.DuckHolder(x=cs.PlainSub()).model_dump() == {"x": {"a": 1, "b": 2}}
    assert cs.PolyHolder(x=cs.PolySub()).model_dump() == {"x": {"a": 1, "b": 2}}
    holder = cs.PlainHolder(x=cs.PlainSub())
    assert holder.model_dump(serialize_as_any=True) == {"x": {"a": 1, "b": 2}}
    assert holder.model_dump(polymorphic_serialization=True) == {"x": {"a": 1, "b": 2}}


@pytest.mark.unit
def test_protected_namespace_arbitrary_types_and_inheritance() -> None:
    def define_clash() -> type[BaseModel]:
        class Clash(BaseModel):
            model_validate_x: int = 0

        return Clash

    with pytest.warns(UserWarning, match="protected namespace 'model_validate'"):
        define_clash()

    class Plain:
        pass

    with pytest.raises(PydanticSchemaGenerationError):
        create_model("Rejects", a=(Plain, ...))

    class Accepts(BaseModel):
        model_config = ConfigDict(arbitrary_types_allowed=True)
        a: Plain

    assert cs.attempt(lambda: Accepts.model_validate({"a": 1})) == [("is_instance_of", ("a",))]

    class Parent(BaseModel):
        model_config = ConfigDict(extra="forbid", str_to_lower=True)

    class Child(Parent):
        model_config = ConfigDict(str_to_lower=False)

    assert Child.model_config == {"extra": "forbid", "str_to_lower": False}


@pytest.mark.unit
def test_removed_v1_config_keys_warn() -> None:
    def define_old() -> type[BaseModel]:
        class Old(BaseModel):
            model_config = cast("ConfigDict", {"orm_mode": True})
            a: int

        return Old

    with pytest.warns(UserWarning, match="'orm_mode' has been renamed to 'from_attributes'"):
        define_old()


@pytest.mark.unit
def test_validator_pipeline_order_is_decorators_outside_annotated() -> None:
    assert cs.validator_order() == [
        "model_wrap_enter",
        "model_before",
        "decorator_before",
        "annotated_before_2",
        "annotated_before_1",
        "annotated_after_1",
        "annotated_after_2",
        "decorator_after",
        "model_after",
        "model_wrap_exit",
    ]


@pytest.mark.unit
def test_plain_replaces_inner_validation_and_wrap_can_recover() -> None:
    model = cs.Modes.model_validate({"plain": "abc", "wrapped": "z"})
    assert cast("object", model.plain) == "abc"  # PlainValidator skipped the int validator entirely
    assert model.wrapped == -1
    assert cs.Modes.model_validate({"plain": 3, "wrapped": "4"}).wrapped == 4


@pytest.mark.unit
def test_failure_signals_become_distinct_error_types() -> None:
    assert cs.attempt(lambda: cs.Failures(a=1, b=1, c=1, d=1)) == [
        ("value_error", ("a",)),
        ("assertion_error", ("b",)),
        ("my_code", ("c",)),
        ("greater_than", ("d",)),
    ]
    with pytest.raises(TypeError, match="not converted"):
        cs.TypeErrorModel(a=1)


@pytest.mark.unit
def test_omit_and_use_default_control_flow() -> None:
    control = cs.Control.model_validate({"omitted": [1, 0, 2], "defaulted": None})
    assert control.omitted == [1, 2]
    assert control.defaulted == 7


@pytest.mark.unit
def test_validation_info_exposes_earlier_fields_and_mode() -> None:
    python_value = cs.Dependent.model_validate({"a": 1, "b": 2}, context={}).b
    assert cast("object", python_value) == (
        2,
        "b",
        {"a": 1},
        "python",
    )
    json_value: object = cs.Dependent.model_validate_json('{"a":1,"b":2}', context={}).b
    assert isinstance(json_value, tuple)
    assert cast("tuple[object, ...]", json_value)[3] == "json"
    assert cs.attempt(lambda: cs.Dependent.model_validate({"a": "x", "b": 2})) == [
        ("int_parsing", ("a",))
    ]


@pytest.mark.unit
def test_decorator_misuse_raises_user_errors_with_codes() -> None:
    raw_field_validator: Any = field_validator  # Exercise calls rejected by its overloads.
    with pytest.raises(PydanticUserError) as no_args:
        raw_field_validator(int)
    assert no_args.value.code == "decorator-missing-arguments"

    with pytest.raises(PydanticUserError) as bad_input:
        raw_field_validator("a", mode="after", json_schema_input_type=int)
    assert bad_input.value.code == "validator-input-type"

    def define_unknown() -> type[BaseModel]:
        class Unknown(BaseModel):
            a: int

            @field_validator("zzz")
            @classmethod
            def check(cls, v: int) -> int:
                return v

        return Unknown

    with pytest.raises(PydanticUserError) as unknown:
        define_unknown()

    assert unknown.value.code == "decorator-missing-field"

    def define_twice() -> type[BaseModel]:
        class Twice(BaseModel):
            a: int

            @field_serializer("a")
            def first(self, v: int) -> int:
                return v

            @field_serializer("a")
            def second(self, v: int) -> int:
                return v

        return Twice

    with pytest.raises(PydanticUserError) as twice:
        define_twice()

    assert twice.value.code == "multiple-field-serializers"


@pytest.mark.unit
def test_after_model_validator_on_a_classmethod_is_deprecated() -> None:
    deprecated_after = cast("Callable[[object], object]", model_validator(mode="after"))

    def define_old() -> type[BaseModel]:
        class Old(BaseModel):
            a: int

            @deprecated_after
            @classmethod
            def check(cls, model: Old) -> Old:
                return model

        return Old

    with pytest.warns(PydanticDeprecatedSince212):
        define_old()


@pytest.mark.unit
def test_serializers_field_model_when_used_and_computed() -> None:
    s = cs.Serialized(a=1, b={3, 1, 2})
    assert s.model_dump() == {"a": 1, "b": [1, 2, 3]}
    assert s.model_dump(mode="json") == {"a": "#1", "b": [1, 2, 3]}
    assert s.model_dump_json() == '{"a":"#1","b":[1,2,3]}'

    wrapped = cs.Wrapped(a=1, b=2)
    assert wrapped.model_dump() == {"a": 1, "b": 2, "mode": "python", "excluded": None}
    assert wrapped.model_dump(mode="json", exclude={"b"}) == {
        "a": 1,
        "mode": "json",
        "excluded": ["b"],
    }

    assert cs.WhenUsed(x=2).model_dump() == {"x": 2, "y": None}
    assert cs.WhenUsed(x=2).model_dump(mode="json") == {"x": 4, "y": None}
    assert cs.WhenUsed(x=2, y=5).model_dump(mode="json") == {"x": 4, "y": "5"}

    assert cs.Computed(a=2).model_dump() == {"a": 2, "double": 4}
    assert cs.Computed.model_json_schema(mode="serialization")["required"] == ["a", "double"]
    assert cs.Computed.model_json_schema(mode="validation")["required"] == ["a"]


@pytest.mark.unit
@pytest.mark.parametrize("case", cs.TYPE_CASES, ids=lambda case: case.label)
def test_each_annotated_type_rejects_its_bad_value_with_the_documented_error(
    case: cs.TypeCase,
) -> None:
    assert cs.type_case_error(case) == case.error_type


@pytest.mark.unit
def test_union_modes_smart_vs_left_to_right() -> None:
    smart_str, ordered, smart_int = cs.union_modes()
    assert smart_str == "1"
    assert ordered == 1
    assert smart_int == 1


@pytest.mark.unit
def test_validate_call_return_validation_and_error_title() -> None:
    @validate_call(validate_return=True)
    def bad_return(x: int) -> int:
        return cast("int", "a")  # Simulate an unchecked return crossing the validation boundary.

    with pytest.raises(ValidationError) as caught:
        bad_return(1)
    assert caught.value.title.endswith("bad_return")
    assert caught.value.errors(include_url=False)[0]["type"] == "int_parsing"


@pytest.mark.unit
def test_error_urls_embed_the_minor_version_and_type() -> None:
    with pytest.raises(ValidationError) as caught:
        cs.Strict.model_validate({"a": "1"})
    assert caught.value.errors()[0].get("url") == "https://errors.pydantic.dev/2.14/v/int_type"
    assert caught.value.error_count() == 1
