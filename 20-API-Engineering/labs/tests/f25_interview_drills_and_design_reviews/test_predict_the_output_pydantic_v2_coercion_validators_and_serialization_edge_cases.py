"""Predict-the-output drills for Pydantic v2 (2.14.3): every table is pinned verbatim."""

from typing import TYPE_CHECKING

import httpx
import pytest
from pydantic import ValidationError

from api_labs.f25_interview_drills_and_design_reviews import pydantic_traps as t

if TYPE_CHECKING:
    from collections.abc import Callable


EXPECTED_01: t.Table = {
    "lax 1": "BoolBox(b=True)",
    "lax 0": "BoolBox(b=False)",
    "lax 1.0": "BoolBox(b=True)",
    "lax 0.5": "ERR b:bool_type",
    "lax 2": "ERR b:bool_parsing",
    "lax 'yes'": "BoolBox(b=True)",
    "lax 'ON'": "BoolBox(b=True)",
    "lax 't'": "BoolBox(b=True)",
    "lax '2'": "ERR b:bool_parsing",
    "lax ' true'": "ERR b:bool_parsing",
    "lax b'y'": "BoolBox(b=True)",
    "strict True": "BoolBox(b=True)",
    "strict 1": "ERR b:bool_type",
    "strict 'true'": "ERR b:bool_type",
    "json lax 1": "BoolBox(b=True)",
    "json strict 1": "ERR b:bool_type",
}


EXPECTED_02: t.Table = {
    "lax 1.0": "IntBox(i=1)",
    "lax 1.5": "ERR i:int_from_float",
    "lax True": "IntBox(i=1)",
    "lax '1.0'": "IntBox(i=1)",
    "lax '1.5'": "ERR i:int_parsing",
    "lax '1_000'": "IntBox(i=1000)",
    "lax ' 12 '": "IntBox(i=12)",
    "lax '1e3'": "ERR i:int_parsing",
    "lax nan": "ERR i:finite_number",
    "lax 1.1805916207174113e+21": "ERR i:int_parsing_size",
    "strict 1.0": "ERR i:int_type",
    "strict '1'": "ERR i:int_type",
    "strict True": "ERR i:int_type",
    "json strict 1.0": "ERR i:int_type",
}


EXPECTED_03: t.Table = {
    "lax b'hi'": "StrBox(s='hi')",
    "lax bytearray(b'hi')": "StrBox(s='hi')",
    "lax 1": "ERR s:string_type",
    "lax 1.5": "ERR s:string_type",
    "lax True": "ERR s:string_type",
    "lax None": "ERR s:string_type",
    "coerce_numbers_to_str 1": "NumberStrBox(s='1')",
    "coerce_numbers_to_str 1.5": "NumberStrBox(s='1.5')",
    "coerce_numbers_to_str True": "ERR s:string_type",
    "strict b'hi'": "ERR s:string_type",
}


EXPECTED_04: t.Table = {
    "config strict, field lax": "StrictConfigModel(a=1, b=2)",
    "config strict, a as str": "ERR a:int_type",
    "call strict=True beats Field(strict=False)": "ERR b:int_type",
    "call strict=False beats ConfigDict(strict=True)": "StrictConfigModel(a=1, b=2)",
}


EXPECTED_05: t.Table = {
    "unchecked default": "UncheckedDefaults(x=-1, y='oops')",
    "unchecked fields_set": "[]",
    "explicit x=-1": "ERR x:value_error",
    "validate_default=True": "ERR x:value_error;y:int_parsing",
}


EXPECTED_06: t.Table = {
    "list literal shared": "False",
    "plain object shared": "True",
    "frozen dataclass shared": "True",
    "eq dataclass shared": "False",
    "default_factory shared": "False",
}


EXPECTED_07: t.Table = {
    "absent key": "FactoryStr(s='generated')",
    "explicit None into str": "ERR s:string_type",
    "explicit None into str | None": "FactoryOptional(s=None)",
    "factory fields_set": "[]",
    "factory reads data": "FactoryFromData(a=3, b=6)",
    "factory after failed field": "ERR a:int_parsing;b:default_factory_not_called",
}


EXPECTED_08: t.Table = {
    "field result": (
        "ValidatorStack(name='x|deco-before-2|deco-before-1|annot-before-2|annot-before-1"
        "|annot-after-1|annot-after-2|deco-after-1|deco-after-2')"
    ),
    "field trace": "deco-before-2 > deco-before-1 > wrap-in > annot-before-2 > annot-before-1 "
    "> annot-after-1 > annot-after-2 > wrap-out > deco-after-1 > deco-after-2",
    "model trace": "model-before > field-after > model-after",
    "model result": "ModelStages(x=1)",
}


