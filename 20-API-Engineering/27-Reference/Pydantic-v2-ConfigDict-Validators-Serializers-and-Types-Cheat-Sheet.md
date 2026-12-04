---
type: concept
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://raw.githubusercontent.com/pydantic/pydantic/v2.14.3/pydantic/config.py"
  - "https://raw.githubusercontent.com/pydantic/pydantic/v2.14.3/pydantic/functional_validators.py"
  - "https://raw.githubusercontent.com/pydantic/pydantic/v2.14.3/pydantic/_internal/_decorators.py"
  - "https://raw.githubusercontent.com/pydantic/pydantic/v2.14.3/pydantic-core/Cargo.toml"
  - "https://raw.githubusercontent.com/pydantic/pydantic/v2.14.3/pydantic-core/src/errors/types.rs"
  - "https://raw.githubusercontent.com/pydantic/pydantic/v2.14.3/pydantic-core/src/errors/validation_exception.rs"
  - "https://raw.githubusercontent.com/pydantic/pydantic/v2.14.3/pydantic-core/src/validators/function.rs"
  - "https://raw.githubusercontent.com/pydantic/pydantic/v2.14.3/pydantic-core/src/validators/model.rs"
  - "https://docs.pydantic.dev/2.14/concepts/validators/"
  - "https://docs.pydantic.dev/2.14/errors/validation_errors/"
  - "https://raw.githubusercontent.com/pydantic/pydantic/v2.14.3/pydantic/_internal/_config.py"
  - "https://raw.githubusercontent.com/pydantic/pydantic/v2.14.3/pydantic/_internal/_generate_schema.py"
  - "https://raw.githubusercontent.com/pydantic/pydantic/v2.14.3/pydantic/functional_serializers.py"
  - "https://raw.githubusercontent.com/pydantic/pydantic/v2.14.3/pydantic/types.py"
  - "https://raw.githubusercontent.com/pydantic/pydantic/v2.14.3/pydantic/networks.py"
  - "https://raw.githubusercontent.com/pydantic/pydantic/v2.14.3/pydantic/errors.py"
  - "https://raw.githubusercontent.com/pydantic/pydantic/v2.14.3/pydantic-core/Cargo.lock"
  - "https://raw.githubusercontent.com/rust-lang/regex/1.13.1/src/lib.rs"
  - "https://pydantic.dev/docs/validation/latest/concepts/validators/"
---

# Pydantic v2 (2.14.3) and pydantic-core (2.50.4) Complete Reference: ConfigDict Options, Validator/Serializer Decorators, Annotated Types, and Error Codes

> [!summary] Claim
> Pydantic's behavior is a four-layer contract: `ConfigDict` (48 keys) sets defaults, `Annotated` metadata and decorators compose a validator pipeline whose order is fixed and testable, pydantic-core turns exactly `ValueError`, `AssertionError`, and its own signal exceptions into one of 112 error types, and everything the Rust engine does not do (`TypeError`, `assert` under `-O`, `hide_input_in_errors` on `.errors()`) is where production incidents live.

Part of [Reference](README.md) in [API Engineering](../README.md).

All behavior below is for `pydantic==2.14.3` and `pydantic-core==2.50.4` on CPython 3.14.6 (as of 2026-11).
Where a result came from the lab it is marked "lab"; where it came from a throwaway probe run against the same installed packages it is marked "probe"; where it comes from reading source it cites the file and symbol.

## TL;DR

- Mechanism: class creation merges `ConfigDict`s, builds a `core_schema` tree from annotations and decorators, and hands it to the Rust `SchemaValidator` and `SchemaSerializer`; validators and serializers are data in that tree, not Python control flow.
- Contract rule: a validator signals failure only with `ValueError` (including `PydanticCustomError`, `PydanticKnownError`, and a nested `ValidationError`) or `AssertionError`; `PydanticOmit` and `PydanticUseDefault` are control flow; everything else propagates unchanged (pydantic-core 2.50.4 `src/validators/function.rs`, `convert_err`).
- Trap: `hide_input_in_errors=True` redacts only `str(exc)`; `exc.errors()` and `exc.json()` still return the raw `input` (lab), and `assert`-based validators vanish under `python -O` (probe).
- Portability fact: this note's lab ran on CPython 3.14.6 only; the 3.12, 3.13, 3.15, and 3.15t cells below are marked not run.
- When not to use it: hot paths that never cross a trust boundary (use `msgspec` or plain dataclasses), and anywhere you need `lookaround` regexes without opting into `regex_engine='python-re'`.

## Mental model

```mermaid
flowchart TD
    A["class body + bases + class kwargs<br/>model_config merge"] --> B["ConfigWrapper<br/>48 keys, defaults from _config.py"]
    B --> C["GenerateSchema<br/>annotations + decorators -> core_schema"]
    C --> D["SchemaValidator (Rust)"]
    C --> E["SchemaSerializer (Rust)"]
    F["per-call overrides<br/>strict, extra, from_attributes, context, by_alias, by_name"] --> D
    G["per-call dump options<br/>mode, include, exclude, by_alias, serialize_as_any"] --> E
    D -->|"ValueError / AssertionError / Omit / UseDefault"| H["line errors -> ValidationError<br/>112 core types + Python-side custom types"]
    D -->|"TypeError, other exceptions"| I["propagate unchanged"]
```

