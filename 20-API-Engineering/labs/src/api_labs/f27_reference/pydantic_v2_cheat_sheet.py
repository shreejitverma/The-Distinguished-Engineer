"""Executable cheat sheet for Pydantic 2.14.3 and pydantic-core 2.50.4.

Every function returns plain observations so a test can assert the documented behavior:
ConfigDict options, the validator and serializer decorator pipeline, the error catalogue,
and the Annotated type family.
"""

from __future__ import annotations

import typing
from dataclasses import dataclass
from datetime import UTC, datetime, timedelta
from decimal import Decimal
from enum import Enum
from typing import Annotated, Any, cast

from pydantic import (
    AfterValidator,
    AnyHttpUrl,
    AwareDatetime,
    BaseModel,
    BeforeValidator,
    ConfigDict,
    Field,
    FiniteFloat,
    HttpUrl,
    IPvAnyAddress,
    Json,
    NaiveDatetime,
    NegativeFloat,
    PastDate,
    PlainSerializer,
    PlainValidator,
    PositiveInt,
    PostgresDsn,
    SerializationInfo,
    SerializeAsAny,
    StrictBool,
    StrictInt,
    StringConstraints,
    TypeAdapter,
    ValidationError,
    ValidationInfo,
    ValidatorFunctionWrapHandler,
    WrapValidator,
    computed_field,
    field_serializer,
    field_validator,
    model_serializer,
    model_validator,
)
from pydantic.config import ConfigDict as ConfigDictType
from pydantic.errors import PydanticErrorCodes
from pydantic.types import UUID4, FilePath, NewPath
from pydantic_core import (
    PydanticCustomError,
    PydanticKnownError,
    PydanticOmit,
    PydanticUseDefault,
    core_schema,
)

ErrorSummary = list[tuple[str, tuple[int | str, ...]]]


def summarize(exc: ValidationError) -> ErrorSummary:
    """Reduce a `ValidationError` to `(type, loc)` pairs, the stable part of its contract."""
    return [(e["type"], e["loc"]) for e in exc.errors(include_url=False)]


def attempt(fn: typing.Callable[[], object]) -> ErrorSummary | None:
    """Run `fn`; return the error summary when it raises `ValidationError`, else `None`."""
    try:
        fn()
    except ValidationError as exc:
        return summarize(exc)
    return None


# --- 1. ConfigDict surface ---------------------------------------------------------------------


def config_keys() -> frozenset[str]:
    """The 48 keys of `ConfigDict` (its `TypedDict` annotations)."""
    return frozenset(ConfigDictType.__annotations__)


def config_defaults() -> dict[str, Any]:
    """Defaults from the private `pydantic._internal._config.config_defaults` (2.14.3)."""
    from pydantic._internal._config import config_defaults as defaults

    return dict(defaults)


def error_code_count() -> int:
    """Number of `PydanticUserError` codes in `pydantic.errors.PydanticErrorCodes`."""
    return len(typing.get_args(PydanticErrorCodes))


# --- 2. ConfigDict behaviors -------------------------------------------------------------------


class StrPipeline(BaseModel):
    """`str_*` options run strip -> case -> length checks, in that order."""

    model_config = ConfigDict(
        str_strip_whitespace=True, str_to_upper=True, str_min_length=2, str_max_length=4
    )
    a: str


class Color(Enum):
    RED = "red"


class EnumValues(BaseModel):
    model_config = ConfigDict(use_enum_values=True)
    color: Color


class Frozen(BaseModel):
    model_config = ConfigDict(frozen=True)
    a: int


class Assigning(BaseModel):
    model_config = ConfigDict(validate_assignment=True)
    a: int


class Allowing(BaseModel):
    model_config = ConfigDict(extra="allow")
    a: int


class Inner(BaseModel):
    model_config = ConfigDict(revalidate_instances="always")
    a: int


class Outer(BaseModel):
    inner: Inner


class Lazy(BaseModel):
    a: int


class LazyOuter(BaseModel):
    lazy: Lazy


class Strict(BaseModel):
    model_config = ConfigDict(strict=True)
    a: int


class Hidden(BaseModel):
    model_config = ConfigDict(hide_input_in_errors=True)
    a: int


class Caused(BaseModel):
    model_config = ConfigDict(validation_error_cause=True)
    a: int

    @field_validator("a")
    @classmethod
    def always_fails(cls, v: int) -> int:
        raise ValueError("boom")