EXPECTED_09: t.Table = {
    "after validator input 1": "ERR v:value_error",
    "after validator input 2": "ERR v:assertion_error",
    "after validator input 3": "ERR v:too_noisy",
    "after validator input 4": "RAISED TypeError",
    "after validator input 5": "RAISED KeyError",
    "after validator input 6": "RaiseContract(v=6)",
    "wrap outside after, bad input": "WrapOutsideAfter(v=-1)",
    "wrap outside after, good input": "WrapOutsideAfter(v=10)",
    "wrap inside after, bad input": "WrapInsideAfter(v=-2)",
}


EXPECTED_10: t.Table = {
    "input order c,b,a": "ScopeProbe | b saw [('a', 1)]; c saw [('a', 1), ('b', 2)]; model "
    "saw None",
    "a invalid": "ERR a:int_parsing | b saw []; c saw [('b', 2)]",
    "a missing": "ERR a:missing | b saw []; c saw [('b', 2)]",
}


EXPECTED_11: t.Table = {
    "smart int|str '10'": "SmartIntStr(u='10')",
    "smart int|str 10": "SmartIntStr(u=10)",
    "smart int|str True": "SmartIntStr(u=1)",
    "smart int|str 1.0": "SmartIntStr(u=1)",
    "smart int|str 'abc'": "SmartIntStr(u='abc')",
    "left_to_right int|str '10'": "LeftToRightIntStr(u=10)",
    "left_to_right int|str True": "LeftToRightIntStr(u=1)",
    "left_to_right int|str 1.0": "LeftToRightIntStr(u=1)",
    "smart int|str 1.5 (all fail)": "ERR u.int:int_from_float;u.str:string_type",
}


EXPECTED_12: t.Table = {
    "float|int 1": "FloatInt(u=1)",
    "float|int 1.5": "FloatInt(u=1.5)",
    "float|int '10'": "FloatInt(u=10.0)",
    "float|int True": "FloatInt(u=1.0)",
    "bool|int True": "BoolInt(u=True)",
    "bool|int 1": "BoolInt(u=1)",
    "bool|int '1'": "BoolInt(u=True)",
    "bool|int 1.0": "BoolInt(u=True)",
    "int|bool '1'": "IntBool(u=1)",
    "A|B models, 2 keys": "OneOrTwo(m=TwoFields(x=1, y=2))",
    "A|B models, 1 key": "OneOrTwo(m=OneField(x=1))",
    "B|A models, 1 key": "TwoOrOne(m=TwoFields(x=1, y=0))",
}


EXPECTED_13: t.Table = {
    "discriminator='type' (the alias)": "PydanticUserError discriminator-no-field",
    "tag by alias": "PetOwner(pet=CatChoice(kind='cat', meow='purr'))",
    "tag by name only": "ERR pet.cat.type:missing",
    "tag missing": "ERR pet:union_tag_not_found",
    "tag unknown": "ERR pet:union_tag_invalid",
    "right tag, wrong body": "ERR pet.cat.meow:missing",
    "no discriminator, wrong body": "ERR "
    "pet.CatChoice.meow:missing;pet.DogChoice.type:literal_error",
}


EXPECTED_14: t.Table = {
    "runtime type kept": "ClickEvent",
    "model_dump": "{'event': {'name': 'open'}}",
    "model_dump_json": '{"event":{"name":"open"}}',
    "model_dump(serialize_as_any=True)": "{'event': {'name': 'open', 'element_id': 'btn-7'}}",
    "SerializeAsAny field": "{'event': {'name': 'open', 'element_id': 'btn-7'}}",
    "SerializeAsAny, flag False": "{'event': {'name': 'open', 'element_id': 'btn-7'}}",
    "polymorphic_serialization on the base model": (
        "{'event': {'name': 'open', 'element_id': 'btn-7'}}"
    ),
    "model_dump(polymorphic_serialization=True)": (
        "{'event': {'name': 'open', 'element_id': 'btn-7'}}"
    ),
    "wrong type at dump": "{'x': 'not-an-int'} warnings=1",
}


EXPECTED_15: t.Table = {
    "plain assignment": "UncheckedUser(age='not-an-int')",
    "validate_assignment good": "CheckedUser(age=5)",
    "validate_assignment runs model after-validator": "2",
    "validate_assignment bad": "ERR age:int_parsing",
    "model_construct": "UncheckedUser(age='z')",
    "model_copy(update=)": "UncheckedUser(age='zz')",
    "nested instance kept as is": "True",
    "outer revalidate_instances": "RevalidatingOuter(inner=PlainInner(n='bad'))",
    "inner revalidate_instances": "ERR inner.n:int_parsing",
}