Class creation is the expensive step: `ConfigDict` is resolved once, annotations and decorators are folded into a `core_schema` tree, and Rust builds an immutable validator and serializer from it.
After that, config only changes behavior through the schema, so a config key that is read at schema-build time (such as `regex_engine`) fails at class definition, while a key that is read at call time (such as `strict` via a `model_validate` argument) can be overridden per call.
Validation errors flow out of Rust as line errors with a `type`, a `loc`, and a `ctx`, while exceptions that are not part of the validation contract skip that machinery entirely.

## How it works

### Config resolution and the key inventory

`ConfigDict` is a `TypedDict(total=False)` whose annotations are the 48 valid keys; `pydantic._internal._config.config_defaults` supplies one default per key, and a test pins `config_keys() == set(config_defaults())` (lab; pydantic 2.14.3 `pydantic/config.py`, `ConfigDict`; `pydantic/_internal/_config.py`, `config_defaults`).
Subclass configs merge key by key: `Child` with `ConfigDict(str_to_lower=False)` under a parent with `extra='forbid', str_to_lower=True` yields `{'extra': 'forbid', 'str_to_lower': False}` (lab).
Class keyword arguments are config too, and when both `model_config` and `class K(BaseModel, extra='forbid')` set `extra`, the class keyword won in a probe (`{'extra': 'forbid'}`, no error).
Removed or renamed v1 keys (`orm_mode`, `allow_population_by_field_name`, `schema_extra`, `anystr_lower`, and others in `V2_RENAMED_KEYS` and `V2_REMOVED_KEYS`) emit one `UserWarning` that names the replacement for each renamed key and says "has been removed" for each removed key (lab; `pydantic/_internal/_config.py`, `check_deprecated`).
`schema_generator` is deprecated since 2.10 and has no effect (`check_deprecated`).

`_build_effective_config` implements the `validate_by_alias` and `validate_by_name` pair: setting only `populate_by_name=True` maps to `validate_by_alias=True, validate_by_name=True`; setting `validate_by_alias=False` alone forces `validate_by_name=True`; setting both to `False` raises `PydanticUserError` with code `validate-by-alias-and-name-false` at class definition (lab).

| Group | Keys (default) | What they do, with the verified edge |
|---|---|---|
| Strings | `str_strip_whitespace` (`False`), `str_to_lower` (`False`), `str_to_upper` (`False`), `str_min_length` (`0`), `str_max_length` (`None`) | Applied strip, then case, then length: `"  ab "` with upper and min 2 gives `"AB"`; `" a "` fails `string_too_short` because length is checked after strip (lab). |
| Unknown input | `extra` (`None`, behaves as `'ignore'`) | `'allow'` stores extras in `__pydantic_extra__`; `model_validate(..., extra='forbid')` overrides the model for one call and yields `extra_forbidden` at `loc=('z',)` (lab). |
| Mutability | `frozen` (`False`), `validate_assignment` (`False`) | `frozen` gives `frozen_instance` on assignment and a field-based `__hash__`; `validate_assignment` runs the field pipeline on `setattr`, so `"5"` becomes `5` and `"x"` fails `int_parsing` (lab). |
| Aliases | `alias_generator`, `validate_by_alias` (`True`), `validate_by_name` (`False`), `serialize_by_alias` (`False`), `loc_by_alias` (`True`), `populate_by_name` | `loc_by_alias=False` reports error `loc` by field name even when input used the alias; `serialize_by_alias` defaults to `False` and the 2.14.3 docstring says v3 is expected to flip it to `True` (lab; `config.py`, `serialize_by_alias`). |
| Strictness | `strict` (`False`), `coerce_numbers_to_str` (`False`), `allow_inf_nan` (`True`) | `strict=True` rejects `"1"` for `int` in Python and in JSON mode (`int_type`), and `model_validate(..., strict=False)` relaxes it per call (lab); `coerce_numbers_to_str=True` turned `12` into `"12"` and `allow_inf_nan=False` yields `finite_number` for NaN (probe). |
| Instances | `revalidate_instances` (`'never'`), `from_attributes` (`False`), `arbitrary_types_allowed` (`False`), `ignored_types` (`()`) | `revalidate_instances` is read from the model being validated (the inner model), not the container: with `'always'` on `Inner`, a mutated `Inner(a='bad')` fails at `loc=('inner','a')`; with the default it passes through untouched (lab; `pydantic-core src/validators/model.rs`, `Revalidate::should_revalidate`). |
| Defaults | `validate_default` (`False`) | A bad default is trusted unless `True`, in which case omitting the field gives `int_parsing` (lab). |
| JSON wire | `ser_json_timedelta` (`'iso8601'`), `ser_json_temporal` (`'iso8601'`), `val_temporal_unit` (`'infer'`), `ser_json_bytes` and `val_json_bytes` (`'utf8'`), `ser_json_inf_nan` (`'null'`) | Float timedelta and base64 bytes and `Infinity` round-trip (`{"d":90.0,"b":"aGk=","f":Infinity}`); `ser_json_temporal='milliseconds'` also emitted `td` as `1000.0`, but `val_temporal_unit` did not apply to `timedelta` (`1000` parsed as 1000 seconds) (lab). `ser_json_temporal` (2.12) takes precedence over `ser_json_timedelta`. |
| Errors | `hide_input_in_errors` (`False`), `validation_error_cause` (`False`), `loc_by_alias` | `hide_input_in_errors` removes `input_value` from `str(exc)` but not from `errors()` or `json()`, which take a separate `include_input=True` default (pydantic-core 2.50.4 `src/errors/validation_exception.rs`, `ValidationError::errors`); `validation_error_cause=True` sets `__cause__` to an `ExceptionGroup` of the original exceptions (lab). |
| Schema output | `title`, `model_title_generator`, `field_title_generator`, `json_schema_extra`, `json_schema_serialization_defaults_required`, `json_schema_mode_override`, `use_attribute_docstrings` | `title` and `field_title_generator` reach `model_json_schema()`; a docstring after an attribute becomes `description` with `use_attribute_docstrings` (lab). The OpenAPI side belongs to [[OpenAPI-3-0-vs-3-1-vs-3-2-and-JSON-Schema-2020-12-Syntax-Reference]]. |
| Build and engine | `defer_build` (`False`), `regex_engine` (`'rust-regex'`), `cache_strings` (`True`), `protected_namespaces` (`('model_validate', 'model_dump')`), `url_preserve_empty_path` (`False`), `polymorphic_serialization` (`False`) | `defer_build=True` left a `MockValSer` placeholder until first use (probe); the default Rust regex rejected `(?=a)a` at class build with `SchemaError` while `'python-re'` accepted it (probe); `url_preserve_empty_path=True` keeps `https://example.com` instead of `https://example.com/` (lab); a field named `model_validate_x` triggers a `UserWarning` while `model_name` does not (lab, probe). |
| Not executed here | `json_encoders`, `plugin_settings`, `schema_generator`, `model_title_generator` | Source-read only (`config.py`); `schema_generator` is a no-op since 2.10. |