class Aliased(BaseModel):
    model_config = ConfigDict(
        alias_generator=str.upper,
        validate_by_name=True,
        serialize_by_alias=True,
        loc_by_alias=False,
    )
    foo: int


class AliasOnly(BaseModel):
    model_config = ConfigDict(alias_generator=str.upper)
    foo: int


class NameOnly(BaseModel):
    model_config = ConfigDict(alias_generator=str.upper, validate_by_alias=False)
    foo: int


class WireTypes(BaseModel):
    """JSON wire format options: bytes encoding, inf/nan encoding, and timedelta format."""

    model_config = ConfigDict(
        ser_json_timedelta="float",
        ser_json_bytes="base64",
        val_json_bytes="base64",
        ser_json_inf_nan="constants",
    )
    d: timedelta
    b: bytes
    f: float


class Temporal(BaseModel):
    model_config = ConfigDict(ser_json_temporal="milliseconds", val_temporal_unit="milliseconds")
    dt: datetime
    td: timedelta


class DefaultsChecked(BaseModel):
    model_config = ConfigDict(validate_default=True)
    x: int = Field(default="not-an-int")  # type: ignore[assignment]


class DefaultsUnchecked(BaseModel):
    x: int = Field(default="not-an-int")  # type: ignore[assignment]


class Documented(BaseModel):
    model_config = ConfigDict(use_attribute_docstrings=True)
    a: int
    """The a field."""


class Titled(BaseModel):
    model_config = ConfigDict(
        title="Renamed", field_title_generator=lambda name, _info: f"Field {name}"
    )
    a: int


class UrlKeep(BaseModel):
    model_config = ConfigDict(url_preserve_empty_path=True)
    u: AnyHttpUrl


class UrlDrop(BaseModel):
    u: AnyHttpUrl


class PolyBase(BaseModel):
    model_config = ConfigDict(polymorphic_serialization=True)
    a: int = 1


class PolySub(PolyBase):
    b: int = 2


class PolyHolder(BaseModel):
    x: PolyBase


class PlainBase(BaseModel):
    a: int = 1


class PlainSub(PlainBase):
    b: int = 2


class PlainHolder(BaseModel):
    x: PlainBase


class DuckHolder(BaseModel):
    x: SerializeAsAny[PlainBase]


def extra_overrides() -> tuple[dict[str, Any] | None, ErrorSummary | None]:
    """`extra='allow'` stores extras; a per-call `extra='forbid'` overrides the model config."""
    kept = Allowing.model_validate({"a": 1, "b": 2})
    forbidden = attempt(lambda: Allowing.model_validate({"a": 1, "z": 1}, extra="forbid"))
    return kept.__pydantic_extra__, forbidden


def wire_json() -> tuple[str, WireTypes]:
    """Dump to JSON and read it back with matching `ser_json_*` and `val_json_*` options."""
    original = WireTypes(d=timedelta(seconds=90), b=b"hi", f=float("inf"))
    text = original.model_dump_json()
    return text, WireTypes.model_validate_json(text)


def temporal_json() -> tuple[str, Temporal]:
    text = Temporal(dt=datetime(2020, 1, 1, tzinfo=UTC), td=timedelta(seconds=1)).model_dump_json()
    return text, Temporal.model_validate_json('{"dt":1577836800000,"td":1000}')


# --- 3. The validator pipeline -----------------------------------------------------------------


def _step(label: str) -> typing.Callable[[Any, ValidationInfo], Any]:
    def run(value: Any, info: ValidationInfo) -> Any:
        context = cast("dict[str, list[str]]", info.context)
        context["log"].append(label)
        return value

    return run


