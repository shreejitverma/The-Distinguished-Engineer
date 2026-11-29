"""Sixteen predict-the-output Pydantic v2 drills with exact, executable answers.

Each `trap_NN_*` function runs a small snippet against Pydantic 2.14.3 (pydantic-core 2.50.4)
and returns an ordered table of `case label -> verdict`.
A verdict is the `repr` of the result, `ERR <loc>:<type>` for a `ValidationError`,
or `RAISED <ExceptionName>` for an exception that escapes validation.
The tests pin every table, so a library upgrade that changes a rule fails loudly.
"""

import warnings
from collections.abc import Callable
from dataclasses import dataclass, field
from datetime import date
from decimal import Decimal
from typing import Annotated, Any, Final, Literal, cast

from fastapi import FastAPI
from pydantic import (
    AfterValidator,
    BaseModel,
    BeforeValidator,
    ConfigDict,
    Field,
    PrivateAttr,
    PydanticUserError,
    SerializeAsAny,
    ValidationError,
    ValidationInfo,
    ValidatorFunctionWrapHandler,
    WrapValidator,
    field_validator,
    model_validator,
)
from pydantic_core import PydanticCustomError

Table = dict[str, str]

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------


def verdict(call: Callable[[], object]) -> str:
    """Return `repr(result)`, or `ERR loc:type;...` when validation raises."""
    try:
        return repr(call())
    except ValidationError as exc:
        return "ERR " + ";".join(
            ".".join(str(part) for part in err["loc"]) + ":" + err["type"] for err in exc.errors()
        )


def _validate(
    model: type[BaseModel], payload: dict[str, Any], *, strict: bool | None = None
) -> str:
    return verdict(lambda: model.model_validate(payload, strict=strict))


def _escapes(call: Callable[[], object]) -> str:
    """Like `verdict`, but also reports non-validation exceptions that escape the validator."""
    try:
        return verdict(call)
    except Exception as exc:
        return f"RAISED {type(exc).__name__}"


def _bad_kwargs(name: str, value: object) -> dict[str, Any]:
    return {name: value}


def _assign(obj: object, name: str, value: object) -> None:
    setattr(obj, name, value)


def _trace_context() -> dict[str, list[str]]:
    return {"trace": []}


# ---------------------------------------------------------------------------
# Traps 1-4: lax versus strict coercion
# ---------------------------------------------------------------------------


class BoolBox(BaseModel):
    b: bool


class IntBox(BaseModel):
    i: int


class StrBox(BaseModel):
    s: str


class NumberStrBox(BaseModel):
    model_config = ConfigDict(coerce_numbers_to_str=True)
    s: str


class StrictConfigModel(BaseModel):
    model_config = ConfigDict(strict=True)
    a: int
    b: int = Field(strict=False)


def trap_01_bool_lax_table() -> Table:
    """Which scalars become `bool`: the lax table is small, closed, and not Python truthiness."""
    out: Table = {}
    for raw in (1, 0, 1.0, 0.5, 2, "yes", "ON", "t", "2", " true", b"y"):
        out[f"lax {raw!r}"] = _validate(BoolBox, {"b": raw})
    for raw in (True, 1, "true"):
        out[f"strict {raw!r}"] = _validate(BoolBox, {"b": raw}, strict=True)
    out["json lax 1"] = verdict(lambda: BoolBox.model_validate_json('{"b": 1}'))
    out["json strict 1"] = verdict(lambda: BoolBox.model_validate_json('{"b": 1}', strict=True))
    return out


def trap_02_int_lax_table() -> Table:
    """Which scalars become `int`: integral floats and cleaned strings pass, `True` passes too."""
    out: Table = {}
    for raw in (1.0, 1.5, True, "1.0", "1.5", "1_000", " 12 ", "1e3", float("nan"), 2.0**70):
        out[f"lax {raw!r}"] = _validate(IntBox, {"i": raw})
    for raw in (1.0, "1", True):
        out[f"strict {raw!r}"] = _validate(IntBox, {"i": raw}, strict=True)
    out["json strict 1.0"] = verdict(lambda: IntBox.model_validate_json('{"i": 1.0}', strict=True))
    return out