Two keys are easy to misattribute.
`polymorphic_serialization` must be set on the declared (base) model: set on the holder it changed nothing, set on `PolyBase` it made `PolyHolder(x=PolySub()).model_dump()` include the subclass field `b` (probe, then lab).
`model_dump(polymorphic_serialization=True)` and `serialize_as_any=True` give the same result for one call, and `SerializeAsAny[T]` does it per field (lab).

### The validator pipeline

Five validator forms exist: `BeforeValidator`, `AfterValidator`, `PlainValidator`, `WrapValidator` as `Annotated` metadata, and `@field_validator(mode=...)` and `@model_validator(mode=...)` as decorators (pydantic 2.14.3 `pydantic/functional_validators.py`).
They are folded into the schema by `GenerateSchema`, so order is a function of where they sit, not of when you wrote them.
The measured order for one field that carries every kind (lab, `validator_order`):

```text
model_wrap_enter, model_before, decorator_before,
annotated_before_2, annotated_before_1,
annotated_after_1, annotated_after_2,
decorator_after, model_after, model_wrap_exit
```

Read it as nesting: `before` and `wrap` run outside-in, `after` runs inside-out; `Annotated` `BeforeValidator`s run right to left while `AfterValidator`s run left to right; decorator validators wrap the `Annotated` ones because they are appended after the field's existing metadata (Pydantic 2.14 validators concept page, "Ordering of validators").
Model validators split into two layers: `before` validators are applied to the inner fields schema and `wrap` and `after` validators around the model schema (pydantic 2.14.3 `pydantic/_internal/_generate_schema.py`, `apply_model_validators`, modes `'inner'` and `'outer'`), so a model `wrap` encloses every model `before` regardless of declaration order (probe: declaring the `wrap` first still gave `wrap_enter, before, wrap_exit`); within one layer, model `before` validators run later-defined first (`b2, b1`) and model `after` validators run in definition order (`a1, a2`) (probe, CPython 3.14.6).

- `PlainValidator` replaces the inner type validator entirely: `plain="abc"` on `int` passed and stayed `"abc"` (lab); `field_validator(mode='plain')` defaults `json_schema_input_type` to `Any` (`functional_validators.py`, `field_validator`).
- `WrapValidator` receives a handler and may swallow the error: `"z"` became `-1` (lab).
- `ValidationInfo` carries `field_name`, `data` (only the fields validated before this one), `mode` (`'python'` or `'json'`), `context`, and `config`; if an earlier field failed, it is absent from `data` (lab; `function.rs`, `ValidationInfo`).
- `field_validator` raises `PydanticUserError` at decoration or class-build time: code `decorator-missing-arguments` with no field names, `validator-input-type` for `json_schema_input_type` on `mode='after'`, `validator-instance-method` on instance methods, `decorator-missing-field` for an unknown field name unless `check_fields=False` (lab, except `validator-instance-method`, probe).
- `model_validator(mode='after')` on a classmethod emits `PydanticDeprecatedSince212`; use an instance method returning `self` (lab; `functional_validators.py`, `model_validator`).
- `SkipValidation[T]` swaps the schema for `any` and keeps `T` for serialization and JSON Schema; `InstanceOf[T]` validates by `isinstance` in Python mode and by the original schema from JSON; `ValidateAs(FromType, hook)` validates as a natively supported type and then builds the custom type (source-read, `functional_validators.py`).