EXPECTED_16: t.Table = {
    "python mode": (
        "{'total': Decimal('1.10'), 'raw': b'hi', 'day': datetime.date(2026, 11, 1), "
        "'by_code': {7: 'x'}, 'ratio': inf}"
    ),
    "mode=json": (
        "{'total': '1.10', 'raw': 'hi', 'day': '2026-11-01', 'by_code': {'7': 'x'}, 'ratio': inf}"
    ),
    "model_dump_json": (
        '{"total":"1.10","raw":"hi","day":"2026-11-01","by_code":{"7":"x"},"ratio":null}'
    ),
    "by_alias default": "{'user_id': 1}",
    "by_alias=True": "{'userId': 1}",
    "serialize_by_alias config": "{'userId': 1}",
    "all fields": "{'note': None, 'limit': 5}",
    "exclude_unset": "{'limit': 5}",
    "exclude_defaults": "{}",
    "exclude_none": "{'limit': 5}",
}


@pytest.mark.unit
def test_trap_01_bool_lax_table() -> None:
    """Lax `bool` accepts a closed set of scalars; strict accepts only `bool`."""
    assert list(t.trap_01_bool_lax_table().items()) == list(EXPECTED_01.items())


@pytest.mark.unit
def test_trap_02_int_lax_table() -> None:
    """Lax `int` accepts integral floats, cleaned strings, and `True`."""
    assert list(t.trap_02_int_lax_table().items()) == list(EXPECTED_02.items())


@pytest.mark.unit
def test_trap_03_str_rejects_numbers() -> None:
    """`str` rejects numbers; `coerce_numbers_to_str` still excludes `bool`."""
    assert list(t.trap_03_str_rejects_numbers().items()) == list(EXPECTED_03.items())


@pytest.mark.unit
def test_trap_04_strict_precedence() -> None:
    """Call-time `strict=` outranks `Field(strict=)`, which outranks `ConfigDict(strict=)`."""
    assert list(t.trap_04_strict_precedence().items()) == list(EXPECTED_04.items())


@pytest.mark.unit
def test_trap_05_defaults_skip_validation() -> None:
    """Defaults skip validators and type checks unless `validate_default` is on."""
    assert list(t.trap_05_defaults_skip_validation().items()) == list(EXPECTED_05.items())


@pytest.mark.unit
def test_trap_06_mutable_default_copy_rule() -> None:
    """Only unhashable defaults are deep-copied; hashable mutable defaults are shared."""
    assert list(t.trap_06_mutable_default_copy_rule().items()) == list(EXPECTED_06.items())


@pytest.mark.unit
def test_trap_07_default_factory_lifecycle() -> None:
    """`default_factory` fires on an absent key and refuses data from failed fields."""
    assert list(t.trap_07_default_factory_lifecycle().items()) == list(EXPECTED_07.items())


@pytest.mark.unit
def test_trap_08_validator_stack_order() -> None:
    """Decorator validators wrap `Annotated` metadata; before and wrap run right to left."""
    assert list(t.trap_08_validator_stack_order().items()) == list(EXPECTED_08.items())


@pytest.mark.unit
def test_trap_09_validator_error_contract() -> None:
    """Only `ValueError`, `AssertionError`, and `PydanticCustomError` become field errors."""
    assert list(t.trap_09_validator_error_contract().items()) == list(EXPECTED_09.items())


@pytest.mark.unit
def test_trap_10_validation_info_scope() -> None:
    """`info.data` holds earlier valid fields in declaration order; `None` in model validators."""
    assert list(t.trap_10_validation_info_scope().items()) == list(EXPECTED_10.items())


@pytest.mark.unit
def test_trap_11_smart_versus_left_to_right() -> None:
    """Smart mode scores exactness; `left_to_right` takes the first success."""
    assert list(t.trap_11_smart_versus_left_to_right().items()) == list(EXPECTED_11.items())


@pytest.mark.unit
def test_trap_12_exactness_ties_and_fields_set() -> None:
    """Exactness ties go to the leftmost member; model members compare valid field counts first."""
    assert list(t.trap_12_exactness_ties_and_fields_set().items()) == list(EXPECTED_12.items())


@pytest.mark.unit
def test_trap_13_discriminator_names_the_field() -> None:
    """A discriminator names the attribute; the tag is read through the alias."""
    assert list(t.trap_13_discriminator_names_the_field().items()) == list(EXPECTED_13.items())


@pytest.mark.unit
def test_trap_14_subclass_slicing_and_serialize_as_any() -> None:
    """Serialization follows the declared type unless `SerializeAsAny` is used."""
    assert list(t.trap_14_subclass_slicing_and_serialize_as_any().items()) == list(
        EXPECTED_14.items()
    )