def trap_03_str_rejects_numbers() -> Table:
    """v2 never stringifies numbers or booleans by default; bytes decode; one flag opts in."""
    out: Table = {}
    for raw in (b"hi", bytearray(b"hi"), 1, 1.5, True, None):
        out[f"lax {raw!r}"] = _validate(StrBox, {"s": raw})
    for raw in (1, 1.5, True):
        out[f"coerce_numbers_to_str {raw!r}"] = _validate(NumberStrBox, {"s": raw})
    out["strict b'hi'"] = _validate(StrBox, {"s": b"hi"}, strict=True)
    return out


def trap_04_strict_precedence() -> Table:
    """A call-time `strict=` beats `Field(strict=)`, which beats `ConfigDict(strict=)`."""
    good = {"a": 1, "b": "2"}
    return {
        "config strict, field lax": _validate(StrictConfigModel, good),
        "config strict, a as str": _validate(StrictConfigModel, {"a": "1", "b": 2}),
        "call strict=True beats Field(strict=False)": _validate(
            StrictConfigModel, good, strict=True
        ),
        "call strict=False beats ConfigDict(strict=True)": _validate(
            StrictConfigModel, {"a": "1", "b": "2"}, strict=False
        ),
    }


# ---------------------------------------------------------------------------
# Traps 5-7: defaults and default factories
# ---------------------------------------------------------------------------

_WRONG_TYPE: Any = "oops"


def _positive(value: int) -> int:
    if value <= 0:
        raise ValueError("x must be positive")
    return value


class UncheckedDefaults(BaseModel):
    x: Annotated[int, AfterValidator(_positive)] = -1
    y: int = _WRONG_TYPE


class CheckedDefaults(BaseModel):
    x: Annotated[int, AfterValidator(_positive)] = Field(default=-1, validate_default=True)
    y: int = Field(default=_WRONG_TYPE, validate_default=True)


class Handle:
    """A mutable object with the default identity hash, so Pydantic does not copy it."""

    def __init__(self) -> None:
        self.calls: list[str] = []


@dataclass(frozen=True)
class FrozenSettings:
    retries: int = 3


@dataclass
class MutableSettings:
    retries: list[int] = field(default_factory=list[int])


class DefaultHolder(BaseModel):
    model_config = ConfigDict(arbitrary_types_allowed=True)
    items: list[int] = []
    handle: Handle = Handle()
    frozen: FrozenSettings = FrozenSettings()
    mutable: MutableSettings = MutableSettings()
    fresh: list[int] = Field(default_factory=list[int])


class FactoryStr(BaseModel):
    s: str = Field(default_factory=lambda: "generated")


class FactoryOptional(BaseModel):
    s: str | None = Field(default_factory=lambda: "generated")


class FactoryFromData(BaseModel):
    a: int
    b: int = Field(default_factory=lambda data: data["a"] * 2)


def trap_05_defaults_skip_validation() -> Table:
    """A default is trusted: it skips validators and type checks unless `validate_default`."""
    unchecked = UncheckedDefaults()
    return {
        "unchecked default": repr(unchecked),
        "unchecked fields_set": repr(sorted(unchecked.model_fields_set)),
        "explicit x=-1": _validate(UncheckedDefaults, {"x": -1}),
        "validate_default=True": verdict(CheckedDefaults),
    }


def trap_06_mutable_default_copy_rule() -> Table:
    """Pydantic deep-copies a default only when `hash(default)` fails; hashable ones are shared."""
    a, b = DefaultHolder(), DefaultHolder()
    return {
        "list literal shared": repr(a.items is b.items),
        "plain object shared": repr(a.handle is b.handle),
        "frozen dataclass shared": repr(a.frozen is b.frozen),
        "eq dataclass shared": repr(a.mutable is b.mutable),
        "default_factory shared": repr(a.fresh is b.fresh),
    }


def trap_07_default_factory_lifecycle() -> Table:
    """The factory fires for an absent key only; it can read validated data, but not bad data."""
    return {
        "absent key": _validate(FactoryStr, {}),
        "explicit None into str": _validate(FactoryStr, {"s": None}),
        "explicit None into str | None": _validate(FactoryOptional, {"s": None}),
        "factory fields_set": repr(sorted(FactoryStr().model_fields_set)),
        "factory reads data": _validate(FactoryFromData, {"a": 3}),
        "factory after failed field": _validate(FactoryFromData, {"a": "x"}),
    }