### How failure becomes an error type

pydantic-core's `convert_err` is the whole contract (pydantic-core 2.50.4 `src/validators/function.rs`, `convert_err`):
`PydanticCustomError`, `PydanticKnownError`, and a `ValidationError` (all `ValueError` subclasses) become line errors keeping their own type and context; any other `ValueError` becomes `value_error` with `ctx.error` the original exception; `AssertionError` becomes `assertion_error`; `PydanticOmit` becomes `ValError::Omit` (the item is dropped from a list); `PydanticUseDefault` becomes `ValError::UseDefault`; anything else, including `TypeError`, is an internal error and propagates.
The source comment says why: `TypeError` is "now considered as a runtime error to catch errors in function signatures".
Lab result for one model with four failing fields: `value_error`, `assertion_error`, `my_code` (custom, message `custom 7`), `greater_than` (known, with `ctx={'gt': 3}`), and a `TypeError` validator raised the raw `TypeError`.

### Serializers

`field_serializer` (`mode='plain'` or `'wrap'`, `when_used`, `return_type`, `check_fields`), `model_serializer` (`mode`, `when_used`, `return_type`), `PlainSerializer`, and `WrapSerializer` replace or wrap the Rust serializer for a field or model (pydantic 2.14.3 `pydantic/functional_serializers.py`).
`WhenUsed` has exactly four values: `'always'`, `'unless-none'`, `'json'`, `'json-unless-none'` (probe, `typing.get_args`).
Lab results: a `field_serializer` returning `sorted(set)` gives `{'a': 1, 'b': [1, 2, 3]}` in Python mode; `when_used='json'` on `a` gives `'#1'` only in `mode='json'` and `model_dump_json()`; a wrap `model_serializer` sees `info.mode` and `info.exclude`; two serializers for one field raise `multiple-field-serializers` at class build; `@computed_field` appears in `model_dump()` and is `required` in the serialization JSON Schema but not the validation one.
The `return_type` annotation drives the serialization JSON Schema: `sorted_list -> list[int]` produced `{'type': 'array', 'items': {'type': 'integer'}}` and `tagged -> str` produced `{'type': 'string'}` (probe).

### The Annotated type family

Constraints are metadata, so they compose and are inspectable: `PositiveInt` is `Annotated[int, annotated_types.Gt(0)]` and `FilePath` is `Annotated[Path, PathType('file')]` (`pydantic/types.py`).
The lab asserts 22 type cases, each as `(good value passes, bad value fails with this exact error type)`:

| Type | Bad input | Error `type` |
|---|---|---|
| `PositiveInt`, `NegativeFloat` | `0`, `0.0` | `greater_than`, `less_than` |
| `StrictInt`, `StrictBool` | `"1"`, `1` | `int_type`, `bool_type` |
| `FiniteFloat` | `inf` | `finite_number` |
| `Field(multiple_of=3)` | `4` | `multiple_of` |
| `StringConstraints(pattern='^a')` | `"b"` | `string_pattern_mismatch` |
| `Decimal` with `max_digits=3` | `"12.34"` | `decimal_max_digits` |
| `UUID4` | version-1 UUID | `uuid_version` |
| `Json[list[int]]` | `'[1, "a"]'` | `int_parsing` at `loc=(1,)` |
| `PastDate` | `"2999-01-01"` | `date_past` |
| `AwareDatetime`, `NaiveDatetime` | naive, aware | `timezone_aware`, `timezone_naive` |
| `FilePath`, `NewPath` | missing file, existing path | `path_not_file`, `path_exists` |
| `IPvAnyAddress` | `"999.1.1.1"` | `ip_any_address` |
| `list` min and max length | 1 item, 3 items | `too_short`, `too_long` |
| `Literal['a','b']` | `"c"` | `literal_error` |
| `HttpUrl` | `ftp://...`, 2100-char host | `url_scheme`, `url_too_long` |
| `PostgresDsn` | `mysql://x` | `url_scheme` |

Notes from the probes: `NewPath` also has a `parent_does_not_exist` error, so its good value must live in an existing directory; `Annotated[Any, Strict()]` raises `RuntimeError: Unable to apply constraint 'strict' to schema of type 'any'` at schema build; `SecretStr` reprs as `SecretStr('**********')` and `SecretBytes` as `SecretBytes(b'**********')` (its `str` is `b'**********'`); `EmailStr` raises `ImportError` unless `email-validator` is installed, and the lab workspace does not pin it.
`HttpUrl` normalizes: `https://user:pw@Example.COM:443/a?b=1#f` printed as `https://user:pw@example.com/a?b=1#f` with `port` `443` (probe).
Union validation is "smart" by default and keeps the exact match: `int | str` given `"1"` returns `"1"`, while `Field(union_mode='left_to_right')` returns `1` (lab).
`FailFast` stops a list at the first bad item: two bad items gave one error with `FailFast` and two without (probe).

### The error catalogue

