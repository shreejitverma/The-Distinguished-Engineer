---
type: problem
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://raw.githubusercontent.com/pydantic/pydantic/v2.14.3/pydantic-core/Cargo.toml"
  - "https://raw.githubusercontent.com/pydantic/pydantic/v2.14.3/pydantic-core/src/validators/union.rs"
  - "https://raw.githubusercontent.com/pydantic/pydantic/v2.14.3/pydantic-core/src/validators/validation_state.rs"
  - "https://raw.githubusercontent.com/pydantic/pydantic/v2.14.3/pydantic-core/src/validators/with_default.rs"
  - "https://raw.githubusercontent.com/pydantic/pydantic/v2.14.3/pydantic-core/src/validators/function.rs"
  - "https://raw.githubusercontent.com/pydantic/pydantic/v2.14.3/pydantic-core/src/validators/model.rs"
  - "https://raw.githubusercontent.com/pydantic/pydantic/v2.14.3/pydantic-core/src/validators/model_fields.rs"
  - "https://raw.githubusercontent.com/pydantic/pydantic/v2.14.3/pydantic-core/src/validators/bool.rs"
  - "https://raw.githubusercontent.com/pydantic/pydantic/v2.14.3/pydantic-core/src/input/input_python.rs"
  - "https://raw.githubusercontent.com/pydantic/pydantic/v2.14.3/pydantic-core/src/input/shared.rs"
  - "https://raw.githubusercontent.com/pydantic/pydantic/v2.14.3/pydantic/_internal/_generate_schema.py"
  - "https://raw.githubusercontent.com/pydantic/pydantic/v2.14.3/pydantic/_internal/_discriminated_union.py"
  - "https://raw.githubusercontent.com/pydantic/pydantic/v2.14.3/pydantic/fields.py"
  - "https://raw.githubusercontent.com/pydantic/pydantic/v2.14.3/pydantic/main.py"
  - "https://raw.githubusercontent.com/pydantic/pydantic/v2.14.3/pydantic/functional_serializers.py"
  - "https://raw.githubusercontent.com/pydantic/pydantic/v2.14.3/docs/concepts/unions.md"
  - "https://raw.githubusercontent.com/pydantic/pydantic/v2.14.3/docs/concepts/strict_mode.md"
  - "https://raw.githubusercontent.com/pydantic/pydantic/v2.14.3/docs/concepts/validators.md"
  - "https://raw.githubusercontent.com/pydantic/pydantic/v2.14.3/docs/concepts/fields.md"
  - "https://raw.githubusercontent.com/pydantic/pydantic/v2.14.3/docs/concepts/serialization.md"
  - "https://raw.githubusercontent.com/pydantic/pydantic/v2.14.3/HISTORY.md"
  - "https://raw.githubusercontent.com/pydantic/pydantic/v2.14.3/pydantic-core/Cargo.lock"
  - "https://raw.githubusercontent.com/pydantic/pydantic/v2.14.3/pydantic-core/src/build_tools.rs"
  - "https://raw.githubusercontent.com/pydantic/jiter/v0.18.0/crates/jiter/src/number_decoder.rs"
  - "https://owasp.org/API-Security/editions/2023/en/0xa3-broken-object-property-level-authorization/"
  - "https://owasp.org/API-Security/editions/2023/en/0xa4-unrestricted-resource-consumption/"
  - "https://owasp.org/API-Security/editions/2023/en/0xa8-security-misconfiguration/"
  - "https://github.com/advisories/GHSA-mr82-8j83-vxmv"
  - "https://nvd.nist.gov/vuln/detail/CVE-2020-10735"
  - "https://docs.python.org/3/library/stdtypes.html#int-max-str-digits"
  - "https://docs.python.org/3/reference/simple_stmts.html#the-assert-statement"
---

# Predict-the-Output Drills: 16 Pydantic v2 (2.14.3) Traps in Lax vs Strict Coercion, Default Factories, Validator Ordering, Union Dispatch, and Serialization

> [!summary] Claim
> Pydantic v2 behavior that surprises engineers is not random: it follows six small rules in pydantic-core 2.50.4 (a closed lax coercion table, a three-level strictness override, trusted defaults, decorator-outside-annotation validator nesting, exactness-scored union dispatch, and declared-type serialization), and each of the 16 drills below is one rule that you can predict and then prove with a pinned test.

Part of [Interview Drills and Design Reviews](README.md) in [API Engineering](../README.md).

Source paths below are relative to the `pydantic` repository at tag `v2.14.3`, because since 2.13 the `pydantic-core` Rust crate lives in the `pydantic-core/` directory of that repository (HISTORY.md, v2.13.0b1).
`pydantic-core/Cargo.toml` at that tag declares `version = "2.50.4"`, which matches the wheel pinned in `labs/pyproject.toml`.

## TL;DR