# ---------------------------------------------------------------------------
# Traps 8-10: validator ordering, error contract, and ValidationInfo scope
# ---------------------------------------------------------------------------


def _mark(label: str) -> Callable[[Any, ValidationInfo], Any]:
    def mark(value: Any, info: ValidationInfo) -> Any:
        cast("dict[str, list[str]]", info.context)["trace"].append(label)
        return f"{value}|{label}"

    return mark


def _wrap(value: Any, handler: ValidatorFunctionWrapHandler, info: ValidationInfo) -> Any:
    trace = cast("dict[str, list[str]]", info.context)["trace"]
    trace.append("wrap-in")
    result = handler(value)
    trace.append("wrap-out")
    return result


class ValidatorStack(BaseModel):
    name: Annotated[
        str,
        AfterValidator(_mark("annot-after-1")),
        AfterValidator(_mark("annot-after-2")),
        BeforeValidator(_mark("annot-before-1")),
        BeforeValidator(_mark("annot-before-2")),
        WrapValidator(_wrap),
    ]

    @field_validator("name", mode="before")
    @classmethod
    def deco_before_1(cls, value: Any, info: ValidationInfo) -> Any:
        return _mark("deco-before-1")(value, info)

    @field_validator("name", mode="before")
    @classmethod
    def deco_before_2(cls, value: Any, info: ValidationInfo) -> Any:
        return _mark("deco-before-2")(value, info)

    @field_validator("name", mode="after")
    @classmethod
    def deco_after_1(cls, value: Any, info: ValidationInfo) -> Any:
        return _mark("deco-after-1")(value, info)

    @field_validator("name", mode="after")
    @classmethod
    def deco_after_2(cls, value: Any, info: ValidationInfo) -> Any:
        return _mark("deco-after-2")(value, info)


class ModelStages(BaseModel):
    x: int

    @model_validator(mode="before")
    @classmethod
    def model_before(cls, data: Any, info: ValidationInfo) -> Any:
        cast("dict[str, list[str]]", info.context)["trace"].append("model-before")
        return data

    @field_validator("x")
    @classmethod
    def field_after(cls, value: int, info: ValidationInfo) -> int:
        cast("dict[str, list[str]]", info.context)["trace"].append("field-after")
        return value

    @model_validator(mode="after")
    def model_after(self, info: ValidationInfo) -> "ModelStages":
        cast("dict[str, list[str]]", info.context)["trace"].append("model-after")
        return self


def _raise_by_value(value: int) -> int:
    if value == 1:
        raise ValueError("plain ValueError")
    if value == 2:
        raise AssertionError("plain assert")
    if value == 3:
        raise PydanticCustomError("too_noisy", "{value} is too noisy", {"value": value})
    if value == 4:
        raise TypeError("a bug in the validator")
    if value == 5:
        raise KeyError("a bug in the validator")
    return value


def _double(value: int) -> int:
    return value * 2


def _swallow(value: Any, handler: ValidatorFunctionWrapHandler) -> Any:
    try:
        return handler(value)
    except ValidationError:
        return -1


class RaiseContract(BaseModel):
    v: Annotated[int, AfterValidator(_raise_by_value)]


class WrapOutsideAfter(BaseModel):
    v: Annotated[int, AfterValidator(_double), WrapValidator(_swallow)]


class WrapInsideAfter(BaseModel):
    v: Annotated[int, WrapValidator(_swallow), AfterValidator(_double)]


class ScopeProbe(BaseModel):
    a: int
    b: int
    c: int

    @field_validator("b", "c")
    @classmethod
    def spy(cls, value: int, info: ValidationInfo) -> int:
        cast("dict[str, list[str]]", info.context)["trace"].append(
            f"{info.field_name} saw {sorted(info.data.items())}"
        )
        return value

    @model_validator(mode="after")
    def model_spy(self, info: ValidationInfo) -> "ScopeProbe":
        cast("dict[str, list[str]]", info.context)["trace"].append(f"model saw {info.data}")
        return self