pydantic-core 2.50.4 defines 112 error types: `list_all_errors()` returns 112 entries, `core_schema.ErrorType` lists the same 112 names, and a test pins that equality (lab; `pydantic-core src/errors/types.rs`, `ErrorType`).
Each carries a `{placeholder}` message template and an optional `ctx`; the representative ones for APIs are below.

| Family | Types | Typical trigger |
|---|---|---|
| Structure | `missing`, `extra_forbidden`, `frozen_field`, `frozen_instance`, `model_type`, `model_attributes_type`, `dict_type`, `list_type`, `union_tag_invalid`, `union_tag_not_found` | missing key, `extra='forbid'`, wrong container, discriminator miss |
| Scalars | `int_type`, `int_parsing`, `int_from_float`, `float_parsing`, `bool_parsing`, `string_type`, `bytes_type`, `none_required` | wrong JSON type, unparsable string |
| Bounds | `greater_than`, `greater_than_equal`, `less_than`, `less_than_equal`, `multiple_of`, `finite_number`, `too_short`, `too_long`, `string_too_short`, `string_too_long`, `string_pattern_mismatch` | `Field` constraints |
| Time | `date_parsing`, `datetime_parsing`, `time_delta_parsing`, `date_past`, `datetime_future`, `timezone_aware`, `timezone_naive`, `timezone_offset` | ISO 8601 parse and tz rules |
| Network and ids | `url_parsing`, `url_scheme`, `url_too_long`, `uuid_parsing`, `uuid_version`, `json_invalid`, `json_type` | URLs, UUIDs, raw JSON |
| Decimal | `decimal_parsing`, `decimal_max_digits`, `decimal_max_places`, `decimal_whole_digits` | `Decimal` constraints |
| User code | `value_error`, `assertion_error`, `literal_error`, `enum`, `is_instance_of`, `recursion_loop` | validators, `Literal`, `Enum` |

Error types are not only Rust: `path_not_file`, `path_exists`, `parent_does_not_exist`, and `ip_any_address` appeared in the lab and are not in the 112 (Python-side `PydanticCustomError`s raised in `pydantic/types.py`, `PathType`, and `pydantic/networks.py`).
`ValidationError.errors()` entries carry `type`, `loc`, `msg`, `input`, optional `ctx`, and a `url` of the form `https://errors.pydantic.dev/2.14/v/int_type` (lab); `error_count()` and `title` (qualified function name for `validate_call`, for example `test_...<locals>.bad_return`) are also on the exception (lab).

A separate set, `PydanticErrorCodes`, has 49 codes for `PydanticUserError` (definition-time misuse), such as `validator-signature`, `field-serializer-signature`, `multiple-field-serializers`, `discriminator-needs-literal`, `class-not-fully-defined`, `base-model-instantiated`, and `validate-by-alias-and-name-false` (lab count; `pydantic/errors.py`, `PydanticErrorCodes`); their URL prefix is `/u/`, not `/v/`.

## Numbers and limits

| Quantity | Value | Source or measurement |
|---|---|---|
| `ConfigDict` keys | 48 | lab, `config_keys()`, pydantic 2.14.3 on CPython 3.14.6, macOS 27.3 arm64 |
| pydantic-core error types | 112 | lab, `core_error_catalogue()`, pydantic-core 2.50.4 |
| `PydanticErrorCodes` | 49 | lab, `error_code_count()` |
| `HttpUrl` max length | 2083 characters (`url_too_long`, `ctx.max_length=2083`) | lab (a 2100-char host failed), probe printed the limit |
| `ser_json_inf_nan` default | `'null'` | `pydantic/_internal/_config.py`, `config_defaults` |
| `val_temporal_unit` `'infer'` boundary | seconds if `abs(v)` is at most `2e10` (20,000,000,000), else milliseconds; the `config.py` docstring says `2^{10}`, which the probe contradicts | probe: a `datetime` field given `2000` parsed as `1970-01-01T00:33:20+00:00` (seconds), `20000000000` as `2603-10-11T11:33:20+00:00` (seconds), `20000000001` as `1970-08-20T11:33:20.001000+00:00` (milliseconds); CPython 3.14.6, macOS 27.3 arm64 |
| Lab runtime | 50 tests passed in 0.44 s | `uv run --frozen pytest ... -q` from `labs/`, CPython 3.14.6, macOS 27.3 arm64 (Darwin 27.3.0), uv 0.11.26; one run, wall time varies with load |
| Throughput of pydantic-core | not measured here | see the performance note in folder 09 |

## Portability

| Dimension | Result | Evidence |
|---|---|---|
| CPython 3.14.6 | 50 of 50 lab tests pass | lab, rerun on macOS 27.3 arm64 (as of 2026-11) |
| CPython 3.12, 3.13, 3.15, 3.15t | not run | the brief paused the matrix; claim nothing beyond: `requires-python = ">=3.12,<3.16"` in `labs/pyproject.toml` |
| `validation_error_cause` | `__cause__` was an `ExceptionGroup` on 3.14.6 | lab; behavior on other interpreters not run |
| pydantic 2.14.3 vs earlier | `ser_json_temporal`, `val_temporal_unit` since 2.12; `validate_by_alias`, `validate_by_name`, `serialize_by_alias` since 2.11; `val_json_bytes` since 2.9 | `config.py` `version-added` notes |
| `model_validator(mode='after')` classmethod | deprecated since 2.12 | `functional_validators.py` warning text, lab |
| pydantic-core source location | the Rust crate lives in the `pydantic/pydantic` repo under `pydantic-core/` at tag `v2.14.3` (`Cargo.toml` `version = "2.50.4"`); the old `pydantic/pydantic-core` tag URL returned 404 | fetched |
| HTTP versions, servers | not applicable to this reference | see [[FastAPI-Starlette-and-ASGI-3-0-Lifecycle-and-Event-Reference]] |