- Mechanism: validation is a tree of Rust validators; each leaf scores its own match as `Exact`, `Strict`, or `Lax`, and the parent (a union, a default, a function wrapper) acts on that score and on a per-call `strict` flag.
- Contract rule: a call-time `strict=` beats `Field(strict=)`, which beats `ConfigDict(strict=)`; a default is never validated unless `validate_default`; the declared type, not the runtime type, decides what serialization emits.
- Trap: the traps all come from reading Python semantics into a Rust rule table, for example `bool` is a lax `int` (`True` becomes `1` in `int | str`), `"1"` is a lax `bool`, a hashable mutable default is shared, and `TypeError` in a validator is a 500, not a 422.
- Portability: every result here ran on CPython 3.14.6 with pydantic 2.14.3 and pydantic-core 2.50.4 on macOS; the other CPython legs were not run (checks paused by the author's instruction of 2026-11-11), and smart-union scoring changed in 2.5.0 and 2.8.0, so older Pydantic releases differ.
- When not to use it: do not depend on a lax coercion or a smart-union tie-break as an API contract; use `strict`, a discriminated union, or `union_mode="left_to_right"` and pin the library, because the maintainers reserve the right to tweak smart matching (docs/concepts/unions.md).

## Mental model

```mermaid
flowchart LR
    In["Input<br/>Python object or JSON"] --> S{"strict?<br/>call over field over config"}
    S --> V["Leaf validator<br/>bool int str float"]
    V --> E["Exactness<br/>Exact, Strict, or Lax"]
    E --> U["Union<br/>smart or left_to_right"]
    U --> F["Function validators<br/>before, wrap, after"]
    F --> M["Model fields<br/>defaults, info.data, fields_set"]
    M --> O["Instance, then serializer<br/>built from the declared type"]
```

Read the arrows left to right as the life of one field value.
The `strict` flag is resolved first and travels with the validation state, so a call-time `strict=True` reaches every nested leaf.
Each leaf validator either rejects the input or accepts it and records how exact the match was, and only the union stage looks at that record.
Function validators wrap the leaf or the union from the outside, so their position in the `Annotated` list decides what they see.
The model stage supplies defaults, builds `info.data` from the fields finished so far, and tracks `model_fields_set`.
The last arrow is where a second, independent schema takes over: the serializer was compiled from the declared annotation, so it does not know about the runtime subclass.

## How it works

Each drill states a snippet, asks for a prediction, and gives the captured answer from the lab (`pydantic_traps.py`, run on CPython 3.14.6).
The snippets are simplified excerpts of the lab models; the full models are in the [implementation](../labs/src/api_labs/f25_interview_drills_and_design_reviews/pydantic_traps.py).

### Part A: lax versus strict coercion (traps 1 to 4)

The leaf rules live in `impl Input for Bound<PyAny>` in `pydantic-core/src/input/input_python.rs` (`validate_bool`, `validate_int`, `validate_str`, `validate_float`) and in `pydantic-core/src/input/shared.rs` (`str_as_bool`, `int_as_bool`, `str_as_int`, `clean_int_str`, `float_as_int`).
Each returns a `ValidationMatch` that carries an `Exactness`; `Exact` means the input already had the exact target type, `Strict` means it would also pass in strict mode, and `Lax` means only lax mode accepts it (pydantic-core 2.50.4 `src/validators/validation_state.rs`, `Exactness`).

#### Trap 1: which scalars become a `bool`

```python
# simplified excerpt
class BoolBox(BaseModel):
    b: bool

BoolBox.model_validate({"b": raw})                # lax, for raw in the table
BoolBox.model_validate({"b": raw}, strict=True)   # strict
BoolBox.model_validate_json('{"b": 1}')           # JSON, lax and strict
```

Predict the result for `1`, `1.0`, `0.5`, `2`, `"yes"`, `"ON"`, `"2"`, `" true"`, and `b"y"`.

```text
lax 1            BoolBox(b=True)
lax 0            BoolBox(b=False)
lax 1.0          BoolBox(b=True)
lax 0.5          ERR b:bool_type
lax 2            ERR b:bool_parsing
lax 'yes'        BoolBox(b=True)
lax 'ON'         BoolBox(b=True)
lax 't'          BoolBox(b=True)
lax '2'          ERR b:bool_parsing
lax ' true'      ERR b:bool_parsing
lax b'y'         BoolBox(b=True)
strict True      BoolBox(b=True)
strict 1         ERR b:bool_type
strict 'true'    ERR b:bool_type
json lax 1       BoolBox(b=True)
json strict 1    ERR b:bool_type
```

The lax rule is a closed table, not Python truthiness.
Strings are matched case-insensitively against `0, f, n, no, off, false` and `1, t, y, on, yes, true` with no trimming, so `" true"` fails (pydantic-core 2.50.4 `src/input/shared.rs`, `str_as_bool`).
An `int` must be exactly `0` or `1`, otherwise the error is `bool_parsing` (`int_as_bool`).
A `float` is first required to be integral (`float_as_int`); `0.5` falls through to `bool_type`, which is why `2` and `0.5` produce different error types for the same "not a bool" verdict (`src/input/input_python.rs`, `validate_bool`).
Strict mode accepts only a real `bool`, and strict JSON accepts only `true` and `false` (measured: `{"b": 1}` with `strict=True` gives `bool_type`).

#### Trap 2: which scalars become an `int`

```python
# simplified excerpt
class IntBox(BaseModel):
    i: int
```

Predict `1.0`, `1.5`, `True`, `"1.0"`, `"1.5"`, `"1_000"`, `" 12 "`, `"1e3"`, `nan`, and `2.0**70` in lax mode, then `1.0`, `"1"`, and `True` in strict mode.

```text
lax 1.0                         IntBox(i=1)
lax 1.5                         ERR i:int_from_float
lax True                        IntBox(i=1)
lax '1.0'                       IntBox(i=1)
lax '1.5'                       ERR i:int_parsing
lax '1_000'                     IntBox(i=1000)
lax ' 12 '                      IntBox(i=12)
lax '1e3'                       ERR i:int_parsing
lax nan                         ERR i:finite_number
lax 1.1805916207174113e+21      ERR i:int_parsing_size
strict 1.0                      ERR i:int_type
strict '1'                      ERR i:int_type
strict True                     ERR i:int_type
json strict 1.0                 ERR i:int_type
```

`validate_int` returns `Exact` for a plain `int`, `Strict` for an `int` subclass, and `Lax` for a `bool`, which it rejects with `int_type` in strict mode and converts in lax mode; that is why `True` becomes `1` (`src/input/input_python.rs`, `validate_int`).
A string goes through `clean_int_str`, which trims whitespace, accepts one leading `+` or `-`, strips leading zeros, strips a trailing `.0` run, and removes underscores, so `"1_000"` is `1000` and `"1.0"` is `1` but `"1e3"` is not an integer (`src/input/shared.rs`, `str_as_int` and `clean_int_str`).
A float must be finite and integral and must fit the `i64` range, otherwise the error is `finite_number`, `int_from_float`, or `int_parsing_size` (`float_as_int`).

#### Trap 3: `str` does not stringify numbers

```python
# simplified excerpt
class StrBox(BaseModel):
    s: str

class NumberStrBox(BaseModel):
    model_config = ConfigDict(coerce_numbers_to_str=True)
    s: str
```

Predict `b"hi"`, `bytearray(b"hi")`, `1`, `1.5`, `True`, and `None` for `StrBox`, then `1`, `1.5`, and `True` for `NumberStrBox`.

```text
lax b'hi'                        StrBox(s='hi')
lax bytearray(b'hi')             StrBox(s='hi')
lax 1                            ERR s:string_type
lax 1.5                          ERR s:string_type
lax True                         ERR s:string_type
lax None                         ERR s:string_type
coerce_numbers_to_str 1          NumberStrBox(s='1')
coerce_numbers_to_str 1.5        NumberStrBox(s='1.5')
coerce_numbers_to_str True       ERR s:string_type
strict b'hi'                     ERR s:string_type
```

In lax mode `validate_str` decodes `bytes` and `bytearray` as UTF-8 and stringifies numbers only when `coerce_numbers_to_str` is set, and even then not an exact `bool` (`src/input/input_python.rs`, `validate_str`, the `'lax` block).
The `bool` exclusion is deliberate and was a bug fix: HISTORY.md v2.5.0 lists "Fix bug allowing validation of `bool` types with `coerce_numbers_to_str=True`" (pydantic-core#1017).

#### Trap 4: three places to say `strict`, one winner

```python
# simplified excerpt
class StrictConfigModel(BaseModel):
    model_config = ConfigDict(strict=True)
    a: int
    b: int = Field(strict=False)

StrictConfigModel.model_validate({"a": 1, "b": "2"})                    # case 1
StrictConfigModel.model_validate({"a": 1, "b": "2"}, strict=True)       # case 2
StrictConfigModel.model_validate({"a": "1", "b": "2"}, strict=False)    # case 3
```

```text
config strict, field lax                          StrictConfigModel(a=1, b=2)
config strict, a as str                           ERR a:int_type
call strict=True beats Field(strict=False)        ERR b:int_type
call strict=False beats ConfigDict(strict=True)   StrictConfigModel(a=1, b=2)
```

Config strictness is baked into each validator when the schema is built (`is_strict(schema, config)`, called from `src/validators/bool.rs`, `build`, and defined in `src/build_tools.rs` as `schema_or_config_same(schema, config, "strict")` defaulting to `false`), with the field-level value taking precedence over the config (docs/concepts/strict_mode.md, "As a configuration value").
A call-time flag is stored on the validation state and consulted at every leaf as `state.strict_or(self.strict)`, which is `self.extra.strict.unwrap_or(default)`, so a call-time value of either sign overrides the baked-in one (`src/validators/validation_state.rs`, `strict_or`).
`validate_python`, `model_validate`, and `model_validate_json` all accept the flag (docs/concepts/strict_mode.md, "As a validation parameter").

### Part B: defaults and default factories (traps 5 to 7)

All three live in `WithDefaultValidator` (pydantic-core 2.50.4 `src/validators/with_default.rs`).

#### Trap 5: a default is trusted

```python
# simplified excerpt
class UncheckedDefaults(BaseModel):
    x: Annotated[int, AfterValidator(_positive)] = -1
    y: int = "oops"          # the lab hides this behind an Any-typed constant for the type checkers

class CheckedDefaults(BaseModel):
    x: Annotated[int, AfterValidator(_positive)] = Field(default=-1, validate_default=True)
    y: int = Field(default="oops", validate_default=True)
```

```text
unchecked default        UncheckedDefaults(x=-1, y='oops')
unchecked fields_set     []
explicit x=-1            ERR x:value_error
validate_default=True    ERR x:value_error;y:int_parsing
```

`WithDefaultValidator` reads `validate_default` from the schema or config and defaults it to `false`; only when it is true does `default_value` run the default back through the field validator (`src/validators/with_default.rs`, `build` and `default_value`).
The same default is a valid input to the validator when passed explicitly, which is why `x=-1` fails the `_positive` check only when the key is present.
A defaulted field is not in `model_fields_set`, so `exclude_unset` drops it on dump.

#### Trap 6: the copy rule is "unhashable", not "mutable"

```python
# simplified excerpt
class Handle:                       # default identity hash
    def __init__(self) -> None:
        self.calls: list[str] = []

@dataclass(frozen=True)
class FrozenSettings: retries: int = 3

@dataclass
class MutableSettings: retries: list[int] = field(default_factory=list)   # eq=True sets __hash__ to None

class DefaultHolder(BaseModel):
    model_config = ConfigDict(arbitrary_types_allowed=True)
    items: list[int] = []
    handle: Handle = Handle()
    frozen: FrozenSettings = FrozenSettings()
    mutable: MutableSettings = MutableSettings()
    fresh: list[int] = Field(default_factory=list)

a, b = DefaultHolder(), DefaultHolder()      # is a.<field> b.<field> ?
```

```text
list literal shared          False
plain object shared          True
frozen dataclass shared      True
eq dataclass shared          False
default_factory shared       False
```

At schema build, `copy_default` is set to `default_obj.bind(py).hash().is_err()`; when it is set, every instance gets `copy.deepcopy(default)` (`src/validators/with_default.rs`, `build` and `default_value`).
A `list`, `dict`, or `eq=True` dataclass is unhashable, so it is copied; an object with the default identity hash is hashable, so it is shared by every instance and every request (docs/concepts/fields.md, "Mutable default values", says the same: "In the event that the default value is not hashable").
The consequence is a cross-request state leak, which the lab proves by appending to one instance's `Handle` and reading it from another.
A `default_factory` is called per instance and is never copied.

#### Trap 7: the factory fires for an absent key only, and it can read data

```python
# simplified excerpt
class FactoryStr(BaseModel):
    s: str = Field(default_factory=lambda: "generated")

class FactoryOptional(BaseModel):
    s: str | None = Field(default_factory=lambda: "generated")

class FactoryFromData(BaseModel):
    a: int
    b: int = Field(default_factory=lambda data: data["a"] * 2)
```

```text
absent key                      FactoryStr(s='generated')
explicit None into str          ERR s:string_type
explicit None into str | None   FactoryOptional(s=None)
factory fields_set              []
factory reads data              FactoryFromData(a=3, b=6)
factory after failed field      ERR a:int_parsing;b:default_factory_not_called
```

An explicit `None` is a value and is validated against the field type; only a missing key reaches the factory, because the model-fields validator calls `default_value` directly when the key is absent (`src/validators/model_fields.rs`, `validate_field`), while a present value goes through `WithDefaultValidator::validate`, which uses the default only for the `PydanticUndefined` sentinel or a `PydanticUseDefault` signal (`src/validators/with_default.rs`, `validate`).
A factory that accepts one positional argument receives the dict of fields validated so far (`DefaultType::DefaultFactory(_, takes_data)`); if any earlier field already failed, pydantic-core refuses to call it and reports `default_factory_not_called` (`default_value`, the `state.has_field_error` check).
The feature was added in 2.10.0 (HISTORY.md v2.10.0, "Support default factories taking validated data as an argument", #10678).

### Part C: validators (traps 8 to 10)

#### Trap 8: the full validator stack order

```python
# simplified excerpt
class ValidatorStack(BaseModel):
    name: Annotated[
        str,
        AfterValidator(mark("annot-after-1")),
        AfterValidator(mark("annot-after-2")),
        BeforeValidator(mark("annot-before-1")),
        BeforeValidator(mark("annot-before-2")),
        WrapValidator(wrap),
    ]
    # plus @field_validator("name", mode="before") deco_before_1, deco_before_2
    # and  @field_validator("name", mode="after")  deco_after_1,  deco_after_2, in that source order
```

```text
field trace  deco-before-2 > deco-before-1 > wrap-in > annot-before-2 > annot-before-1
             > annot-after-1 > annot-after-2 > wrap-out > deco-after-1 > deco-after-2
model trace  model-before > field-after > model-after
```

In the `Annotated` form, before and wrap validators run right to left and after validators run left to right (docs/concepts/validators.md, "Ordering of validators").
Decorator validators are converted to the same classes and appended after the existing metadata (`pydantic/_internal/_generate_schema.py`, `_common_field_schema`: `annotations + validators_from_decorators`), so they wrap everything written in `Annotated`: decorator before validators run first, decorator after validators run last.
A model `before` validator sees the raw input, then fields validate, then the model `after` validator sees the finished instance.

#### Trap 9: what a validator may raise, and where a wrap sits

```python
# simplified excerpt
def raise_by_value(value: int) -> int:
    if value == 1: raise ValueError("plain ValueError")
    if value == 2: raise AssertionError("plain assert")
    if value == 3: raise PydanticCustomError("too_noisy", "{value} is too noisy", {"value": value})
    if value == 4: raise TypeError("a bug in the validator")
    if value == 5: raise KeyError("a bug in the validator")
    return value

class WrapOutsideAfter(BaseModel):
    v: Annotated[int, AfterValidator(double), WrapValidator(swallow)]

class WrapInsideAfter(BaseModel):
    v: Annotated[int, WrapValidator(swallow), AfterValidator(double)]
```

```text
after validator input 1          ERR v:value_error
after validator input 2          ERR v:assertion_error
after validator input 3          ERR v:too_noisy
after validator input 4          RAISED TypeError
after validator input 5          RAISED KeyError
after validator input 6          RaiseContract(v=6)
wrap outside after, bad input    WrapOutsideAfter(v=-1)
wrap outside after, good input   WrapOutsideAfter(v=10)
wrap inside after, bad input     WrapInsideAfter(v=-2)
```

`convert_err` turns a `ValueError` (including `PydanticCustomError`, `PydanticKnownError`, and a nested `ValidationError`, which are `ValueError` subclasses), an `AssertionError`, `PydanticOmit`, and `PydanticUseDefault` into validation outcomes; every other exception becomes `ValError::InternalErr` and propagates unchanged (pydantic-core 2.50.4 `src/validators/function.rs`, `convert_err`).
The last two rows are the position lesson: a wrap placed after the `AfterValidator` in the list is applied last and so sits outside it; its fallback `-1` skips `double`.
Reverse the order and `double` receives the fallback, producing `-2`.

#### Trap 10: `info.data` is a progress report

```python
# simplified excerpt
class ScopeProbe(BaseModel):
    a: int
    b: int
    c: int

    @field_validator("b", "c")
    @classmethod
    def spy(cls, value: int, info: ValidationInfo) -> int: ...   # records info.field_name and info.data

    @model_validator(mode="after")
    def model_spy(self, info: ValidationInfo) -> "ScopeProbe": ...   # records info.data
```

```text
input order c,b,a   ScopeProbe | b saw [('a', 1)]; c saw [('a', 1), ('b', 2)]; model saw None
a invalid           ERR a:int_parsing | b saw []; c saw [('b', 2)]
a missing           ERR a:missing | b saw []; c saw [('b', 2)]
```

Fields validate in declaration order, not input order, and `info.data` holds only the ones that already succeeded; a failed or missing earlier field is simply absent, so `info.data["a"]` raises `KeyError` inside `b`'s validator and surfaces as a 500 (trap 9).
The dict is the `data` slot of the validation state (`src/validators/validation_state.rs`, `data`), and it is `None` for model validators (docs/concepts/validators.md, "The data property is None for model validators").
The lab passes its trace list through `context=` rather than a class attribute, so repeated runs and parallel tests cannot see each other.

### Part D: union dispatch (traps 11 to 13)

`UnionValidator::validate_smart` and `validate_left_to_right` are in `pydantic-core/src/validators/union.rs`.

#### Trap 11: smart mode versus `left_to_right`

```python
# simplified excerpt
class SmartIntStr(BaseModel):
    u: int | str

class LeftToRightIntStr(BaseModel):
    u: int | str = Field(union_mode="left_to_right")
```

```text
smart int|str '10'               SmartIntStr(u='10')
smart int|str 10                 SmartIntStr(u=10)
smart int|str True               SmartIntStr(u=1)
smart int|str 1.0                SmartIntStr(u=1)
smart int|str 'abc'              SmartIntStr(u='abc')
left_to_right int|str '10'       LeftToRightIntStr(u=10)
left_to_right int|str True       LeftToRightIntStr(u=1)
left_to_right int|str 1.0        LeftToRightIntStr(u=1)
smart int|str 1.5 (all fail)     ERR u.int:int_from_float;u.str:string_type
```

`validate_left_to_right` returns the first member that succeeds and accumulates line errors otherwise.
`validate_smart` runs every member with the exactness reset to `Exact`, returns immediately only when a member matches `Exact` with no fields-set count, and otherwise keeps the best candidate: a higher fields-set count wins, and on a tie a strictly higher `Exactness` wins, so the leftmost of equal candidates stays (`union.rs`, `validate_smart`: `(Some(cur), Some(new)) if cur != new => cur < new`, else `*cur_exactness < new_exactness`).
`"10"` is an exact `str`, so it stops at the `str` member even though `int` would accept it; `True` is only a lax `int` and no `str`, so the result is `1`, a `bool` silently becoming an `int`.
Errors carry the member label in `loc` (`u.int`, `u.str`) because `into_val_error` calls `with_outer_location`.

#### Trap 12: exactness ties and field counts

```python
# simplified excerpt
class FloatInt(BaseModel):   u: float | int
class BoolInt(BaseModel):    u: bool | int
class IntBool(BaseModel):    u: int | bool
class OneField(BaseModel):   x: int
class TwoFields(BaseModel):  x: int; y: int = 0
class OneOrTwo(BaseModel):   m: OneField | TwoFields
class TwoOrOne(BaseModel):   m: TwoFields | OneField
```

```text
float|int 1                FloatInt(u=1)
float|int 1.5              FloatInt(u=1.5)
float|int '10'             FloatInt(u=10.0)
float|int True             FloatInt(u=1.0)
bool|int True              BoolInt(u=True)
bool|int 1                 BoolInt(u=1)
bool|int '1'               BoolInt(u=True)
bool|int 1.0               BoolInt(u=True)
int|bool '1'               IntBool(u=1)
A|B models, 2 keys         OneOrTwo(m=TwoFields(x=1, y=2))
A|B models, 1 key          OneOrTwo(m=OneField(x=1))
B|A models, 1 key          TwoOrOne(m=TwoFields(x=1, y=0))
```

The score per leaf comes from the input code: an `int` input is `Exact` for `int` and only `Strict` for `float` (`validate_float` builds `ValidationMatch::new(..., Exactness::Strict)` for non-float numbers), so `1` picks `int` even though `float` is first; a `str` is `Lax` for both `float` and `int`, so the tie goes left and `"10"` becomes `10.0`; `True` is `Lax` for every numeric leaf and `Exact` only for `bool` (`src/input/input_python.rs`, `validate_bool`, `validate_int`, `validate_float`).
For models the first criterion is the number of valid fields set, which bubbles up from `model_fields.rs` (`fields_set_count += 1` per field present in the input) through `state.add_fields_set`, so the two-key payload prefers `TwoFields`; with equal counts and equal exactness (a dict makes a model `Strict` via `floor_exactness(Exactness::Strict)` in `model.rs`), the left member wins, so member order decides the one-key case.
For dict input a model member always reports a fields-set count (`model_fields.rs` calls `add_fields_set` after the fields), so it can never take the early return and a union of models evaluates every member on every request; this is the cost a discriminated union removes.
A model instance passed as input skips that path and matches `Exact` with no count (`model.rs`, the instance branch), so it returns immediately.
The docs describe the same algorithm and note that the fields-set metric arrived in 2.8.0 (docs/concepts/unions.md, "Smart Mode Algorithm").

#### Trap 13: the discriminator is the field name, the tag is read through the alias

```python
# simplified excerpt
class CatChoice(BaseModel):
    kind: Literal["cat"] = Field(alias="type")
    meow: str

class DogChoice(BaseModel):
    kind: Literal["dog"] = Field(alias="type")
    bark: str

class PetOwner(BaseModel):
    pet: CatChoice | DogChoice = Field(discriminator="kind")     # Field(discriminator="type") raises
```

```text
discriminator='type' (the alias)   PydanticUserError discriminator-no-field
tag by alias                       PetOwner(pet=CatChoice(kind='cat', meow='purr'))
tag by name only                   ERR pet.cat.type:missing
tag missing                        ERR pet:union_tag_not_found
tag unknown                        ERR pet:union_tag_invalid
right tag, wrong body              ERR pet.cat.meow:missing
no discriminator, wrong body       ERR pet.CatChoice.meow:missing;pet.DogChoice.type:literal_error
```

The `discriminator` argument "must be the python name of the field, and not the field's alias" (`pydantic/_internal/_discriminated_union.py`, `_ApplyInferredDiscriminator.__init__` comment), and passing the alias raises `PydanticUserError` with code `discriminator-no-field`.
At validation time the tagged union reads the tag from lookup paths for both the name and the alias (the error text says `'kind' | 'type'`), then dispatches to one member, so errors are reported under `pet.cat` and not under every member (pydantic-core 2.50.4 `src/validators/union.rs`, `TaggedUnionValidator::validate` and `find_call_validator`).
The `tag by name only` row is the subtle one: the tag is found under `kind`, the `cat` member is chosen, and then the member itself demands its alias `type`, because `populate_by_name` is off.
The untagged version reports every member's failure, which is the noisy 422 body that discriminated unions exist to prevent.
See [[Discriminated-Unions-Tag-and-Callable-Discriminator-Dispatch]] for the callable form.

### Part E: serialization and mutation (traps 14 to 16)

#### Trap 14: serialization uses the declared type

```python
# simplified excerpt
class BaseEvent(BaseModel):
    name: str

class ClickEvent(BaseEvent):
    element_id: str

class SlicedContainer(BaseModel):
    event: BaseEvent

click = ClickEvent(name="open", element_id="btn-7")
sliced = SlicedContainer(event=click)
```

```text
runtime type kept                                       ClickEvent
model_dump                                              {'event': {'name': 'open'}}
model_dump_json                                         {"event":{"name":"open"}}
model_dump(serialize_as_any=True)                       {'event': {'name': 'open', 'element_id': 'btn-7'}}
SerializeAsAny field                                    {'event': {'name': 'open', 'element_id': 'btn-7'}}
SerializeAsAny, flag False                              {'event': {'name': 'open', 'element_id': 'btn-7'}}
polymorphic_serialization on the base model             {'event': {'name': 'open', 'element_id': 'btn-7'}}
model_dump(polymorphic_serialization=True)              {'event': {'name': 'open', 'element_id': 'btn-7'}}
wrong type at dump                                      {'x': 'not-an-int'} warnings=1
```

Validation kept the `ClickEvent` instance, but the serializer was compiled from the annotation `BaseEvent`, so only the fields declared on the annotation are emitted (docs/concepts/serialization.md, "Subclasses of model-like types").
`SerializeAsAny[BaseEvent]` swaps the serializer for an `any` serializer, and the annotation wins over a runtime `serialize_as_any=False` (`pydantic/functional_serializers.py`, `SerializeAsAny.__get_pydantic_core_schema__`; measured row 6).
`serialize_as_any` was added as a runtime flag in 2.7.0 (HISTORY.md v2.7.0), and 2.13 added `polymorphic_serialization` as "a better alternative", set on the class that should be polymorphic (the base), not on the container (docs/concepts/serialization.md, "Polymorphic serialization").
The last row is the opposite failure: a value of the wrong type reaches the serializer (here through `model_construct`), which emits it anyway and a `UserWarning` instead of raising.
Slicing is a feature in an API: FastAPI's `response_model=BaseEvent` hides `element_id`, which the lab proves over in-process ASGI (see Worked example); see [[Custom-Serialization-Field-Model-and-Wrap-Serializers]].

#### Trap 15: five ways to hold an invalid model

```python
# simplified excerpt
class UncheckedUser(BaseModel):
    age: int

class CheckedUser(BaseModel):
    model_config = ConfigDict(validate_assignment=True)
    age: int                                    # plus a model after-validator that counts its runs

class PlainInner(BaseModel):          n: int
class RevalidatingInner(BaseModel):   model_config = ConfigDict(revalidate_instances="always"); n: int
class RevalidatingOuter(BaseModel):   model_config = ConfigDict(revalidate_instances="always"); inner: PlainInner
```

```text
plain assignment                                 UncheckedUser(age='not-an-int')
validate_assignment good                         CheckedUser(age=5)
validate_assignment runs model after-validator   2
validate_assignment bad                          ERR age:int_parsing
model_construct                                  UncheckedUser(age='z')
model_copy(update=)                              UncheckedUser(age='zz')
nested instance kept as is                       True
outer revalidate_instances                       RevalidatingOuter(inner=PlainInner(n='bad'))
inner revalidate_instances                       ERR inner.n:int_parsing
```

`BaseModel.__setattr__` selects a handler once per name; with `validate_assignment` it calls `__pydantic_validator__.validate_assignment`, otherwise it stores the value (`pydantic/main.py`, `_setattr_handler` and `_SIMPLE_SETATTR_HANDLERS`).
`validate_assignment` re-runs the model-level validators too: the after-validator ran at construction and again on the assignment (count `2`).
`model_construct` and `model_copy(update=)` skip validation by design (`pydantic/main.py`, `model_construct`, `model_copy`).
An instance passed as a field value is accepted as is, because `revalidate_instances` defaults to `never`, and the setting is read from the class that owns the instance, not from the outer model (pydantic-core 2.50.4 `src/validators/model.rs`, `Revalidate::should_revalidate`): `RevalidatingOuter` did nothing, and `RevalidatingInner` caught it.

#### Trap 16: what a dump contains depends on `mode`, `by_alias`, and three `exclude_*` flags

```python
# simplified excerpt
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

receipt = Receipt(total=Decimal("1.10"), raw=b"hi", day=date(2026, 11, 1), by_code={7: "x"}, ratio=float("inf"))
prefs = Prefs(limit=5)       # limit is set explicitly, to the default value
```

```text
python mode                  {'total': Decimal('1.10'), 'raw': b'hi', 'day': datetime.date(2026, 11, 1), 'by_code': {7: 'x'}, 'ratio': inf}
mode=json                    {'total': '1.10', 'raw': 'hi', 'day': '2026-11-01', 'by_code': {'7': 'x'}, 'ratio': inf}
model_dump_json              {"total":"1.10","raw":"hi","day":"2026-11-01","by_code":{"7":"x"},"ratio":null}
by_alias default             {'user_id': 1}
by_alias=True                {'userId': 1}
serialize_by_alias config    {'userId': 1}
all fields                   {'note': None, 'limit': 5}
exclude_unset                {'limit': 5}
exclude_defaults             {}
exclude_none                 {'limit': 5}
```

`model_dump()` stays in Python mode and keeps `Decimal`, `bytes`, `date`, and `int` dict keys as they are.
`mode="json"` converts to JSON-compatible Python values, so `Decimal` and `date` become strings and the `int` key `7` becomes `'7'`, but a non-finite float is not converted: the dict still holds `inf`, and only `model_dump_json` writes `null`, because `ser_json_inf_nan` defaults to `'null'` (`pydantic/config.py`, `ConfigDict.ser_json_inf_nan`, with the values `'null'`, `'constants'`, and `'strings'`; measured above).
A dict built with `mode="json"` is therefore not guaranteed to survive `json.dumps(..., allow_nan=False)`, while the output of `model_dump_json` always does.
`by_alias` is `False` by default for `model_dump`, so a model with an alias dumps under the Python field name unless you pass `by_alias=True` or set `serialize_by_alias` in the config, which was introduced in 2.11 (`pydantic/config.py`, `ConfigDict.serialize_by_alias`: "In v2.11, `serialize_by_alias` was introduced").
FastAPI's `response_model_by_alias` parameter defaults to `True` (FastAPI 0.162.0 `fastapi/routing.py`, `get_request_handler`), so the same model dumps as `userId` in a response and as `user_id` in a bare `model_dump()`.
The three exclusion flags measure different things: `exclude_unset` drops fields that were never passed (here `note`, but not `limit`, which was passed explicitly even though its value equals the default), `exclude_defaults` drops every field whose value equals its default (so `{}`), and `exclude_none` drops values that are `None` regardless of how they got there.
`exclude_unset` is the flag that reads `model_fields_set`, so a field filled by a default or a default factory is "unset" (traps 5 and 7), which is why partial-update handlers use it.

## Numbers and limits

| Quantity | Value | Source |
|---|---|---|
| Exactness levels, ordered | `Lax` < `Strict` < `Exact` (three) | pydantic-core 2.50.4 `src/validators/validation_state.rs`, `Exactness` |
| Smart union early return | only on `Exact` with no fields-set count | pydantic-core 2.50.4 `src/validators/union.rs`, `validate_smart` |
| Smart union members evaluated for dict input to a union of models | all of them, every call | same function; models report a fields-set count, so no early return |
| Lax `bool` true tokens | `1, t, y, on, yes, true`, case-insensitive | pydantic-core 2.50.4 `src/input/shared.rs`, `str_as_bool` |
| Lax `bool` false tokens | `0, f, n, no, off, false`, case-insensitive | same |
| Integral float to `int` range | strictly inside `i64::MIN` and `i64::MAX` | pydantic-core 2.50.4 `src/input/shared.rs`, `float_as_int` |
| `2.0**70` as `int` | `int_parsing_size` | measured, CPython 3.14.6, macOS (Darwin 27.3.0), `uv run --frozen pytest ...` row `lax 1.1805916207174113e+21` |
| Max digits of an integer string | 4300 accepted, 4301 rejected: `int_parsing_size` (Python input) and `json_invalid` (JSON number) | measured by `test_int_digit_limit_is_4300_for_strings_and_json_numbers`; the bound is a literal `4300` in jiter, not a named constant (jiter 0.18.0 `crates/jiter/src/number_decoder.rs`, `NumberInt::parse` and `NumberAny::decode`), and pydantic-core's `str_as_int` doc comment says "max length of the input is 4300 which is checked by jiter" (pydantic-core 2.50.4 `src/input/shared.rs`, `str_as_int`) |
| Trap suite | 16 traps, 25 tests, 0.33 s (one run, wall time includes collection) | measured 2026-11: `uv run --frozen pytest <test file> -q`, CPython 3.14.6, pytest 9.2.0, macOS 27.3 arm64 (Darwin 27.3.0) |
| CPython default integer-string digit limit | 4300 digits, lowest configurable 640 | docs.python.org, "Integer string conversion length limitation" (`sys.int_info.default_max_str_digits`, `str_digits_check_threshold`); the CVE behind it is CVE-2020-10735 (NVD, published 2022-09-09) |
| `ser_json_inf_nan` default | `'null'` (JSON text gets `null` for `inf` and `nan`) | `pydantic/config.py`, `ConfigDict.ser_json_inf_nan`; measured, trap 16 |
| Smart union rewritten | 2.5.0 (2023-11-13); improved 2.8.0 (2024-07-01); fields-set metric 2.8.0 | HISTORY.md v2.5.0, v2.8.0; docs/concepts/unions.md |
| `serialize_as_any` runtime flag | 2.7.0 (2024-04-11) | HISTORY.md v2.7.0 |
| Default factories taking validated data | 2.10.0 (2024-11-20) | HISTORY.md v2.10.0 |
| `polymorphic_serialization` | 2.13 (first beta 2026-02-23) | HISTORY.md v2.13.0b1; docs/concepts/serialization.md |

## Portability

| Leg | Result | Basis |
|---|---|---|
| CPython 3.14.6, pydantic 2.14.3, pydantic-core 2.50.4, macOS arm64 (Darwin 27.3.0) | all 25 tests pass | ran (`uv run --frozen pytest`) |
| CPython 3.12.16, 3.13.18, 3.15.2, 3.15.2t (free-threaded) | not run | the lab matrix is paused by the author's instruction of 2026-11-11; no claim is made |
| Debian Trixie and Alpine musl containers | not run | same instruction; the rules are Rust and Python-level, but this is untested here |
| pydantic older than 2.8.0 | smart-union results can differ; `union_mode="left_to_right"` and discriminated unions do not depend on the scoring | HISTORY.md v2.5.0 and v2.8.0 (a "Breaking Change" entry in 2.8.0); not run |
| pydantic older than 2.10.0 | `default_factory` cannot take `data` | HISTORY.md v2.10.0; not run |
| pydantic older than 2.13 | `polymorphic_serialization` does not exist; use `SerializeAsAny` or `serialize_as_any` | HISTORY.md v2.13.0b1; not run |
| Uvicorn, Hypercorn, Granian | not applicable: validation and serialization run in-process inside the framework, below the server | the two HTTP tests use `httpx.ASGITransport`, no server and no socket |
| HTTP/1.1, HTTP/2, HTTP/3 | not applicable: the drills never touch the transport | same |

## Worked example

The implementation is [implementation](../labs/src/api_labs/f25_interview_drills_and_design_reviews/pydantic_traps.py) and the test is [test](../labs/tests/f25_interview_drills_and_design_reviews/test_predict_the_output_pydantic_v2_coercion_validators_and_serialization_edge_cases.py).
Every `trap_NN_*` function returns an ordered `dict[str, str]` of case label to verdict, and every table in the test file is pinned as a literal, so any behavior change, in the library or in the lab, fails a named test.

The verdict helper turns a result or a `ValidationError` into one comparable string (simplified excerpt):

```python
def verdict(call: Callable[[], object]) -> str:
    """Return `repr(result)`, or `ERR loc:type;...` when validation raises."""
    try:
        return repr(call())
    except ValidationError as exc:
        return "ERR " + ";".join(
            ".".join(str(part) for part in err["loc"]) + ":" + err["type"] for err in exc.errors()
        )
```

The test file pins each table and adds consequence tests (simplified excerpt):

```python
@pytest.mark.unit
def test_trap_06_mutable_default_copy_rule() -> None:
    assert list(t.trap_06_mutable_default_copy_rule().items()) == list(EXPECTED_06.items())

@pytest.mark.unit
def test_shared_hashable_default_leaks_state_between_instances() -> None:
    first, second = t.DefaultHolder(), t.DefaultHolder()
    first.handle.calls.append("request-1")
    assert second.handle.calls == ["request-1"]
```

Two traps are also proven as HTTP contracts through an in-process FastAPI app (simplified excerpt of `build_app`):

```python
def build_app() -> FastAPI:
    app = FastAPI()

    @app.get("/event", response_model=BaseEvent)
    async def event() -> ClickEvent:
        return ClickEvent(name="open", element_id="internal-btn-7")

    @app.post("/checked")
    async def checked(body: RaiseContract) -> dict[str, int]:
        return {"v": body.v}

    return app
```

`GET /event` returns `{"name": "open"}`; `POST /checked` with `{"v": 1}` returns `422` with `type` `value_error` and `loc` `["body", "v"]`, with `{"v": 4}` returns `500`, and with `{"v": 6}` returns `{"v": 6}`.
FastAPI 0.162.0 maps `RequestValidationError` to `422` in `fastapi/exception_handlers.py` (`request_validation_exception_handler`) and validates then serializes the response through the `response_model` field in `fastapi/routing.py` (`serialize_response`), which is why slicing applies; the `500` is the unhandled `TypeError`.

Command, run from `labs/` on CPython 3.14.6 (pytest 9.2.0, `uv run --frozen`), macOS Darwin 27.3.0:

```text
$ uv run --frozen pytest tests/f25_interview_drills_and_design_reviews/test_predict_the_output_pydantic_v2_coercion_validators_and_serialization_edge_cases.py -q
.........................                                                [100%]
25 passed in 0.33s
```

`ruff format --check`, `ruff check`, `mypy`, and `pyright` (strict, via `uv run --frozen`) each ran once on the two files of this note (`pydantic_traps.py` and its test) and passed: "2 files already formatted", "All checks passed!", "no issues found in 2 source files", and "0 errors, 0 warnings, 0 informations".
They were not run on the whole `src` and `tests` trees, where other notes' files are outside this note's scope.
The multi-version matrix, mutation tests, and coverage were not run, by instruction.

## Pitfalls

> [!warning] Hashable mutable defaults are shared
> Trigger: a default such as a plain object, a `frozen` dataclass holding a list, or any instance with the default identity hash.
> Symptom: state written while serving one request appears in the next, because `hash(default)` succeeded and no deep copy was made (trap 6).
> Fix: use `default_factory` for any mutable default; keep list and dict literals only because they happen to be unhashable.

> [!warning] A validator bug is a 500, not a 422
> Trigger: a `field_validator` that raises `TypeError`, `KeyError`, or `AttributeError`, for example `info.data["a"]` when `a` failed validation (traps 9 and 10).
> Symptom: the exception passes through `convert_err` as an internal error and FastAPI answers `500 Internal Server Error`, while a `ValueError` is a clean `422`.
> Fix: raise `ValueError` or `PydanticCustomError` for input problems, and read earlier fields with `info.data.get(...)` and a branch.

> [!warning] Smart unions are a moving target
> Trigger: relying on which member of `int | str` or `float | int` wins for a lax input such as `"10"`, `True`, or `1.0`.
> Symptom: a `bool` turns into `1`, a numeric string stays a string, or the result changes after an upgrade; the 2.8.0 notes list a "Breaking Change: Improve `smart` union matching logic" (HISTORY.md v2.8.0) and the docs reserve the right to tweak the algorithm (docs/concepts/unions.md).
> Fix: use a discriminated union for models, `union_mode="left_to_right"` with a deliberate order, or `strict=True` on the field.

> [!warning] Subclass fields vanish on dump
> Trigger: a field annotated with a base model that holds a subclass instance (trap 14).
> Symptom: the response or the stored JSON silently lacks `element_id`; the opposite surprise is a `response_model` that you expected to leak the subclass but, correctly, does not.
> Fix: decide per field: annotate with the union of subclasses behind a discriminator, set `polymorphic_serialization` on the base (2.13 and later), or use `SerializeAsAny`; keep slicing where it is the redaction you want.

> [!warning] The validator exists, the data bypassed it
> Trigger: `model_construct`, `model_copy(update=...)`, plain attribute assignment, or a nested instance built earlier (trap 15).
> Symptom: `UncheckedUser(age='not-an-int')` exists, and later serialization warns or emits the bad value.
> Fix: turn on `validate_assignment` for mutable models, set `revalidate_instances` on the nested class that you do not trust, and treat `model_construct` as an internal-only API.

> [!warning] A default that would fail validation is accepted
> Trigger: `x: int = "oops"` or a sentinel default that violates a validator (trap 5).
> Symptom: the model builds, `model_fields_set` is empty, and the invalid value flows into the database or the response.
> Fix: `validate_default=True` where the default is data, and a test that instantiates every model with no arguments.

> [!warning] Dumps differ by call, by mode, and by alias
> Trigger: logging with `model_dump()`, returning through FastAPI, and storing with `model_dump(mode="json")` or `model_dump_json()` for the same model (trap 16).
> Symptom: the key is `user_id` in one place and `userId` in another (FastAPI's `response_model_by_alias` defaults to `True`), `Decimal` and `date` are strings only in JSON mode, `inf` is `null` in the JSON text but still `inf` in the `mode="json"` dict, and a PATCH that sent `limit=5` keeps `limit` under `exclude_unset` but loses it under `exclude_defaults`.
> Fix: pick one dump call per boundary, set `serialize_by_alias` in the config when the wire name is the contract, use `model_dump_json` or `TypeAdapter.dump_json` for bytes that leave the process, and use `exclude_unset` for partial updates and `exclude_defaults` only for compaction.

> [!warning] Oversized integer strings are an availability bug
> Trigger: an `int` field fed a string of thousands of digits, or a JSON number of that length.
> Symptom: CPython before the limit spent quadratic time in `int(text)`: NVD describes about 50 ms for 100,000 digits and 5 s for 1,000,000 digits (CVE-2020-10735, "The highest threat from this vulnerability is to system availability").
> The current behavior is a clean `int_parsing_size` (Python input) or `json_invalid` (JSON number) at 4301 digits, measured in the lab.
> Fix: keep the default limit (`sys.int_info.default_max_str_digits` is 4300 per the CPython docs), and enforce body size and field length upstream, because 4300 digits is still far more than any real identifier.

## Security and robustness

- Contract drift: OpenAPI generated from `b: bool` advertises `boolean`, but the runtime accepts `1`, `"yes"`, and `"on"` in lax mode.
  A gateway that validates against the spec and an app that coerces therefore see different inputs.
  Use `strict=True` on externally exposed models, or document the lax set.
- Assertions as validation: `assert v > 0` inside a `field_validator` becomes an `assertion_error` on CPython 3.14.6 (trap 9).
  The language reference says the code generator "emits no code for an assert statement when optimization is requested" (docs.python.org, "The assert statement"), which is the mechanism behind the next measurement.
  Under `python -O` the `assert` is compiled out: measured here (2026-11, `uv run --frozen python` versus `uv run --frozen python -O`, CPython 3.14.6, macOS 27.3 arm64) with a `field_validator` holding `assert v > 0`, the normal run rejected `v=-5` with `assertion_error` and `python -O` returned `v=-5`.
  Raise `ValueError` for any check that guards data.
- Type confusion at the union boundary: `int | str` converts `True` to `1` (trap 11).
  A flag that feeds an authorization decision, such as `is_admin: bool | int`, deserves `strict=True` or a `Literal`.
- Resource bounds: integer strings above 4300 digits are rejected (measured), but nothing else bounds payload size in this layer.
  Cap body size and collection length upstream; the request size limit belongs to the server and gateway, see [[What-Happens-When-a-Client-Calls-Your-FastAPI-Endpoint-End-to-End]].
- Information exposure on error: `ValidationError.errors()` includes the input value, and FastAPI's `422` body echoes it (measured in the lab app: `"input":1` in the `detail` entry).
  Do not put secrets in fields that can fail validation, and set `hide_input_in_errors=True` in the model config for sensitive models (the option is declared in `pydantic/config.py`; this lab does not exercise it).
- OWASP API Security Top 10 (2023) mapping:
  API3:2023 Broken Object Property Level Authorization is the risk behind sliced and unsliced dumps: OWASP says APIs "tend to expose endpoints that return all object's properties", so an `element_id`-style field that appears or vanishes by subclass (trap 14) or by `SerializeAsAny` is an authorization decision, and `response_model` is the redaction layer.
  API4:2023 Unrestricted Resource Consumption covers the digit limit above and the union cost in trap 12, where a union of models validates every member on every request.
  API8:2023 Security Misconfiguration covers a lax-by-default model on a strict contract, and `validate_default` left off for default values that are data.
- Library CVE history: Pydantic itself shipped a regular expression denial of service in email validation, CVE-2024-3772 (GHSA-mr82-8j83-vxmv, published 2024-04-15), affecting `>= 2.0.0, < 2.4.0` and `< 1.10.13`.
  This is a reason to pin and patch, and to treat the validation layer as an attack surface and not only as a filter.
- Defense in depth: validate at the edge with strict models, re-validate on assignment for long-lived objects, and keep serialization models (`response_model`) distinct from persistence models so that slicing is a redaction you chose.

## The principal's view

The decision is how much of Pydantic's convenience to accept in a public contract.
Lax mode is the right default for form-like and query inputs where the transport only carries strings, and the wrong default for JSON bodies where the client chose a type and the schema already said `integer`.
A staff-plus engineer sets a house policy: `ConfigDict(strict=True)` on request bodies, an explicit lax `Annotated` type where a string is a legitimate wire form, `default_factory` for every mutable default, `validate_default=True` for defaults that are data, and discriminated unions for every polymorphic payload.
The organizational cost is friction with clients that sent `"1"` for years; the mitigation is a compatibility window with lax parsing behind a flag and metrics on how often the lax path is taken.
The downside of strict models is real: partner payloads with numeric strings fail, and strict mode does not make a smart union deterministic, only a discriminator does.
Choose a different tool when validation cost dominates (see [[Pydantic-v2-Performance-Engineering-vs-MsgSpec-and-ORJSON]]) or when the schema is owned elsewhere (Protobuf, see the gRPC folder), in which case generate types instead of hand-writing coercion rules.

## Interview questions

> [!question] L5: What does `BoolBox.model_validate({"b": "2"})` do, and what about `{"b": 2}`?
>
> > [!success]- Answer
> > Both raise `ValidationError` with the error type `bool_parsing`.
> > Lax `bool` accepts only the closed set `0, f, n, no, off, false` and `1, t, y, on, yes, true` for strings, and only `0` or `1` for integers.
> > It is not Python truthiness, so `2` and `"2"` fail while `"yes"` and `1.0` pass.
> >
> > Follow-up: what changes with `strict=True`, and why does `0.5` give `bool_type` instead of `bool_parsing`?

> [!question] L5: A model has `items: list[int] = []`; when two requests create two instances, does appending to one leak into the other?
>
> > [!success]- Answer
> > No, because a `list` is unhashable and pydantic-core deep-copies unhashable defaults per instance.
> > The rule is "unhashable", not "mutable": a plain object or a `frozen` dataclass default is hashable and is shared.
> > Use `default_factory` so the intent is explicit.
> >
> > Follow-up: how would you find shared hashable defaults across a codebase?

> [!question] L5: Which order do two `@field_validator("x", mode="before")` decorators run in?
>
> > [!success]- Answer
> > The one defined last runs first, because before validators run in reverse order of definition.
> > After validators run in definition order.
> > Decorator validators sit outside any `Annotated` validators on the same field, so decorator before validators run before `Annotated` before validators.
> >
> > Follow-up: where does a `WrapValidator` listed at the end of an `Annotated` chain run?

> [!question] L6: Predict the output: `class M(BaseModel): u: int | str`, then `M(u=True)`, `M(u="10")`, and `M(u=1.0)`.
>
> > [!success]- Answer
> > `M(u=True)` gives `u=1`, `M(u="10")` gives `u='10'`, and `M(u=1.0)` gives `u=1`.
> > A `bool` is only a lax `int` and not a `str`, so smart mode takes the `int` and the `bool` is lost.
> > `"10"` is an exact `str`, which returns immediately, and `1.0` is a lax `int` because `str` rejects it.
> > With `union_mode="left_to_right"`, `"10"` would become `10`.
> >
> > Follow-up: how does the answer change for `bool | int` with `"1"`, and with the members swapped?

> [!question] L6: Debug this API: why does `POST /checked` return `422` for `{"v": 1}` but `500` for `{"v": 4}` when a validator raises on both?
>
> > [!success]- Answer
> > The validator raises `ValueError` for `1` and `TypeError` for `4`.
> > pydantic-core converts `ValueError`, `AssertionError`, `PydanticCustomError`, and `PydanticKnownError` into validation errors, which FastAPI maps to `422`.
> > A `TypeError` is an internal error that propagates, so the server returns `500 Internal Server Error`.
> > The fix is to find the real bug that raises `TypeError` (often `info.data["x"]` on a field that failed) and to raise `ValueError` for input problems.
> >
> > Follow-up: what does `python -O` do to a validator that uses `assert`?

> [!question] L6: A `@field_validator("b")` reads `info.data["a"]` and clients report intermittent 500s; what is the cause?
>
> > [!success]- Answer
> > `info.data` contains only fields that were validated successfully before `b`, in declaration order.
> > When `a` is missing or invalid, `a` is absent from `info.data`, so the lookup raises `KeyError`, which escapes as a `500`.
> > Use `info.data.get("a")` and skip the cross-field check when it is `None`, because the `a` error is already reported.
> >
> > Follow-up: why is `info.data` `None` in a `mode="after"` model validator?

> [!question] L6: `C.model_dump()` drops `element_id` from a `ClickEvent` held in a `BaseEvent` field; what are three fixes and one reason to keep the behavior?
>
> > [!success]- Answer
> > Fixes: `SerializeAsAny[BaseEvent]` on the field, `model_dump(serialize_as_any=True)` or `polymorphic_serialization=True` at call time, and `ConfigDict(polymorphic_serialization=True)` on `BaseEvent` itself (2.13 and later).
> > The config goes on the polymorphic class, not on the container, and the annotation form wins over a runtime `serialize_as_any=False`.
> > Keep slicing when the base type is a deliberate public projection, as with FastAPI `response_model`.
> >
> > Follow-up: which of these still works on pydantic 2.10?

> [!question] L6: Predict the output: `Prefs(limit=5)` with `note: str | None = None` and `limit: int = 5`, dumped with `exclude_unset=True`, `exclude_defaults=True`, and `exclude_none=True`.
>
> > [!success]- Answer
> > `{'limit': 5}`, `{}`, and `{'limit': 5}`.
> > `exclude_unset` drops only `note`, because `limit` was passed explicitly even though it equals the default.
> > `exclude_defaults` compares values, so both fields go.
> > `exclude_none` drops `note` because it is `None`, whatever its origin.
> >
> > Follow-up: why does `model_dump(mode="json")` return `inf` for a float field but `model_dump_json()` writes `null`?

> [!question] L7+: Design a policy for coercion, defaults, and unions across 200 services that share models.
>
> > [!success]- Answer
> > Make strictness a decision visible in code: `strict=True` on externally exposed request models, with lax types only through named `Annotated` aliases that document the accepted wire forms.
> > Ban hashable mutable defaults and bare `[]` or `{}` by lint, require `default_factory`, and require `validate_default=True` on defaults that are data.
> > Require discriminated unions for polymorphism, because smart-mode tie-breaking is not a contract and changed in 2.5.0 and 2.8.0.
> > Pin pydantic and pydantic-core together (the library had its own ReDoS CVE-2024-3772 below 2.4.0), and run a pinned-table test like this lab's in CI so an upgrade shows exactly which coercions moved.
> > Cost: friction for clients that sent strings, mitigated by a lax compatibility window with metrics on lax-path hits.
> >
> > Follow-up: how do you roll out `strict=True` on an API with unknown clients?

> [!question] L7+: Predict the output for `class G(BaseModel): a: int; b: int = Field(default_factory=lambda data: data["a"] * 2)` with `G(a="x")`, and explain why pydantic does not call the factory.
>
> > [!success]- Answer
> > The result is `ValidationError` with `a:int_parsing` and `b:default_factory_not_called`.
> > A factory that takes `data` would read an incomplete dict, so pydantic-core refuses to call it when any earlier field failed (`state.has_field_error`) and reports `default_factory_not_called`.
> > This keeps the error about the real cause and avoids a `KeyError` from inside the factory.
> >
> > Follow-up: what does the factory receive when you call `model_construct`?

> [!question] L7+: Why can `OuterOfRevalidating(inner=obj)` reject a bad nested instance while `RevalidatingOuter(inner=obj)` accepts it?
>
> > [!success]- Answer
> > `revalidate_instances` is read by the model validator of the class whose instance is being passed in, which is the inner class here.
> > Setting it on the outer model configures how the outer model treats instances of itself, not of the classes it contains.
> > By default (`never`) a model instance is accepted as is, so a mutated instance with an invalid field stays invalid.
> > Set `revalidate_instances="always"` or `"subclass-instances"` on the class you do not trust, or validate from a dict.
> >
> > Follow-up: what is the cost of `always` on a deeply nested hot path?

## Related

Prerequisites: [[What-Happens-When-a-Client-Calls-Your-FastAPI-Endpoint-End-to-End]]

Next: [[Predict-the-Output-FastAPI-Dependencies-Yield-Scopes-and-Starlette-Middleware]]

See also: [[02-Programming-Languages/Python/Python-Backend-Interview-Prep/04-FastAPI]]

- Pydantic internals: [[Lax-vs-Strict-Validation-Modes-and-Coercion-Tables]], [[Functional-Validators-Before-After-Wrap-and-Plain]], [[Model-Validators-ValidationInfo-Context-and-Cross-Field-Invariants]], [[Discriminated-Unions-Tag-and-Callable-Discriminator-Dispatch]], [[Custom-Serialization-Field-Model-and-Wrap-Serializers]], [[Pydantic-v2-Architecture-CoreSchema-and-Rust-Pydantic-Core]], [[Aliases-AliasPath-AliasChoices-and-Bidirectional-Field-Mapping]]
- Sibling drills: [[Predict-the-Output-Asyncio-TaskGroups-Cancellation-and-SQLAlchemy-Sessions]], [[Debug-This-API-Production-Incident-Exercises-in-FastAPI-and-SQLAlchemy]], [[The-Staff-Principal-and-Distinguished-API-Engineering-Bar]]
- Lab: `labs/tests/f25_interview_drills_and_design_reviews/test_predict_the_output_pydantic_v2_coercion_validators_and_serialization_edge_cases.py`

## Further reading

- [Pydantic docs: Unions, "Smart Mode Algorithm"](https://raw.githubusercontent.com/pydantic/pydantic/v2.14.3/docs/concepts/unions.md): the maintainers' statement of the exactness and fields-set rules, and the reservation to change them.
- [Pydantic docs: Strict Mode](https://raw.githubusercontent.com/pydantic/pydantic/v2.14.3/docs/concepts/strict_mode.md): the three places to set `strict`.
- [Pydantic docs: Validators, "Ordering of validators"](https://raw.githubusercontent.com/pydantic/pydantic/v2.14.3/docs/concepts/validators.md): the before, wrap, and after order for `Annotated`.
- [Pydantic docs: Fields, "Mutable default values"](https://raw.githubusercontent.com/pydantic/pydantic/v2.14.3/docs/concepts/fields.md): the hashability rule for default copies.
- [Pydantic docs: Serialization, "Serializing subclasses"](https://raw.githubusercontent.com/pydantic/pydantic/v2.14.3/docs/concepts/serialization.md): slicing, `SerializeAsAny`, and polymorphic serialization.
- [pydantic-core `union.rs` at v2.14.3](https://raw.githubusercontent.com/pydantic/pydantic/v2.14.3/pydantic-core/src/validators/union.rs): the smart and tagged union code that decides every drill in part D.
- [pydantic-core `with_default.rs` at v2.14.3](https://raw.githubusercontent.com/pydantic/pydantic/v2.14.3/pydantic-core/src/validators/with_default.rs): the copy-if-unhashable rule and `default_factory_not_called`.
- [OWASP API Security Top 10 2023, API3:2023 Broken Object Property Level Authorization](https://owasp.org/API-Security/editions/2023/en/0xa3-broken-object-property-level-authorization/): why a dump that exposes or hides a property is an authorization concern.
- [OWASP API Security Top 10 2023, API4:2023 Unrestricted Resource Consumption](https://owasp.org/API-Security/editions/2023/en/0xa4-unrestricted-resource-consumption/): the category for size and cost limits on validated input.
- [OWASP API Security Top 10 2023, API8:2023 Security Misconfiguration](https://owasp.org/API-Security/editions/2023/en/0xa8-security-misconfiguration/): the category for permissive defaults.
- [GitHub advisory GHSA-mr82-8j83-vxmv (CVE-2024-3772)](https://github.com/advisories/GHSA-mr82-8j83-vxmv): the affected and patched Pydantic ranges of its email-validation ReDoS.
- [NVD CVE-2020-10735](https://nvd.nist.gov/vuln/detail/CVE-2020-10735): the quadratic `int(text)` flaw that produced CPython's 4300-digit default.
- [CPython docs: Integer string conversion length limitation](https://docs.python.org/3/library/stdtypes.html#int-max-str-digits): the default and minimum limits.
- [CPython language reference: The assert statement](https://docs.python.org/3/reference/simple_stmts.html#the-assert-statement): why `assert` is not validation.
- [pydantic `HISTORY.md` at v2.14.3](https://raw.githubusercontent.com/pydantic/pydantic/v2.14.3/HISTORY.md): the dated release notes behind every version claim in this note.