def _run_traced(model: type[BaseModel], payload: dict[str, Any]) -> tuple[str, list[str]]:
    context = _trace_context()
    outcome = verdict(lambda: model.model_validate(payload, context=context))
    return outcome, context["trace"]


def trap_08_validator_stack_order() -> Table:
    """Decorators wrap Annotated metadata; before/wrap run right to left, after left to right."""
    outcome, trace = _run_traced(ValidatorStack, {"name": "x"})
    model_outcome, model_trace = _run_traced(ModelStages, {"x": 1})
    return {
        "field result": outcome,
        "field trace": " > ".join(trace),
        "model trace": " > ".join(model_trace),
        "model result": model_outcome,
    }


def _raise_case(raw: int) -> str:
    return _escapes(lambda: RaiseContract.model_validate({"v": raw}))


def trap_09_validator_error_contract() -> Table:
    """Only `ValueError`, `AssertionError`, and `PydanticCustomError` become field errors."""
    out: Table = {}
    for raw in (1, 2, 3, 4, 5, 6):
        out[f"after validator input {raw}"] = _raise_case(raw)
    out["wrap outside after, bad input"] = _validate(WrapOutsideAfter, {"v": "x"})
    out["wrap outside after, good input"] = _validate(WrapOutsideAfter, {"v": "5"})
    out["wrap inside after, bad input"] = _validate(WrapInsideAfter, {"v": "x"})
    return out


def trap_10_validation_info_scope() -> Table:
    """`info.data` holds fields validated so far, in declaration order, never failed ones."""
    out: Table = {}
    cases: dict[str, dict[str, Any]] = {
        "input order c,b,a": {"c": 3, "b": 2, "a": 1},
        "a invalid": {"a": "x", "b": 2, "c": 3},
        "a missing": {"b": 2, "c": 3},
    }
    for label, payload in cases.items():
        outcome, trace = _run_traced(ScopeProbe, payload)
        out[label] = f"{outcome.split('(')[0]} | " + "; ".join(trace)
    return out


# ---------------------------------------------------------------------------
# Traps 11-13: union dispatch
# ---------------------------------------------------------------------------


class SmartIntStr(BaseModel):
    u: int | str


class LeftToRightIntStr(BaseModel):
    u: int | str = Field(union_mode="left_to_right")


class FloatInt(BaseModel):
    u: float | int


class BoolInt(BaseModel):
    u: bool | int


class IntBool(BaseModel):
    u: int | bool


class OneField(BaseModel):
    x: int


class TwoFields(BaseModel):
    x: int
    y: int = 0


class OneOrTwo(BaseModel):
    m: OneField | TwoFields


class TwoOrOne(BaseModel):
    m: TwoFields | OneField


class CatChoice(BaseModel):
    kind: Literal["cat"] = Field(alias="type")
    meow: str


class DogChoice(BaseModel):
    kind: Literal["dog"] = Field(alias="type")
    bark: str


class PetOwner(BaseModel):
    pet: CatChoice | DogChoice = Field(discriminator="kind")


class UntaggedPetOwner(BaseModel):
    pet: CatChoice | DogChoice


def trap_11_smart_versus_left_to_right() -> Table:
    """Smart mode scores exactness; `left_to_right` returns the first member that succeeds."""
    out: Table = {}
    for raw in ("10", 10, True, 1.0, "abc"):
        out[f"smart int|str {raw!r}"] = _validate(SmartIntStr, {"u": raw})
    for raw in ("10", True, 1.0):
        out[f"left_to_right int|str {raw!r}"] = _validate(LeftToRightIntStr, {"u": raw})
    out["smart int|str 1.5 (all fail)"] = _validate(SmartIntStr, {"u": 1.5})
    return out


def trap_12_exactness_ties_and_fields_set() -> Table:
    """Exact beats strict beats lax; ties go left; models compare valid field counts first."""
    out: Table = {}
    for raw in (1, 1.5, "10", True):
        out[f"float|int {raw!r}"] = _validate(FloatInt, {"u": raw})
    for raw in (True, 1, "1", 1.0):
        out[f"bool|int {raw!r}"] = _validate(BoolInt, {"u": raw})
    out["int|bool '1'"] = _validate(IntBool, {"u": "1"})
    out["A|B models, 2 keys"] = _validate(OneOrTwo, {"m": {"x": 1, "y": 2}})
    out["A|B models, 1 key"] = _validate(OneOrTwo, {"m": {"x": 1}})
    out["B|A models, 1 key"] = _validate(TwoOrOne, {"m": {"x": 1}})
    return out