## Worked example

Implementation: [implementation](../labs/src/api_labs/f27_reference/pydantic_v2_cheat_sheet.py).
Test: [test](../labs/tests/f27_reference/test_pydantic_v2_configdict_validators_serializers_and_types_cheat_sheet.py).

Simplified excerpt of the validator pipeline probe: every validator kind appends its label to `context['log']`, so order is observed, not assumed.

```python
def _step(label: str) -> typing.Callable[[Any, ValidationInfo], Any]:
    def run(value: Any, info: ValidationInfo) -> Any:
        context = cast("dict[str, list[str]]", info.context)
        context["log"].append(label)
        return value
    return run

class Traced(BaseModel):
    x: Annotated[int,
        BeforeValidator(_step("annotated_before_1")), BeforeValidator(_step("annotated_before_2")),
        AfterValidator(_step("annotated_after_1")), AfterValidator(_step("annotated_after_2"))]

    @field_validator("x", mode="before")
    @classmethod
    def decorator_before(cls, v, info): return _step("decorator_before")(v, info)
    # decorator_after, model_before, model_after, model_wrap: same shape

def validator_order() -> list[str]:
    log: list[str] = []
    Traced.model_validate({"x": 1}, context={"log": log})
    return log
```

Simplified excerpt of the failure-signal model and its asserted result:

```python
class Failures(BaseModel):
    a: int = 0; b: int = 0; c: int = 0; d: int = 0
    # a: raise ValueError("bad a")            -> value_error
    # b: assert v > 5, "b small"              -> assertion_error
    # c: raise PydanticCustomError("my_code", "custom {x}", {"x": 7})
    # d: raise PydanticKnownError("greater_than", {"gt": 3})

assert attempt(lambda: Failures(a=1, b=1, c=1, d=1)) == [
    ("value_error", ("a",)), ("assertion_error", ("b",)),
    ("my_code", ("c",)), ("greater_than", ("d",)),
]
```

Captured run (`cd labs && uv run --frozen pytest tests/f27_reference/test_pydantic_v2_configdict_validators_serializers_and_types_cheat_sheet.py -q`; CPython 3.14.6; macOS 27.3 arm64, Darwin 27.3.0; uv 0.11.26):

```text
..................................................                       [100%]
50 passed in 0.44s
```

Three behaviors surprised the first draft of the tests and are now documented findings:
`hide_input_in_errors` still leaks `input` through `errors()` and `json()`.
An unknown `@field_validator` name raises `decorator-missing-field`, not `decorator-invalid-fields`.
`ValidationError.title` for `validate_call` is the qualified function name.
Probe output on the same install: `python -I -O` dropped `assertion_error` for `b=1` while `python -I` kept it (`value_error`, `assertion_error`, `my_code`, `greater_than` versus `value_error`, `my_code`, `greater_than`).

## Pitfalls

> [!warning] `assert` as a validator disappears under `python -O`
> Trigger: a `@field_validator` that uses `assert` and a deployment that runs with `-O` or `PYTHONOPTIMIZE`.
> Symptom: the constraint is silently skipped; the probe above shows `assertion_error` vanishing from the result.
> Fix: raise `ValueError` or `PydanticCustomError`; keep `assert` only for invariants you accept losing.

> [!warning] `hide_input_in_errors` does not make error payloads safe
> Trigger: `ConfigDict(hide_input_in_errors=True)` on a model that receives passwords or tokens, then returning `exc.errors()` or `exc.json()` in a response or log line.
> Symptom: the raw `input` is still there (lab: `"secret"` present in `json()`); only `str(exc)` and `repr` are redacted.
> Fix: build your own problem-details body from `type`, `loc`, and `msg`, or call `errors(include_input=False)` and `json(include_input=False)`; see [[HTTP-Methods-Status-Codes-and-Headers-Complete-Reference-RFC-9110-to-RFC-10008]] for status mapping.

> [!warning] `TypeError` in a validator is a crash, not a 422
> Trigger: a validator written with `int(x)` on unexpected input raising `TypeError`.
> Symptom: the raw `TypeError` propagates out of `model_validate` (lab), so no `ValidationError` handler sees it.
> Fix: catch and re-raise as `ValueError`; pydantic-core deliberately treats `TypeError` as a signature bug (`convert_err` comment).

> [!warning] `revalidate_instances` is read from the inner model
> Trigger: setting it on the container to force re-validation of nested instances.
> Symptom: no effect; a mutated nested model passes through (lab).
> Fix: set `revalidate_instances='always'` on the nested model class, or call `model_validate` on its dumped dict.