class Traced(BaseModel):
    """Every validator kind on one field; each appends its label to `context['log']`."""

    x: Annotated[
        int,
        BeforeValidator(_step("annotated_before_1")),
        BeforeValidator(_step("annotated_before_2")),
        AfterValidator(_step("annotated_after_1")),
        AfterValidator(_step("annotated_after_2")),
    ]

    @field_validator("x", mode="before")
    @classmethod
    def decorator_before(cls, v: Any, info: ValidationInfo) -> Any:
        return _step("decorator_before")(v, info)

    @field_validator("x", mode="after")
    @classmethod
    def decorator_after(cls, v: int, info: ValidationInfo) -> int:
        return int(_step("decorator_after")(v, info))

    @model_validator(mode="before")
    @classmethod
    def model_before(cls, data: Any, info: ValidationInfo) -> Any:
        return _step("model_before")(data, info)

    @model_validator(mode="after")
    def model_after(self, info: ValidationInfo) -> Traced:
        _step("model_after")(self, info)
        return self

    @model_validator(mode="wrap")
    @classmethod
    def model_wrap(
        cls, data: Any, handler: ValidatorFunctionWrapHandler, info: ValidationInfo
    ) -> Traced:
        _step("model_wrap_enter")(data, info)
        result: Traced = handler(data)
        _step("model_wrap_exit")(result, info)
        return result


def validator_order() -> list[str]:
    log: list[str] = []
    Traced.model_validate({"x": 1}, context={"log": log})
    return log


def _wrap_to_minus_one(value: Any, handler: ValidatorFunctionWrapHandler) -> int:
    try:
        result: int = handler(value)
    except ValidationError:
        return -1
    return result


class Modes(BaseModel):
    plain: Annotated[int, PlainValidator(lambda v: str(v))]
    wrapped: Annotated[int, WrapValidator(_wrap_to_minus_one)]


class Failures(BaseModel):
    """One field per way a validator can signal failure."""

    a: int = 0
    b: int = 0
    c: int = 0
    d: int = 0

    @field_validator("a")
    @classmethod
    def value_error(cls, v: int) -> int:
        raise ValueError("bad a")

    @field_validator("b")
    @classmethod
    def assertion(cls, v: int) -> int:
        assert v > 5, "b small"  # noqa: S101 - the AssertionError path is the point
        return v

    @field_validator("c")
    @classmethod
    def custom(cls, v: int) -> int:
        raise PydanticCustomError("my_code", "custom {x}", {"x": 7})

    @field_validator("d")
    @classmethod
    def known(cls, v: int) -> int:
        raise PydanticKnownError("greater_than", {"gt": 3})


class TypeErrorModel(BaseModel):
    a: int = 0

    @field_validator("a")
    @classmethod
    def raises_type_error(cls, v: int) -> int:
        raise TypeError("not converted")


def _omit_zero(v: Any) -> Any:
    if v == 0:
        raise PydanticOmit
    return v


def _none_to_default(v: Any) -> Any:
    if v is None:
        raise PydanticUseDefault
    return v


class Control(BaseModel):
    omitted: list[Annotated[int, BeforeValidator(_omit_zero)]] = []
    defaulted: Annotated[int, BeforeValidator(_none_to_default)] = 7


class Dependent(BaseModel):
    a: int
    b: int

    @field_validator("b")
    @classmethod
    def sees_earlier_fields(cls, v: int, info: ValidationInfo) -> Any:
        return (v, info.field_name, dict(info.data), info.mode)


# --- 4. The serializer pipeline ----------------------------------------------------------------


class Serialized(BaseModel):
    a: int
    b: set[int] = Field(default_factory=set[int])

    @field_serializer("b")
    def sorted_list(self, v: set[int]) -> list[int]:
        return sorted(v)

    @field_serializer("a", when_used="json")
    def tagged(self, v: int) -> str:
        return f"#{v}"


class Wrapped(BaseModel):
    a: int
    b: int

    @model_serializer(mode="wrap")
    def with_mode(
        self, handler: core_schema.SerializerFunctionWrapHandler, info: SerializationInfo
    ) -> dict[str, Any]:
        out: dict[str, Any] = handler(self)
        out["mode"] = info.mode
        out["excluded"] = sorted(str(k) for k in info.exclude) if info.exclude else None
        return out


class WhenUsed(BaseModel):
    x: Annotated[int, PlainSerializer(lambda v: v * 2, return_type=int, when_used="json")]
    y: Annotated[int | None, PlainSerializer(lambda v: str(v), when_used="json-unless-none")] = None


class Computed(BaseModel):
    a: int

    @computed_field  # type: ignore[prop-decorator]
    @property
    def double(self) -> int:
        return self.a * 2


# --- 5. Annotated type family ------------------------------------------------------------------


@dataclass(frozen=True)
class TypeCase:
    label: str
    annotation: Any
    good: Any
    bad: Any
    error_type: str