def _declare_discriminator_by_alias() -> str:
    try:

        class Rejected(BaseModel):
            pet: CatChoice | DogChoice = Field(discriminator="type")

        return repr(Rejected)
    except PydanticUserError as exc:
        return f"PydanticUserError {exc.code}"


def trap_13_discriminator_names_the_field() -> Table:
    """The discriminator is the attribute name; the tag is read through its alias."""
    cat_by_alias = {"pet": {"type": "cat", "meow": "purr"}}
    return {
        "discriminator='type' (the alias)": _declare_discriminator_by_alias(),
        "tag by alias": _validate(PetOwner, cat_by_alias),
        "tag by name only": _validate(PetOwner, {"pet": {"kind": "cat", "meow": "purr"}}),
        "tag missing": _validate(PetOwner, {"pet": {"meow": "purr"}}),
        "tag unknown": _validate(PetOwner, {"pet": {"type": "bird"}}),
        "right tag, wrong body": _validate(PetOwner, {"pet": {"type": "cat", "bark": "woof"}}),
        "no discriminator, wrong body": _validate(
            UntaggedPetOwner, {"pet": {"type": "cat", "bark": "woof"}}
        ),
    }


# ---------------------------------------------------------------------------
# Traps 14-15: serialization and mutation
# ---------------------------------------------------------------------------


class BaseEvent(BaseModel):
    name: str


class ClickEvent(BaseEvent):
    element_id: str


class SlicedContainer(BaseModel):
    event: BaseEvent


class AnyContainer(BaseModel):
    event: SerializeAsAny[BaseEvent]


class PolymorphicBase(BaseModel):
    model_config = ConfigDict(polymorphic_serialization=True)
    name: str


class PolymorphicClick(PolymorphicBase):
    element_id: str


class PolymorphicContainer(BaseModel):
    event: PolymorphicBase


class Receipt(BaseModel):
    total: Decimal
    raw: bytes
    day: date
    by_code: dict[int, str]
    ratio: float


class AliasedUser(BaseModel):
    user_id: int = Field(alias="userId")


class AliasedByDefault(BaseModel):
    model_config = ConfigDict(serialize_by_alias=True)
    user_id: int = Field(alias="userId")


class Prefs(BaseModel):
    note: str | None = None
    limit: int = 5


class LooseInt(BaseModel):
    x: int


class UncheckedUser(BaseModel):
    age: int


class CheckedUser(BaseModel):
    model_config = ConfigDict(validate_assignment=True)
    age: int
    _after_runs: int = PrivateAttr(default=0)

    @model_validator(mode="after")
    def count_runs(self) -> "CheckedUser":
        self._after_runs += 1
        return self

    def after_runs(self) -> int:
        return self._after_runs


class RevalidatingInner(BaseModel):
    model_config = ConfigDict(revalidate_instances="always")
    n: int


class PlainInner(BaseModel):
    n: int


class PlainOuter(BaseModel):
    inner: PlainInner


class OuterOfRevalidating(BaseModel):
    inner: RevalidatingInner


class RevalidatingOuter(BaseModel):
    model_config = ConfigDict(revalidate_instances="always")
    inner: PlainInner


def trap_14_subclass_slicing_and_serialize_as_any() -> Table:
    """Serialization follows the declared type, not the runtime type, unless told otherwise."""
    click = ClickEvent(name="open", element_id="btn-7")
    sliced = SlicedContainer(event=click)
    with warnings.catch_warnings(record=True) as caught:
        warnings.simplefilter("always")
        wrong = LooseInt.model_construct(**_bad_kwargs("x", "not-an-int")).model_dump()
    return {
        "runtime type kept": type(sliced.event).__name__,
        "model_dump": repr(sliced.model_dump()),
        "model_dump_json": sliced.model_dump_json(),
        "model_dump(serialize_as_any=True)": repr(sliced.model_dump(serialize_as_any=True)),
        "SerializeAsAny field": repr(AnyContainer(event=click).model_dump()),
        "SerializeAsAny, flag False": repr(
            AnyContainer(event=click).model_dump(serialize_as_any=False)
        ),
        "polymorphic_serialization on the base model": repr(
            PolymorphicContainer(
                event=PolymorphicClick(name="open", element_id="btn-7")
            ).model_dump()
        ),
        "model_dump(polymorphic_serialization=True)": repr(
            sliced.model_dump(polymorphic_serialization=True)
        ),
        "wrong type at dump": f"{wrong!r} warnings={len(caught)}",
    }