@pytest.mark.unit
def test_trap_15_mutation_bypasses_validation() -> None:
    """Assignment, `model_construct`, `model_copy`, and nested instances skip validation."""
    assert list(t.trap_15_mutation_bypasses_validation().items()) == list(EXPECTED_15.items())


@pytest.mark.unit
def test_trap_16_dump_modes_and_exclusions() -> None:
    """`mode`, `by_alias`, and the `exclude_*` flags decide what a dump contains."""
    assert list(t.trap_16_dump_modes_and_exclusions().items()) == list(EXPECTED_16.items())


@pytest.mark.unit
def test_registry_holds_sixteen_distinct_traps() -> None:
    assert sorted(t.TRAPS) == list(range(1, 17))
    assert len({fn.__name__ for fn in t.TRAPS.values()}) == 16
    for number, fn in t.TRAPS.items():
        assert fn.__name__.startswith(f"trap_{number:02d}_")


@pytest.mark.unit
def test_verdict_formats_validation_errors_with_dotted_loc_and_type() -> None:
    def boom() -> object:
        return t.CatChoice.model_validate({"type": "cat"})

    assert t.verdict(boom) == "ERR meow:missing"
    assert t.verdict(lambda: 3) == "3"


@pytest.mark.unit
def test_shared_hashable_default_leaks_state_between_instances() -> None:
    """The consequence of trap 6: a shared `Handle` default carries state across requests."""
    first, second = t.DefaultHolder(), t.DefaultHolder()
    first.handle.calls.append("request-1")
    assert second.handle.calls == ["request-1"]
    first.items.append(1)
    first.mutable.retries.append(1)
    assert second.items == []
    assert second.mutable.retries == []
    t.DefaultHolder.model_fields["handle"].default.calls.clear()


@pytest.mark.unit
def test_type_error_in_validator_escapes_as_a_non_validation_error() -> None:
    """The consequence of trap 9: a validator bug is not a 422; it is an unhandled exception."""
    with pytest.raises(TypeError):
        t.RaiseContract.model_validate({"v": 4})
    with pytest.raises(ValidationError):
        t.RaiseContract.model_validate({"v": 1})


@pytest.mark.unit
def test_trace_tables_are_independent_between_calls() -> None:
    """Traces live in the per-call `context`, so repeated calls do not accumulate state."""
    first = t.trap_08_validator_stack_order()
    second = t.trap_08_validator_stack_order()
    assert first == second


@pytest.mark.unit
def test_every_trap_is_deterministic_across_two_runs() -> None:
    runs: list[Callable[[], t.Table]] = list(t.TRAPS.values())
    for fn in runs:
        assert fn() == fn()


@pytest.mark.unit
@pytest.mark.asyncio
async def test_response_model_slices_the_subclass_over_http() -> None:
    """Trap 14 as an API contract: `response_model=BaseEvent` hides subclass-only fields."""
    transport = httpx.ASGITransport(app=t.build_app())
    async with httpx.AsyncClient(transport=transport, base_url="http://test") as client:
        response = await client.get("/event")
    assert response.status_code == 200
    assert response.json() == {"name": "open"}


@pytest.mark.unit
@pytest.mark.asyncio
async def test_value_error_is_a_422_but_type_error_is_a_500() -> None:
    """Trap 9 as an API contract: only validation-class errors reach the client as 422."""
    transport = httpx.ASGITransport(app=t.build_app(), raise_app_exceptions=False)
    async with httpx.AsyncClient(transport=transport, base_url="http://test") as client:
        bad_value = await client.post("/checked", json={"v": 1})
        validator_bug = await client.post("/checked", json={"v": 4})
        fine = await client.post("/checked", json={"v": 6})
    assert bad_value.status_code == 422
    assert bad_value.json()["detail"][0]["type"] == "value_error"
    assert bad_value.json()["detail"][0]["loc"] == ["body", "v"]
    assert validator_bug.status_code == 500
    assert fine.json() == {"v": 6}


@pytest.mark.unit
def test_int_digit_limit_is_4300_for_strings_and_json_numbers() -> None:
    """Measured on pydantic 2.14.3: 4300 digits parse, 4301 are rejected, in both input modes."""
    at_limit, over_limit = "9" * 4300, "9" * 4301
    assert t.verdict(lambda: t.IntBox.model_validate({"i": at_limit})).startswith("IntBox(")
    assert t.verdict(lambda: t.IntBox.model_validate({"i": over_limit})) == "ERR i:int_parsing_size"
    json_ok = '{"i": ' + at_limit + "}"
    json_bad = '{"i": ' + over_limit + "}"
    assert t.verdict(lambda: t.IntBox.model_validate_json(json_ok)).startswith("IntBox(")
    assert t.verdict(lambda: t.IntBox.model_validate_json(json_bad)) == "ERR :json_invalid"