> [!warning] Default `serialize_by_alias=False` surprises camelCase APIs
> Trigger: `alias_generator=to_camel` with a plain `model_dump()`.
> Symptom: snake_case keys on the wire even though input is camelCase (lab: `Aliased(FOO=1).model_dump()` needs `serialize_by_alias=True` to emit `FOO`).
> Fix: set `serialize_by_alias=True`, expecting the default to flip in v3 (`config.py` docstring).

> [!warning] Lookaround patterns fail at class definition
> Trigger: `Field(pattern=r'(?=a)a')` with the default `regex_engine='rust-regex'`.
> Symptom: `SchemaError: ... look-around, including look-ahead and look-behind, is not supported` when the class is created (probe).
> Fix: simplify the pattern, or set `regex_engine='python-re'` and accept the backtracking risk.

> [!warning] `Annotated[Any, Strict()]` and decimals on strings fail late
> Trigger: applying `Strict()` to `Any`, or `max_digits` to an `Any`-typed field fed a `str`.
> Symptom: `RuntimeError: Unable to apply constraint 'strict' to schema of type 'any'` at build; `TypeError: Unable to apply constraint 'max_digits' to supplied value 1.5` at validation (probe, and lab development).
> Fix: annotate the real type (`Decimal`) so the constraint lowers into a typed validator.

## Security and robustness

- Error payloads are an information channel: treat `input` and `ctx` as sensitive and project them out before returning errors; see [[API-Security-and-OWASP-Top-10-2023-Verification-Checklist]].
- `extra='forbid'` is the mass-assignment defense on write models; the default `ignore` drops unknown keys silently, and `allow` stores them in `__pydantic_extra__` and includes them in `model_dump()` (lab), which can leak attacker-controlled keys downstream.
- `strict=True` removes surprising coercions (`"1"` to `1`, `1` to `True` via lax rules) on trust boundaries; the per-call `strict` argument lets internal callers relax it.
- Resource limits live in the types: `str_max_length`, `Field(max_length=...)` on collections, `HttpUrl`'s 2083-character cap, and `FailFast` bound work per request; `cache_strings` trades memory for speed and its docstring recommends `'keys'` or `'none'` when repeated strings are rare.
- `SecretStr` and `SecretBytes` mask `repr` and `str` but are not encryption; `get_secret_value()` returns the plaintext (lab, probe).
- The default Rust engine rejects lookaround (probe), so it cannot be driven into catastrophic backtracking by a pattern; opting into `python-re` removes that guarantee: pydantic-core 2.50.4 pins `regex = "1.13.1"` (`Cargo.toml`), whose crate documentation states that "all regex searches in this crate have worst case `O(m * n)` time complexity" in exchange for lacking look-around and backreferences (regex 1.13.1 `src/lib.rs`, crate docs); the bound is read, not measured here.

## The principal's view

The decision is where the validation contract lives: Pydantic models at every trust boundary, with a single shared `ConfigDict` base per bounded context (`extra='forbid'`, `strict` where the producer is a machine, `serialize_by_alias=True`, `hide_input_in_errors=True` only as defense in depth) and error rendering owned by one adapter.
Centralizing config avoids the failure mode where thirty models each pick different `extra` and alias settings, and a field rename becomes a breaking wire change that nothing flags.
The organizational trade-off is upgrade coupling: 48 keys and a deprecation cadence (2.4, 2.5, 2.7, 2.9, 2.11, and 2.12 each added config keys per their `version-added` notes in `config.py`) mean a shared base class is also a shared blast radius, so pin pydantic and pydantic-core together and run a lab like this one as a version-bump gate.
Choose a different tool when the model never faces untrusted input and the hot loop dominates (dataclasses, `msgspec`), or when the wire contract is owned by a schema language that generates code (Protobuf, OpenAPI codegen); in those cases Pydantic belongs at the edge only.

## Interview questions

> [!question] L5: Which exceptions raised inside a `field_validator` become a `ValidationError`, and which escape?
>
> > [!success]- Answer
> > `ValueError` (and subclasses such as `PydanticCustomError` and `PydanticKnownError`) and `AssertionError` become line errors of type `value_error` or `assertion_error`.
> > `PydanticOmit` and `PydanticUseDefault` are control-flow signals.
> > Everything else, notably `TypeError`, propagates as the original exception (pydantic-core `convert_err`).
> >
> > Follow-up: Why did the maintainers exclude `TypeError`?

> [!question] L5: Predict the output: `class M(BaseModel): model_config = ConfigDict(str_strip_whitespace=True, str_to_upper=True, str_min_length=2)` and `a: str`; what do `M(a="  ab ")` and `M(a=" a ")` do?
>
> > [!success]- Answer
> > The first gives `a='AB'`: strip, then upper, then length 2 passes.
> > The second strips to `"a"`, upper-cases to `"A"`, and fails `string_too_short` at `loc=('a',)`, because length is checked after the transforms.
> >
> > Follow-up: Where does `str_max_length` sit in that order?

> [!question] L5: What is the difference between `ConfigDict(strict=True)` and `model_validate(data, strict=False)` on that model?
>
> > [!success]- Answer
> > The config sets the default for the model, so `"1"` for an `int` field fails `int_type` in Python and JSON.
> > The call argument overrides it for one call, so `strict=False` parses `"1"` to `1`.
> >
> > Follow-up: Which other keys have a per-call override?