def trap_15_mutation_bypasses_validation() -> Table:
    """Assignment, `model_construct`, `model_copy`, and nested instances skip validation."""
    unchecked = UncheckedUser(age=1)
    _assign(unchecked, "age", "not-an-int")
    checked = CheckedUser(age=1)
    _assign(checked, "age", "5")
    after_runs = checked.after_runs()
    bad_inner = PlainInner(n=1)
    _assign(bad_inner, "n", "bad")
    revalidating = RevalidatingInner(n=1)
    _assign(revalidating, "n", "bad")
    return {
        "plain assignment": repr(unchecked),
        "validate_assignment good": repr(checked),
        "validate_assignment runs model after-validator": repr(after_runs),
        "validate_assignment bad": verdict(lambda: _assign(checked, "age", "x")),
        "model_construct": repr(UncheckedUser.model_construct(**_bad_kwargs("age", "z"))),
        "model_copy(update=)": repr(unchecked.model_copy(update={"age": "zz"})),
        "nested instance kept as is": repr(PlainOuter(inner=bad_inner).inner is bad_inner),
        "outer revalidate_instances": verdict(lambda: RevalidatingOuter(inner=bad_inner)),
        "inner revalidate_instances": verdict(lambda: OuterOfRevalidating(inner=revalidating)),
    }


def trap_16_dump_modes_and_exclusions() -> Table:
    """`mode`, `by_alias`, and the three `exclude_*` flags decide what a dump contains."""
    receipt = Receipt(
        total=Decimal("1.10"),
        raw=b"hi",
        day=date(2026, 11, 1),
        by_code={7: "x"},
        ratio=float("inf"),
    )
    user = AliasedUser(userId=1)
    prefs = Prefs(limit=5)
    return {
        "python mode": repr(receipt.model_dump()),
        "mode=json": repr(receipt.model_dump(mode="json")),
        "model_dump_json": receipt.model_dump_json(),
        "by_alias default": repr(user.model_dump()),
        "by_alias=True": repr(user.model_dump(by_alias=True)),
        "serialize_by_alias config": repr(AliasedByDefault(userId=1).model_dump()),
        "all fields": repr(prefs.model_dump()),
        "exclude_unset": repr(prefs.model_dump(exclude_unset=True)),
        "exclude_defaults": repr(prefs.model_dump(exclude_defaults=True)),
        "exclude_none": repr(prefs.model_dump(exclude_none=True)),
    }


def build_app() -> FastAPI:
    """A two-route app that shows traps 9 and 14 over HTTP (in-process ASGI, no sockets)."""
    app = FastAPI()

    @app.get("/event", response_model=BaseEvent)
    async def event() -> ClickEvent:
        return ClickEvent(name="open", element_id="internal-btn-7")

    @app.post("/checked")
    async def checked(body: RaiseContract) -> dict[str, int]:
        return {"v": body.v}

    return app


TRAPS: Final[dict[int, Callable[[], Table]]] = {
    1: trap_01_bool_lax_table,
    2: trap_02_int_lax_table,
    3: trap_03_str_rejects_numbers,
    4: trap_04_strict_precedence,
    5: trap_05_defaults_skip_validation,
    6: trap_06_mutable_default_copy_rule,
    7: trap_07_default_factory_lifecycle,
    8: trap_08_validator_stack_order,
    9: trap_09_validator_error_contract,
    10: trap_10_validation_info_scope,
    11: trap_11_smart_versus_left_to_right,
    12: trap_12_exactness_ties_and_fields_set,
    13: trap_13_discriminator_names_the_field,
    14: trap_14_subclass_slicing_and_serialize_as_any,
    15: trap_15_mutation_bypasses_validation,
    16: trap_16_dump_modes_and_exclusions,
}