TYPE_CASES: tuple[TypeCase, ...] = (
    TypeCase("PositiveInt", PositiveInt, 1, 0, "greater_than"),
    TypeCase("NegativeFloat", NegativeFloat, -1.0, 0.0, "less_than"),
    TypeCase("StrictInt", StrictInt, 1, "1", "int_type"),
    TypeCase("StrictBool", StrictBool, True, 1, "bool_type"),
    TypeCase("FiniteFloat", FiniteFloat, 1.5, float("inf"), "finite_number"),
    TypeCase("Field(multiple_of)", Annotated[int, Field(multiple_of=3)], 9, 4, "multiple_of"),
    TypeCase(
        "StringConstraints(pattern)",
        Annotated[str, StringConstraints(pattern="^a")],
        "ab",
        "b",
        "string_pattern_mismatch",
    ),
    TypeCase(
        "Decimal max_digits",
        Annotated[Decimal, Field(max_digits=3, decimal_places=1)],
        "1.5",
        "12.34",
        "decimal_max_digits",
    ),
    TypeCase(
        "UUID4",
        UUID4,
        "9f4d2d4e-86a1-4d1f-9a0b-5d3d5f4b7a10",
        "00000000-0000-1000-8000-000000000000",
        "uuid_version",
    ),
    TypeCase("Json[list[int]]", Json[list[int]], "[1, 2]", '[1, "a"]', "int_parsing"),
    TypeCase("PastDate", PastDate, "2000-01-01", "2999-01-01", "date_past"),
    TypeCase(
        "AwareDatetime",
        AwareDatetime,
        "2020-01-01T00:00:00Z",
        "2020-01-01T00:00:00",
        "timezone_aware",
    ),
    TypeCase(
        "NaiveDatetime",
        NaiveDatetime,
        "2020-01-01T00:00:00",
        "2020-01-01T00:00:00Z",
        "timezone_naive",
    ),
    TypeCase("FilePath", FilePath, __file__, "/nonexistent/zzz", "path_not_file"),
    TypeCase("NewPath", NewPath, __file__ + ".absent", __file__, "path_exists"),
    TypeCase("IPvAnyAddress", IPvAnyAddress, "::1", "999.1.1.1", "ip_any_address"),
    TypeCase(
        "list min_length", Annotated[list[int], Field(min_length=2)], [1, 2], [1], "too_short"
    ),
    TypeCase(
        "list max_length", Annotated[list[int], Field(max_length=2)], [1], [1, 2, 3], "too_long"
    ),
    TypeCase("Literal", typing.Literal["a", "b"], "a", "c", "literal_error"),
    TypeCase("HttpUrl scheme", HttpUrl, "https://example.com", "ftp://example.com", "url_scheme"),
    TypeCase(
        "HttpUrl length",
        HttpUrl,
        "https://example.com",
        "http://" + "a" * 2100 + ".com",
        "url_too_long",
    ),
    TypeCase("PostgresDsn scheme", PostgresDsn, "postgresql://u:p@h/db", "mysql://x", "url_scheme"),
)


def type_case_error(case: TypeCase) -> str | None:
    """First error `type` for `case.bad`, or `None` when it validates."""
    adapter: TypeAdapter[Any] = TypeAdapter(case.annotation)
    adapter.validate_python(case.good)
    try:
        adapter.validate_python(case.bad)
    except ValidationError as exc:
        return exc.errors(include_url=False)[0]["type"]
    return None


def union_modes() -> tuple[object, object, object]:
    """Smart mode keeps the exact `str`; `left_to_right` takes the first member that coerces."""
    smart: TypeAdapter[Any] = TypeAdapter(int | str)
    ordered: TypeAdapter[Any] = TypeAdapter(Annotated[int | str, Field(union_mode="left_to_right")])
    return smart.validate_python("1"), ordered.validate_python("1"), smart.validate_python(1)


# --- 6. The error catalogue --------------------------------------------------------------------


def core_error_catalogue() -> dict[str, str]:
    """`type -> message template` for every error type pydantic-core 2.50.4 defines."""
    from pydantic_core._pydantic_core import list_all_errors

    return {e["type"]: e["message_template_python"] for e in list_all_errors()}


def core_error_type_names() -> frozenset[str]:
    """The public `core_schema.ErrorType` literal; it must equal the catalogue's keys."""
    return frozenset(typing.get_args(core_schema.ErrorType))