> [!question] L6: Debug this API: a service sets `hide_input_in_errors=True` on its request models, yet a log shows a user's password - why?
>
> > [!success]- Answer
> > The handler logs or returns `exc.errors()` or `exc.json()`, which still contain `input`; only `str(exc)` is redacted.
> > Build the response from `type`, `loc`, and `msg`, drop `input` and `ctx`, and treat the config flag as defense in depth.
> >
> > Follow-up: What would you change in the framework's validation error handler to make that the default?

> [!question] L6: Debug this API: a model uses `@field_validator('x')` with `assert x > 0`, passes tests, and accepts `x=-1` in production - what happened?
>
> > [!success]- Answer
> > Production runs under `python -O` or `PYTHONOPTIMIZE`, which removes `assert` statements, so the validator body never raises.
> > Raise `ValueError` or `PydanticCustomError`, or use `Field(gt=0)` so the constraint lives in the schema.
> >
> > Follow-up: How would you make the test suite fail if someone reintroduces it?

> [!question] L6: Given two `BeforeValidator`s, two `AfterValidator`s in `Annotated`, and a decorator `before` and `after`, what runs first?
>
> > [!success]- Answer
> > Decorator `before`, then the `Annotated` `BeforeValidator`s right to left, then the type validator, then the `AfterValidator`s left to right, then the decorator `after` (lab).
> > Model-level `before` runs ahead of all of these and model-level `after` runs after them.
> >
> > Follow-up: How does a `WrapValidator` change the nesting?

> [!question] L7+: You set `revalidate_instances='always'` on the container model and a mutated nested instance still passes - explain and fix it.
>
> > [!success]- Answer
> > The setting is read by the validator of the model being validated, so only the nested class's own config matters (`model.rs`, `Revalidate::should_revalidate`).
> > Set it on the nested class, or accept the cost of dumping and re-validating at the boundary.
> >
> > Follow-up: What is the per-call cost trade-off, and when is `'subclass-instances'` the right middle ground?

> [!question] L7+: A shared `BaseSchema` is used by 80 models and `serialize_by_alias` must flip ahead of the v3 default change - how do you roll it out safely?
>
> > [!success]- Answer
> > Set it on the shared base, because subclasses merge config key by key, then run a contract test that dumps every model and diffs keys against a stored OpenAPI snapshot.
> > Version the change behind the API version policy, since keys on the wire change from field names to aliases for any model that defines one.
> >
> > Follow-up: Which models are unaffected, and why?

> [!question] L7+: Design the validation-error contract for a public API built on Pydantic.
>
> > [!success]- Answer
> > Map `type` and `loc` to a stable problem-details extension, drop `input` and `ctx` by default, keep `msg` out of the contract because message text is not a stable identifier, and pin both packages.
> > Treat the 112 core types and the 49 definition-time codes as separate namespaces: only the first reaches clients.
> >
> > Follow-up: How do you detect that a pydantic upgrade added or renamed an error type?

## Related

Prerequisites: [[OpenAPI-3-0-vs-3-1-vs-3-2-and-JSON-Schema-2020-12-Syntax-Reference]]

Next: [[FastAPI-Starlette-and-ASGI-3-0-Lifecycle-and-Event-Reference]]

See also: [[02-Programming-Languages/Python/Python-Backend-Interview-Prep/04-FastAPI]], [[API-Engineering-Glossary]], [[Numbers-Every-API-Engineer-Should-Know-Latencies-Limits-and-Throughput]], [[API-Security-and-OWASP-Top-10-2023-Verification-Checklist]]

- Lab: `labs/tests/f27_reference/test_pydantic_v2_configdict_validators_serializers_and_types_cheat_sheet.py`

## Further reading

- [Pydantic 2.14.3 `config.py`](https://raw.githubusercontent.com/pydantic/pydantic/v2.14.3/pydantic/config.py): the 48 keys with their docstrings and `version-added` notes.
- [Pydantic 2.14.3 `functional_validators.py`](https://raw.githubusercontent.com/pydantic/pydantic/v2.14.3/pydantic/functional_validators.py): the validator decorators, `SkipValidation`, `InstanceOf`, and `ValidateAs`.
- [pydantic-core `src/validators/function.rs`](https://raw.githubusercontent.com/pydantic/pydantic/v2.14.3/pydantic-core/src/validators/function.rs): `convert_err`, the exact failure contract for validators.
- [pydantic-core `src/errors/types.rs`](https://raw.githubusercontent.com/pydantic/pydantic/v2.14.3/pydantic-core/src/errors/types.rs): the `ErrorType` enum and message templates.
- [pydantic-core `src/validators/model.rs`](https://raw.githubusercontent.com/pydantic/pydantic/v2.14.3/pydantic-core/src/validators/model.rs): `Revalidate` and model instance handling.
- [Pydantic 2.14 validation errors reference](https://docs.pydantic.dev/2.14/errors/validation_errors/): the maintainers' list of error types with examples.
- [Pydantic 2.14 validators concept page](https://docs.pydantic.dev/2.14/concepts/validators/): the maintainers' account of validator ordering.
