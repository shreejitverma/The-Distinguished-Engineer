---
type: concept
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://spec.openapis.org/oas/v3.0.4.html"
  - "https://spec.openapis.org/oas/v3.1.2.html"
  - "https://spec.openapis.org/oas/v3.2.0.html"
  - "https://spec.openapis.org/oas/v3.2.1.html"
  - "https://spec.openapis.org/oas/"
  - "https://spec.openapis.org/oas/3.0/schema/2024-10-18"
  - "https://spec.openapis.org/oas/3.1/schema/2022-10-07"
  - "https://spec.openapis.org/oas/3.1/schema/2026-11-05"
  - "https://spec.openapis.org/oas/3.1/dialect/2024-11-10"
  - "https://spec.openapis.org/oas/3.1/meta/2024-11-10"
  - "https://spec.openapis.org/oas/3.2/schema/2026-11-12"
  - "https://spec.openapis.org/oas/3.2/schema-base/2026-11-12"
  - "https://spec.openapis.org/oas/3.2/dialect/2026-02-26"
  - "https://spec.openapis.org/oas/3.2/meta/2026-02-26"
  - "https://learn.openapis.org/upgrading/v3.0-to-v3.1.html"
  - "https://learn.openapis.org/upgrading/v3.1-to-v3.2.html"
  - "https://json-schema.org/draft/2020-12/json-schema-core"
  - "https://json-schema.org/draft/2020-12/json-schema-validation"
  - "https://json-schema.org/draft/2020-12/release-notes"
  - "https://json-schema.org/draft/2020-12/schema"
  - "https://json-schema.org/draft/2020-12/meta/validation"
  - "https://json-schema.org/draft/2020-12/meta/applicator"
  - "https://spec.openapis.org/oas/3.1/schema-base/2026-11-05"
  - "https://www.rfc-editor.org/rfc/rfc6570"
  - "https://www.rfc-editor.org/rfc/rfc6265"
---

# OpenAPI 3.0.4 vs 3.1.2 vs 3.2.1 and JSON Schema Draft 2020-12 Side-by-Side Syntax and Keyword Reference

> [!summary] Claim
> OpenAPI 3.0 validates schemas with a private, closed subset of JSON Schema draft 5, 3.1 replaced it with the whole of JSON Schema 2020-12 plus a four-keyword base vocabulary, and 3.2 kept that dialect and added document-level fields, so the same-looking `type`, `nullable`, `exclusiveMinimum`, `example`, `format`, and `$ref` spellings mean different things per `openapi` value, and only a validator pinned to the right meta-schema iteration tells you which.

Part of [Reference](README.md) in [API Engineering](../README.md).

## TL;DR

- Mechanism: the `openapi` field selects a feature set (`major.minor`), the feature set selects a Schema Object dialect (3.0: an extended subset of the "Wright-00" draft, 3.1 and 3.2: JSON Schema 2020-12 plus the OAS base vocabulary), and the dialect decides what each keyword asserts, annotates, or ignores (OpenAPI 3.2.1 Section 2.1, Section 4.24.1).
- Contract rule: patch versions never change the feature set, so tooling must key on `3.0`, `3.1`, and `3.2` and must treat `3.1.0` through `3.1.2` identically, while meta-schemas are versioned by date and only the newest date within a minor is correct (OpenAPI 3.2.1 Section 2.1, `https://spec.openapis.org/oas/` Schema Iterations).
- Trap: 3.0 spellings are mostly legal but inert in 3.1 and 3.2, so `nullable: true` passes document validation and then rejects `null`, and `exclusiveMinimum: true` fails document validation and, in a validator that skips it, compares against the number `1` (proven in the lab).
- Portability fact: `openapi-spec-validator 0.9.0` bundles the 3.0 schema dated `2021-09-28`, the 3.1 schema dated `2022-10-07`, and the 3.2 schema dated `2025-11-23`, all older than the latest published (`2024-10-18`, `2026-11-05`, and `2026-11-12`), and the bundled 3.1 schema names the Link Object field `body` instead of `server`.
- When not to use: this note is a lookup table, not a design guide; for the reasoning behind composition, discriminators, and migration strategy read [[OpenAPI-3-1-Architecture-and-JSON-Schema-Alignment]], [[JSON-Schema-Composition-AllOf-AnyOf-OneOf-and-UnevaluatedProperties]], and [[OpenAPI-3-2-Additions-QUERY-Method-Streaming-and-Tag-Hierarchies]].

## Mental model

```mermaid
flowchart TD
    D5["JSON Schema Wright-00 (draft 5)<br/>subset plus nullable, example, discriminator, xml"] --> S30["OAS 3.0.4 Schema Object<br/>closed keyword list, additionalProperties false"]
    J2020["JSON Schema 2020-12<br/>8 vocabularies, 57 keywords"] --> DIA31["OAS 3.1 dialect<br/>2020-12 meta-schema plus base vocabulary<br/>discriminator, example, externalDocs, xml"]
    DIA31 --> S31["OAS 3.1.2 Schema Object<br/>any 2020-12 keyword, unknown keywords are annotations"]
    DIA31 --> DIA32["OAS 3.2 dialect<br/>same vocabularies, base vocabulary adds<br/>defaultMapping, xml nodeType, example deprecated"]
    DIA32 --> S32["OAS 3.2.1 Schema Object"]
    S30 --> DOC30["3.0 document<br/>paths required, 8 methods, Reference is JSON Reference"]
    S31 --> DOC31["3.1 document<br/>webhooks, pathItems, mutualTLS, Reference summary and description"]
    S32 --> DOC32["3.2 document<br/>query, additionalOperations, querystring, itemSchema, tag kind, dataValue, deviceAuthorization, $self"]
    DOC30 -->|"upgrade rewrites schemas"| DOC31
    DOC31 -->|"upgrade changes only the version string"| DOC32
```

Read the diagram top to bottom: 3.0 descends from a frozen draft and rejects any schema keyword it did not list, so its meta-schema sets `additionalProperties: false` on the Schema Object, while 3.1 points `jsonSchemaDialect` at a dialect that is the 2020-12 meta-schema with one extra vocabulary, so every 2020-12 keyword is legal and unknown ones become annotations.
The two arrows into the documents show the two different migration costs: 3.0 to 3.1 rewrites the Schema Object (breaking inside schemas only), and 3.1 to 3.2 is documented as additive for documents that only change the version string (Upgrading from OpenAPI 3.1 to 3.2).
The spec text still reserves the right to ship non-backwards-compatible changes in a minor version where the impact is judged low (OpenAPI 3.2.1 Section 2.1), so "additive" is a stated intent and not an invariant the meta-schema enforces.

## How it works

### Versioning and the three layers

An OpenAPI description has three separately versioned layers, and confusing them is the root of most "the validator disagrees with the spec" reports.

1. The specification text, versioned `major.minor.patch`.
   The `major.minor` part designates the feature set, and patches fix errors or clarify text without changing the feature set (OpenAPI 3.2.1 Section 2.1).
   The text is the only normative description: the hosted JSON Schema is informational, and where they differ the text is authoritative (OpenAPI 3.2.1 Section 4).
2. The OAS meta-schemas, versioned by date per minor release.
   The site states that the latest date within a minor is "always the most correct schema for all patch releases, and previous revisions are obsolete" (`https://spec.openapis.org/oas/`, Schema Iterations).
   The `schema/YYYY-MM-DD` documents do not validate the Schema Object, and the `schema-base/YYYY-MM-DD` documents do, and require that `jsonSchemaDialect` and `$schema`, if present, equal the matching `dialect/YYYY-MM-DD` (same page; the fetched `3.2/schema-base/2026-11-12` pins both to `dialect/2026-02-26` with a `const`).
3. The JSON Schema dialect used inside Schema Objects.
   3.0.4 says the Schema Object "is an extended subset of the JSON Schema Specification Draft Wright-00" (OpenAPI 3.0.4 Section 4.7.24), and 3.1.2 and 3.2.1 say it is "a superset of the JSON Schema Specification Draft 2020-12" (OpenAPI 3.1.2 Section 4.8.24, OpenAPI 3.2.1 Section 4.24).

| Release | Date | Source of the date |
|---|---|---|
| 3.0.0 | 2017-07-26 | OpenAPI 3.2.1 Appendix A |
| 3.0.4 | 2024-10-24 | OpenAPI 3.2.1 Appendix A |
| 3.1.0 | 2021-02-15 | OpenAPI 3.2.1 Appendix A |
| 3.1.1 | 2024-10-24 | OpenAPI 3.2.1 Appendix A |
| 3.1.2 | 2025-09-19 | OpenAPI 3.2.1 Appendix A |
| 3.2.0 | 2025-09-19 | OpenAPI 3.2.1 Appendix A |
| 3.2.1 | 2026-09-10 | OpenAPI 3.2.1 Appendix A |

Latest published meta-schema iterations (as of 2026-11, from `https://spec.openapis.org/oas/`): 3.0 `schema/2024-10-18`; 3.1 `schema/2026-11-05`, `meta/2024-11-10`, `dialect/2024-11-10`; 3.2 `schema/2026-11-12`, `meta/2026-02-26`, `dialect/2026-02-26`.
The lab shows that the installed validator package lags these dates (see Portability).

The `openapi` field must be the version number of the specification the document uses and "SHOULD be used by tooling to interpret the OpenAPI document" (OpenAPI 3.2.1 Section 4.1.1).
It is unrelated to `info.version`, which versions the API description (same section).

### Document-level fields side by side

Fields are listed as changes against the previous column.
Rows marked `[lab]` are re-derived by the lab from the bundled meta-schemas and checked against the recorded delta; the remaining cells come from the specification text.

| Object | 3.0.4 baseline | 3.1.2 changes | 3.2.1 changes |
|---|---|---|---|
| OpenAPI (root) | `openapi`, `info`, `paths` required; `servers`, `components`, `security`, `tags`, `externalDocs` (OpenAPI 3.0.4 Section 4.7.1) | `paths` optional; at least one of `paths`, `components`, `webhooks` (OpenAPI 3.1.2 Section 3.1; 3.1 meta-schemas, `anyOf`); adds `webhooks`, `jsonSchemaDialect` [lab] | adds `$self`, a URI reference that is the document's own base URI (OpenAPI 3.2.1 Section 4.1.1); the "at least one of `components`, `paths`, `webhooks`" rule moves into the OpenAPI Object section (same section) |
| Info | `title`, `version`, `description`, `termsOfService`, `contact`, `license` | adds `summary` [lab] | unchanged |
| License | `name`, `url` | adds `identifier` (SPDX expression), mutually exclusive with `url` (OpenAPI 3.1.2 Section 4.8.4) [lab] | unchanged |
| Server | `url`, `description`, `variables` | unchanged | adds `name`, a unique string to refer to the host (OpenAPI 3.2.1 Section 4.5.1) [lab] |
| Components | `schemas`, `responses`, `parameters`, `examples`, `requestBodies`, `headers`, `securitySchemes`, `links`, `callbacks` | adds `pathItems` [lab] | adds `mediaTypes` [lab]; keys match `^[a-zA-Z0-9\.\-_]+$` in all three (OpenAPI 3.0.4 Section 4.7.7, OpenAPI 3.1.2 Section 4.8.7, OpenAPI 3.2.1 Section 4.7.1) |
| Path Item | `$ref`, `summary`, `description`, `get`, `put`, `post`, `delete`, `options`, `head`, `patch`, `trace`, `servers`, `parameters` | same fields; reuse through `components.pathItems` and `webhooks` | adds `query` (RFC 10008) and `additionalOperations`, a map from the exact method token to an Operation, which must not repeat a method that has its own field (OpenAPI 3.2.1 Section 4.9.1) [lab] |
| Operation | `tags`, `summary`, `description`, `externalDocs`, `operationId`, `parameters`, `requestBody`, `responses`, `callbacks`, `deprecated`, `security`, `servers` | field list unchanged; `requestBody` on `GET`, `HEAD`, `DELETE` changes from "SHALL be ignored by consumers" (OpenAPI 3.0.4 Section 4.7.10) to "permitted but does not have well-defined semantics and SHOULD be avoided" (OpenAPI 3.1.2 Section 4.8.10) | field list unchanged; the cited basis moves from RFC 7231 Section 4.3.1 to RFC 9110 Section 9.3, and the examples of methods without defined body semantics shrink from `GET`, `HEAD`, `DELETE` to `GET` and `DELETE` (OpenAPI 3.2.1 Section 4.10.1) |
| Parameter | `name`, `in`, `description`, `required`, `deprecated`, `allowEmptyValue`, `style`, `explode`, `allowReserved`, `schema`, `example`, `examples`, `content` | unchanged | `in` adds `querystring`; `style` adds `cookie`; `allowEmptyValue` gains a formal "Deprecated" label (it was already NOT RECOMMENDED in OpenAPI 3.0.4 Section 4.7.12.2.1 and OpenAPI 3.1.2 Section 4.8.12.2.1); `allowReserved` extends from `query` only to `path`, `query`, and `cookie` with `style: form` (OpenAPI 3.2.1 Section 4.12.1, Section 4.12.2) |
| Header | Parameter fields minus `name` and `in`; `allowEmptyValue` and `allowReserved` MUST NOT be used (OpenAPI 3.0.4 Section 4.7.21) | same restriction (OpenAPI 3.1.2 Section 4.8.21) [lab: bundled schema drops both] | only `allowEmptyValue` MUST NOT be used (OpenAPI 3.2.1 Section 4.21) |
| Request Body | `description`, `content`, `required` | unchanged | unchanged |
| Media Type | `schema`, `example`, `examples`, `encoding` | unchanged | adds `itemSchema`, `prefixEncoding`, `itemEncoding`; `encoding` MUST NOT coexist with the other two (OpenAPI 3.2.1 Section 4.14.1) |
| Encoding | `contentType`, `headers`, `style`, `explode`, `allowReserved`; `style`, `explode`, `allowReserved` apply only to `application/x-www-form-urlencoded` (OpenAPI 3.0.4 Section 4.7.15.1.2) | field list unchanged; `style`, `explode`, `allowReserved` now also apply to `multipart/form-data` (OpenAPI 3.1.2 Section 4.8.15.1.2) | adds nested `encoding`, `prefixEncoding`, `itemEncoding` (OpenAPI 3.2.1 Section 4.15.1) [lab] |
| Responses | `default` plus codes `100` to `599` and `1XX` to `5XX`; at least one code | unchanged | unchanged (OpenAPI 3.2.1 Section 4.16) |
| Response | `description` REQUIRED, `headers`, `content`, `links` | `description` still REQUIRED | `description` optional; adds `summary` (OpenAPI 3.2.1 Section 4.17.1) [lab] |
| Example | `summary`, `description`, `value`, `externalValue` | unchanged | adds `dataValue`, `serializedValue`; `value` deprecated for non-JSON targets (OpenAPI 3.2.1 Section 4.19.1) [lab] |
| Link | `operationRef`, `operationId`, `parameters`, `requestBody`, `description`, `server` | same list; the bundled 3.1 schema spells `server` as `body` [lab] | same list as 3.1 |
| Tag | `name`, `description`, `externalDocs` | unchanged | adds `summary`, `parent`, `kind` (OpenAPI 3.2.1 Section 4.22.1) [lab] |
| Reference | `$ref` only; extra properties SHALL be ignored (OpenAPI 3.0.4 Section 4.7.23) | `$ref`, `summary`, `description`; extra properties still SHALL be ignored (OpenAPI 3.1.2 Section 4.8.23) | unchanged (OpenAPI 3.2.1 Section 4.23) |
| Security Scheme | `type` is `apiKey`, `http`, `oauth2`, `openIdConnect` | adds type `mutualTLS` | adds `oauth2MetadataUrl` (RFC 8414 metadata), `deprecated`, and flow `deviceAuthorization` (RFC 8628) (OpenAPI 3.2.1 Section 4.27.1, Section 4.28.1) [lab] |
| Discriminator | `propertyName`, `mapping` | unchanged | adds `defaultMapping`; `propertyName` may name an optional property when `defaultMapping` is present (OpenAPI 3.2.1 Section 4.25.1) |
| XML | `name`, `namespace`, `prefix`, `attribute`, `wrapped`; only on property schemas (OpenAPI 3.0.4 Section 4.7.24.2) | unchanged (OpenAPI 3.1.2 Section 4.8.24.2) | adds `nodeType` (`element`, `attribute`, `text`, `cdata`, `none`); `attribute` and `wrapped` deprecated and forbidden next to `nodeType` (OpenAPI 3.2.1 Section 4.26.1); the property-schemas-only restriction is gone (OpenAPI 3.2.1 Section 4.24.2) |

The lab proves the presence and absence of constructs by embedding one fragment in the smallest valid document of each feature set and asking the matching validator (`OpenAPIV30SpecValidator`, `OpenAPIV31SpecValidator`, `OpenAPIV32SpecValidator`); the resulting acceptance matrix is in the Worked example.

### Parameters and serialization

The five locations are `path`, `query`, `querystring`, `header`, and `cookie`, and `querystring` is new in 3.2 (OpenAPI 3.2.1 Section 4.12.1).
A `querystring` parameter treats the whole query string as one value described by `content`, may appear at most once, and cannot coexist with any `in: query` parameter in the same operation or its Path Item (same section).
The meta-schema for 3.2 encodes both rules on the parameters array, not with prose alone: `contains` an `in: querystring` item with `minContains: 0` and `maxContains: 1` enforces at most once, and a `not` over an `allOf` of two `contains` (one `in: query`, one `in: querystring`) enforces the exclusion (`https://spec.openapis.org/oas/3.2/schema/2026-11-12`, `$defs.parameters`).

| `style` | Types | `in` | Default for | Notes |
|---|---|---|---|---|
| `matrix` | primitive, array, object | `path` | none | RFC 6570 Section 3.2.7 |
| `label` | primitive, array, object | `path` | none | RFC 6570 Section 3.2.5 |
| `simple` | primitive, array, object | `path`, `header` | `path`, `header` | RFC 6570 Section 3.2.2 |
| `form` | primitive, array, object | `query`, `cookie` | `query`, and `cookie` for compatibility | RFC 6570 Section 3.2.8; `explode` defaults to `true` |
| `spaceDelimited` | array, object | `query` | none | replaces OpenAPI 2.0 `collectionFormat: ssv` |
| `pipeDelimited` | array, object | `query` | none | replaces OpenAPI 2.0 `collectionFormat: pipes` |
| `deepObject` | object | `query` | none | scalar properties only; nested values are undefined |
| `cookie` (3.2 only) | primitive, array, object | `cookie` | none | RFC 6265 syntax, `; ` separator, no percent-encoding |

The `style` table and defaults are from OpenAPI 3.2.1 Section 4.12.2.2 and Section 4.12.3.
In 3.2.1, `explode: false` is invalid with `in: cookie` for both `form` and `cookie` styles, because the `Cookie` header prohibits unencoded commas (OpenAPI 3.2.1 Section 4.12.2.2, citing RFC 6265 Section 4.2.1).
In 3.2.1, a value serialized for `in: header`, or for `in: cookie` with `style: cookie`, must not be percent-encoded (OpenAPI 3.2.1 Section 4.12.2.2).
In all three versions a header parameter whose `name` is `Accept`, `Content-Type`, or `Authorization` "SHALL be ignored" (OpenAPI 3.0.4 Section 4.7.12.2.1, OpenAPI 3.1.2 Section 4.8.12.2.1, OpenAPI 3.2.1 Section 4.12.2.1).
A Parameter must carry exactly one of `schema` or `content`, and `content` must hold exactly one media type (OpenAPI 3.2.1 Section 4.12.2).
`example` and `examples` are mutually exclusive in Parameter, Header, and Media Type Objects (OpenAPI 3.2.1 Section 4.12.2.1, Section 4.14).

Path templating forbids slashes in the substituted value in 3.2.1: the template `/foo/{bar}` cannot match `/foo/alpha/beta` (OpenAPI 3.2.1 Section 4.8.2); the underlying rule that path parameter values must not contain unescaped `/`, `?`, or `#` is already in OpenAPI 3.1.2 Section 3.5, and 3.2.1 adds the worked example.
Concrete paths are matched before templated ones, and two templated paths that differ only in variable names are identical and invalid (OpenAPI 3.2.1 Section 4.8.1, Section 4.8.2.1).
The meta-schema pattern for a path parameter name changed between iterations of the 3.1 schema: `[^/#?]+$` in `2022-10-07` and `^[^{}]+$` in `2026-11-05` (compared from the two fetched files).

### Schema Object, construct by construct

The next table is the heart of the migration.
Each row is checked by the lab: the 3.0 spelling and the 3.1/3.2 spelling both validate as documents in their own feature set and behave as the probes say, the 3.1 spelling is rejected by the 3.0 meta-schema, and where the 3.0 spelling is accepted in a 3.1 document the lab records whether its behavior changed.

| Construct | OAS 3.0.4 | OAS 3.1.2 and 3.2.1 | 3.0 spelling in a 3.1 document |
|---|---|---|---|
| Nullable | `type: string` with `nullable: true` | `type: [string, "null"]` | accepted by the document meta-schema, ignored at validation, `null` is rejected |
| Exclusive bound | `minimum: 0` with `exclusiveMinimum: true` | `exclusiveMinimum: 0` | rejected by the 3.1 dialect meta-schema that `openapi-spec-validator` applies to every Schema Object (`True is not of type 'number'`; openapi-spec-validator 0.9.0 openapi_spec_validator/validation/keywords.py, SchemaValidator._validate_schema_meta) |
| Single value | `enum: [pro]` | `const: pro` | accepted and equivalent |
| Tuple | not expressible; `items` must be an object | `prefixItems` plus `items: false` | not applicable |
| Conditional | not expressible | `if`, `then`, `else` | not applicable |
| Dependent presence | not expressible | `dependentRequired`, `dependentSchemas` | not applicable |
| Closed composition | `additionalProperties: false` on a flattened schema | `unevaluatedProperties: false` over `allOf` | not applicable |
| Several types | not expressible; `type` MUST be a string | `type: [string, integer]` | not applicable |
| Example | `example: a` | `examples: [a]`; `example` still accepted, deprecated | accepted and harmless |
| Raw binary | `type: string`, `format: binary` | `contentMediaType: image/png` (and no `type`) | accepted and harmless, no longer means binary |
| Base64 text | `type: string`, `format: byte` | `type: string`, `contentEncoding: base64`, `contentMediaType: image/png` | accepted and harmless, no longer means base64 |
| Dialect declaration | not allowed | `$schema: https://json-schema.org/draft/2020-12/schema` | not applicable |
| Boolean schema | not allowed | `true` and `false` | not applicable |

The binary rows follow OpenAPI 3.2.1 Section 4.24.4.3.2, "Migrating Binary Descriptions from OAS 3.0".
The spec says the raw form omits `type` and the encoded form uses `type: string` with `contentEncoding` of `base64` or `base64url` (OpenAPI 3.2.1 Section 4.24.4.3).
The OpenAPI Initiative's 3.0-to-3.1 guide shows a base64 upload written as `format: base64` in the 3.0 column; that is not one of the formats the 3.0.4 specification defines, which lists `byte` for base64 text (OpenAPI 3.0.4 Section 4.4.1), so use `byte` when you mean the 3.0 spelling.

Three more differences are text-level and cannot be shown by a keyword probe:

- `$ref` beside other keywords.
  A 3.0 Reference Object "cannot be extended with additional properties, and any properties added SHALL be ignored", and reference resolution follows JSON Reference "and not ... the JSON Schema specification" (OpenAPI 3.0.4 Section 4.7.23).
  In 3.1 and 3.2 a Schema Object that contains `$ref` is an ordinary 2020-12 schema whose siblings apply, which the spec calls out as "a difference between Reference Objects and Schema Objects that contain a `$ref` keyword" (OpenAPI 3.1.2 Section 4.8.23, OpenAPI 3.2.1 Section 4.23).
- `readOnly` and `writeOnly`.
  3.0 defines them as properties-only flags that change which side a `required` entry applies to (OpenAPI 3.0.4 Section 4.7.24.2); 3.1 and 3.2 treat them as 2020-12 annotations and note that behavior "differs from that specified by version 3.0", with the example that a required read-only field can be ignored on `PUT` (OpenAPI 3.1.2 Section 4.8.24.3.2, OpenAPI 3.2.1 Section 4.24.5.2).
- `default`.
  3.0 requires the value to conform to the sibling `type` (OpenAPI 3.0.4 Section 4.7.24.1); 2020-12 only recommends validity (JSON Schema Validation Section 9.2).

Data types and formats.
3.0.4 bases its types on the "non-null types" `boolean`, `object`, `array`, `number`, `string`, `integer` (OpenAPI 3.0.4 Section 4.4).
3.1.2 and 3.2.1 add `null` (OpenAPI 3.2.1 Section 4.24.3).
OAS-defined `format` values: `int32`, `int64`, `float`, `double`, `password` in all versions, plus `byte`, `binary`, `date`, `date-time` in 3.0.4 only (OpenAPI 3.0.4 Section 4.4.1, OpenAPI 3.2.1 Section 4.24.3.1).
3.1 and 3.2 rely on JSON Schema's own `date`, `date-time`, and other registered formats instead (JSON Schema Validation Section 7.3).
Keywords never imply a type: `pattern` and `minLength` treat non-strings as valid, so add `type` explicitly (OpenAPI 3.2.1 Section 4.24.3).

Dialect declaration.
`jsonSchemaDialect` on the root and `$schema` on a schema resource root set the dialect, and `$schema` always wins (OpenAPI 3.2.1 Section 4.24.7).
Tooling MUST support the OAS dialect id and MAY support others, so a `$schema` pointing at draft-07 is legal but only as portable as the least capable consumer (same section).
Standalone Schema Objects that set no `$schema` SHOULD be assumed to use the OAS dialect (same section).
The 3.1.2 text names the dialect `https://spec.openapis.org/oas/3.1/dialect/base`, while 3.2.1 names a dated form `https://spec.openapis.org/oas/3.2/dialect/YYYY-MM-DD` and points to the list of current schemas (OpenAPI 3.1.2 Section 4.8.24.1, OpenAPI 3.2.1 Section 4.24.1).
The dialect document is `allOf` of the 2020-12 meta-schema and the OAS base-vocabulary meta-schema, and it declares the base vocabulary with value `false` so a consumer that does not understand it may proceed and treat `discriminator`, `xml`, `externalDocs`, and `example` as unknown keywords (`https://spec.openapis.org/oas/3.2/dialect/2026-02-26`, OpenAPI 3.2.1 Section 4.24.1).

OAS base vocabulary side by side:

| Keyword | 3.0.4 Schema Object | 3.1 base vocabulary | 3.2 base vocabulary |
|---|---|---|---|
| `discriminator` | `propertyName`, `mapping` | same | adds `defaultMapping` |
| `xml` | `name`, `namespace`, `prefix`, `attribute`, `wrapped` | same, `namespace` format `uri` | adds `nodeType`; `attribute` and `wrapped` flagged deprecated; `namespace` format `iri` |
| `externalDocs` | `url` required, `description` | same | same |
| `example` | free-form value | `true` (accepted, deprecated by the prose) | `deprecated: true` annotation |
| `nullable`, `readOnly`, `writeOnly`, `deprecated` | OAS keywords | not OAS keywords: `nullable` is gone, the others are 2020-12 meta-data | same as 3.1 |

The 3.1 and 3.2 columns are read from `https://spec.openapis.org/oas/3.1/meta/2024-11-10` and `https://spec.openapis.org/oas/3.2/meta/2026-02-26`.

### JSON Schema 2020-12 keyword reference

JSON Schema 2020-12 is two Internet-Drafts: Core (`draft-bhutton-json-schema-01`) and Validation (`draft-bhutton-json-schema-validation-01`), both dated June 2022.
The default dialect `https://json-schema.org/draft/2020-12/schema` is `allOf` of seven meta-schemas (core, applicator, unevaluated, validation, meta-data, format-annotation, content) and declares those seven vocabularies `true`, which is why `format` is an annotation there (fetched `https://json-schema.org/draft/2020-12/schema`, JSON Schema Validation Section 7.2.2).
The lab catalog lists 57 keywords across eight vocabulary documents (`format-annotation` and `format-assertion` both declare only `format`), and the test compares each vocabulary's keyword set to the published meta-schema property names, so a keyword added or dropped upstream fails the lab.

Core vocabulary (JSON Schema Core Section 8):

| Keyword | Kind | Section | Rule worth remembering |
|---|---|---|---|
| `$id` | identifier | 8.2.1 | absolute URI without non-empty fragment; a subschema `$id` starts a new schema resource |
| `$schema` | identifier | 8.1.1 | URI of the dialect meta-schema; only at a resource root; absent means implementation-defined |
| `$ref` | applicator | 8.2.3.1 | resolved against the base URI at load time; siblings apply |
| `$anchor` | identifier | 8.2.2 | plain-name fragment; must match `[A-Za-z_][A-Za-z0-9._-]*`; duplicate names in a resource are undefined |
| `$dynamicRef` | applicator | 8.2.3.2 | starting point is resolved statically, then replaced by the outermost dynamic-scope schema resource that defines the same `$dynamicAnchor` |
| `$dynamicAnchor` | identifier | 8.2.2 | an extension point that behaves like `$anchor` except under `$dynamicRef` |
| `$vocabulary` | identifier | 8.1.2 | only in meta-schemas; `true` means refuse to process if unrecognized; not inherited through `$ref` (8.1.2.2) |
| `$comment` | reserved | 8.3 | never shown to end users and never collected as an annotation |
| `$defs` | reserved | 8.2.4 | holds reusable schemas, no direct effect |

Applicator vocabulary (JSON Schema Core Section 10) and unevaluated vocabulary (Section 11):

| Keyword | Section | Behavior | Annotation produced |
|---|---|---|---|
| `allOf`, `anyOf`, `oneOf`, `not` | 10.2.1 | logic over independent subschema results; `anyOf` must still examine all branches when collecting annotations | none |
| `if`, `then`, `else` | 10.2.2 | `then` and `else` are ignored when `if` is absent; `if` alone changes nothing | from `if` and the chosen branch |
| `dependentSchemas` | 10.2.2.4 | whole instance must match when the property is present | none |
| `prefixItems` | 10.3.1.1 | positional validation; does not bound length | largest index applied, or `true` |
| `items` | 10.3.1.2 | applies to indexes after `prefixItems`; old `additionalItems` behavior | `true` if applied |
| `contains` | 10.3.1.3 | at least one match unless `minContains` is `0`; evaluates every item | indexes that matched |
| `properties`, `patternProperties` | 10.3.2.1, 10.3.2.2 | per-name validation | matched names |
| `additionalProperties` | 10.3.2.3 | applies only to names not matched by sibling `properties` or `patternProperties` | validated names |
| `propertyNames` | 10.3.2.4 | validates each name as a string | none |
| `unevaluatedItems` | 11.2 | items not covered by successful `prefixItems`, `items`, `contains`, or in-place applicators | `true` if applied |
| `unevaluatedProperties` | 11.3 | properties not covered by successful `properties`, `patternProperties`, `additionalProperties`, or in-place applicators | validated names |

Validation vocabulary (JSON Schema Validation Section 6): `type` (6.1.1), `enum` (6.1.2), `const` (6.1.3), `multipleOf` (6.2.1), `maximum` (6.2.2), `exclusiveMaximum` (6.2.3), `minimum` (6.2.4), `exclusiveMinimum` (6.2.5), `maxLength` (6.3.1), `minLength` (6.3.2), `pattern` (6.3.3), `maxItems` (6.4.1), `minItems` (6.4.2), `uniqueItems` (6.4.3), `maxContains` (6.4.4), `minContains` (6.4.5), `maxProperties` (6.5.1), `minProperties` (6.5.2), `required` (6.5.3), `dependentRequired` (6.5.4).
These are pure assertions without annotation behavior (JSON Schema Validation Section 6), and each type-specific keyword (all but `type`, `enum`, `const`) passes for instances of other types (JSON Schema Core Section 7.6.1).
Meta-data vocabulary (Section 9): `title`, `description`, `default`, `deprecated`, `readOnly`, `writeOnly`, `examples`, all annotations.
Format vocabularies (Section 7): `format` as annotation by default (`vocab/format-annotation`, REQUIRED to implement), or as assertion under the OPTIONAL `vocab/format-assertion`.
Content vocabulary (Section 8): `contentEncoding`, `contentMediaType`, `contentSchema`, annotations that "MUST NOT" cause a malformed document to invalidate the string and must not be decoded by default (Section 8.1, Section 8.2).

Evaluation model facts that decide edge cases:

- Keyword independence.
  Keywords normally do not interact; the stated exceptions are `additionalProperties` (reads `properties` and `patternProperties`), `items` (reads `prefixItems`), `contains` (reads `minContains`), and everything in the unevaluated vocabulary (JSON Schema Core Section 10.1, Section 11.1).
- Annotation retention.
  A schema object that fails produces no annotations, from itself or from subschemas (JSON Schema Core Section 7.7.1.2), which is why `unevaluatedProperties` ignores the properties named by a failed `anyOf` branch (Section 11).
- Missing keyword.
  An absent keyword never fails, never annotates, and never triggers evaluation of another schema (JSON Schema Core Section 7.3).
- Instance equality.
  `1` and `1.0` are equal numbers, and `true` is not equal to `1`, which governs `enum`, `const`, and `uniqueItems` (JSON Schema Core Section 4.2.2).
- Regular expressions.
  Patterns are ECMA-262, are not implicitly anchored, and authors SHOULD limit themselves to a small portable token set (JSON Schema Core Section 6.4).
- Output formats.
  `flag`, `basic`, `detailed`, and `verbose` are defined, and an implementation providing `detailed` or `verbose` MUST also provide `flag` (JSON Schema Core Section 12.2).

What changed from 2019-09 to 2020-12 (JSON Schema 2020-12 release notes): `items` array form became `prefixItems`, `additionalItems` became `items`, `$recursiveRef` and `$recursiveAnchor` became `$dynamicRef` and `$dynamicAnchor`, `contains` now marks matching items as evaluated for `unevaluatedItems`, regular expressions are expected to support Unicode, the `schema` media type parameter was dropped, `unevaluated*` moved to their own vocabulary, and `format` split into two vocabularies.
The bundled `https://json-schema.org/draft/2020-12/schema` still lists `$recursiveAnchor`, `$recursiveRef`, `definitions`, and `dependencies` as transitional properties (fetched through `jsonschema_specifications`).

Behaviors that surprise, with the verdict the lab measured and the section that requires it (all `Draft202012Validator`, `jsonschema 4.26.0`):

| Case | Schema and instance | Valid | Section |
|---|---|---|---|
| `$ref` siblings apply | `{"$ref": "#/$defs/s", "maxLength": 2}` with `"abc"` | `False` | Core 8.2.3.1 |
| `additionalProperties` ignores `allOf` | `allOf` declares `a`, parent declares `b`, `additionalProperties: false`, instance `{"a": 1}` | `False` | Core 10.3.2.3 |
| `unevaluatedProperties` sees `allOf` | same shape with `unevaluatedProperties: false` | `True` | Core 11.3 |
| `items` starts after `prefixItems` | `prefixItems: [string]`, `items: integer`, instance `["a", 1, "x"]` | `False` | Core 10.3.1.2 |
| `minContains: 0` | `contains: string`, instance `[1, 2]` | `True` | Validation 6.4.5 |
| `format: email` | instance `"not-an-email"`, no format checker | `True` | Validation 7.2.1 |
| `contentMediaType` | `application/json`, instance `"{not json"` | `True` | Validation 8.2 |
| `integer` | instance `1.0` | `True` | Validation 6.1.1 |
| `uniqueItems` | `[1, 1.0]` / `[1, true]` | `False` / `True` | Core 4.2.2 |
| `enum` | `enum: [1]`, instance `true` | `False` | Core 4.2.2 |
| `pattern: es` | instance `"expression"` | `True` | Core 6.4 |
| `maxLength: 1` | one non-BMP code point | `True` | Validation 6.3.1 |
| `if` alone, `then` alone | no effect | `True` | Core 10.2.2 |
| `multipleOf: 0.1` | instance `0.3` | `False` | Validation 6.2.1 |

The last row is a library fact, not a spec rule: `jsonschema 4.26.0` rejected `0.3` against `multipleOf: 0.1` because, for a float divisor, it computes `instance / dB` in binary floating point and compares `int(quotient) != quotient` (jsonschema 4.26.0 jsonschema/_keywords.py, multipleOf), while the specification only says division must yield an integer (JSON Schema Validation Section 6.2.1).
With a format checker supplied (`FormatChecker()`), the same `format: email` case flips to `False`, so assertion is a validator option, not a schema property, unless the schema declares the `format-assertion` vocabulary.

`$dynamicRef` makes extensible recursion work.
The 2020-12 release notes give a `tree` schema with `$dynamicAnchor: node` whose children recurse through `$dynamicRef: "#node"`, and a `strict-tree` schema that adds `unevaluatedProperties: false` and re-declares the anchor.
The lab builds both with a `referencing` registry and measured that an unknown property two levels down is rejected through `$dynamicRef` and accepted when the recursion is a static `$ref: "#"` (only the root is closed).

### Discriminator, XML, and examples

The Discriminator Object is a hint and "MUST NOT change the validation outcome" in every version (OpenAPI 3.0.4 Section 4.7.25, OpenAPI 3.2.1 Section 4.25).
It is legal only beside `oneOf`, `anyOf`, or `allOf`, and the `allOf` form is only useful for non-validation purposes because validating the parent never searches the children (OpenAPI 3.2.1 Section 4.25.2).
The property value names a component schema unless `mapping` overrides it, and a mapping value that is both a valid schema name and a relative URI is implementation-defined, so prefix with `./` to force the URI reading (OpenAPI 3.2.1 Section 4.25.3).
Version differences: 3.0.4 says the property "SHOULD be required ... as the behavior when the property is absent is undefined" (OpenAPI 3.0.4 Section 4.7.25.1) and its composition text says the discriminator field "MUST be a required field" (OpenAPI 3.0.4 Section 4.7.24.2.1); 3.2.1 allows an optional property only with `defaultMapping` (OpenAPI 3.2.1 Section 4.25.4).
Read [[Polymorphism-and-Discriminators-in-OpenAPI-and-JSON-Schema]] for modeling guidance.

Examples have four generations in 3.2.1: the Schema Object `example` (OAS 3.0, deprecated), the Schema Object `examples` array (2020-12), the Parameter, Header, and Media Type `example` and `examples` map (Example Objects with `value`), and the Example Object fields `dataValue` and `serializedValue` (new in 3.2).
The 3.2.1 text says `value` and the shorthand `example` have "implementation-defined behavior for non-JSON targets" and tells authors to use `dataValue` for schema-ready data and `serializedValue` or `externalValue` for the wire form (OpenAPI 3.2.1 Section 4.19.2.1, Section 4.19.2.2).
`dataValue` and `value` are mutually exclusive, and `serializedValue` excludes `value` and `externalValue` (OpenAPI 3.2.1 Section 4.19.1), which the 3.2 meta-schema encodes as four `not`/`required` pairs.

### Migration cookbook

3.0.4 to 3.1.2 (breaking, schemas only): change `openapi`, replace `nullable: true` with a `"null"` member of `type`, replace boolean `exclusiveMinimum` and `exclusiveMaximum` with numeric forms and drop the sibling `minimum` or `maximum`, rename schema `example` to a one-element `examples` array, rewrite `format: binary` and `format: byte` to `contentMediaType` and `contentEncoding`, and optionally add `$schema` (Upgrading from OpenAPI 3.0 to 3.1).
Then re-check every `$ref` that has siblings, because they now apply, and every `items` that was already an object (it still is).
3.1.2 to 3.2.1: change `openapi`, and adopt features one at a time; the guide lists replacing `x-displayName` with Tag `summary`, `x-tagGroups` with `parent` and `kind`, and adding `defaultMapping` to discriminators (Upgrading from OpenAPI 3.1 to 3.2).
Downgrading is the dangerous direction: a 3.2 document that uses any construct in the acceptance matrix below fails a 3.1 validator, and a 3.1 document that uses type arrays, `const`, `prefixItems`, `if`, `unevaluatedProperties`, or `$schema` fails a 3.0 validator (lab).

## Numbers and limits

| Quantity | Value | Source or measurement |
|---|---|---|
| Latest spec text per minor | 3.0.4, 3.1.2, 3.2.1 | `https://spec.openapis.org/oas/` (as of 2026-11) |
| Spec HTML size fetched | 538916 B (3.0.4), 594687 B (3.1.2), 678358 B (3.2.1) | `curl -sSL -w '%{size_download}'`, re-fetched by the verifier on macOS 27.3 arm64 (as of 2026-11), identical byte counts |
| Meta-schema size fetched | 35755 B (3.0 `2024-10-18`), 33485 B (3.1 `2026-11-05`), 41026 B (3.2 `2026-11-12`) | same command and re-fetch (as of 2026-11), identical byte counts |
| Definitions in bundled meta-schema | 39 (3.0 `2021-09-28`), 39 (3.1 `2022-10-07`), 41 (3.2 `2025-11-23`) | lab, `openapi-spec-validator 0.9.0` resources, CPython 3.14.6 |
| JSON Schema 2020-12 keywords | 57 across core 9, applicator 15, unevaluated 2, validation 20, meta-data 7, format 1, content 3 | lab catalog equals the published vocabulary meta-schemas |
| Fixed HTTP method fields on Path Item | 8 in 3.0 and 3.1, 9 in 3.2, plus `additionalOperations` | lab field matrix, OpenAPI 3.2.1 Section 4.9.1 |
| Tag Object fields | 3 (3.0, 3.1), 6 (3.2) | lab field matrix |
| Example Object fields | 4 (3.0, 3.1), 6 (3.2) | lab field matrix |
| Components Object fixed maps | 9 (3.0), 10 (3.1), 11 (3.2) | lab field matrix |
| Component key pattern | `^[a-zA-Z0-9\.\-_]+$` | OpenAPI 3.0.4 Section 4.7.7, OpenAPI 3.2.1 Section 4.7.1 |
| Response code keys | `default`, `^[1-5](?:\d{2}\|XX)$` (3.0), `^[1-5](?:[0-9]{2}\|XX)$` (3.1, 3.2) | 3.0 schemas `2021-09-28` and `2024-10-18` `Responses`; 3.1 `2026-11-05` and 3.2 `2026-11-12` `responses` (fetched files) |
| Valid `type` strings | 7 in 3.1 and 3.2 (adds `null`), 6 in 3.0 | OpenAPI 3.0.4 Section 4.4, OpenAPI 3.2.1 Section 4.24.3 |
| Lab rows | 24 document rows, 13 schema rows, 18 semantic cases | `labs/src/api_labs/f27_reference/syntax_reference.py` |
| Lab test result | 140 passed in 4.04 s | `uv run --frozen pytest <test> -q` from `labs/`, CPython 3.14.6, macOS 27.3 (Darwin 27.3.0) arm64, single verifier run; wall time is not a performance claim |

The size rows are bytes of HTTP bodies fetched once and are not a performance claim.
The `\|` in the response code pattern is a Markdown table escape, not part of the regex.

## Portability

| Dimension | Cell | Evidence |
|---|---|---|
| CPython 3.14.6 | 140 tests pass | lab run, `uv run --frozen pytest`, macOS 27.3 arm64 |
| CPython 3.12, 3.13, 3.14.10, 3.15.2, 3.15 free-threaded | not run | lab checks were paused by instruction on 2026-11-11 and the brief asked for at most one run; no cell is inferred from 3.14.6 |
| `jsonschema` 4.26.0 | 2020-12 verdicts in the semantics table | lab, `importlib.metadata` version |
| `openapi-schema-validator` 0.9.0 | `OAS30Validator`, `OAS31Validator`, `OAS32Validator` all present; Schema Objects are checked against dialect ids `https://spec.openapis.org/oas/3.1/dialect/base` and `https://spec.openapis.org/oas/3.2/dialect/2025-09-17`, the latter older than the latest `dialect/2026-02-26` | lab; (openapi-schema-validator 0.9.0 openapi_schema_validator/_dialects.py, OAS31_BASE_DIALECT_ID and OAS32_BASE_DIALECT_ID) |
| `openapi-spec-validator` 0.9.0 | validators for 3.0, 3.1, 3.2; bundled schemas `2021-09-28`, `2022-10-07`, `2025-11-23` | lab, `$id` of each bundled file |
| Bundled 3.1 schema vs latest | link field named `body` instead of `server`, and no `$ref` among the `path-item` properties; the latest `2026-11-05` has both `server` and `$ref` | lab test, field-delta tests, and fetched `2022-10-07` vs `2026-11-05` |
| Bundled 3.2 schema vs latest | accepts `media-type.description`, which the latest `2026-11-12` schema and the 3.2.1 text do not list | field matrix vs fetched file |
| `fastapi` 0.162.0 | emits `3.1.0` by default | (fastapi 0.162.0 fastapi/applications.py, FastAPI.__init__ `self.openapi_version` = `"3.1.0"`); (fastapi 0.162.0 fastapi/openapi/utils.py, get_openapi `openapi_version: str = "3.1.0"`) |
| `pydantic` 2.14.3 | `GenerateJsonSchema.schema_dialect` is `https://json-schema.org/draft/2020-12/schema` | (pydantic 2.14.3 pydantic/json_schema.py, GenerateJsonSchema.schema_dialect) |
| HTTP/1.1, HTTP/2, HTTP/3 | not version-specific; the text builds "an HTTP/1.1 message" for serialized examples | OpenAPI 3.2.1 Section 4.19.2.2; not exercised by this lab |
| Servers (Uvicorn, Hypercorn, Granian) | not applicable; the lab binds no sockets | lab markers are all `unit` |

A conformance gotcha behind the "bundled schema" rows: the OpenAPI site says the schemas "are not guaranteed to catch all specification violations" and that the text wins when they disagree (`https://spec.openapis.org/oas/`), so a green `openapi-spec-validator` run is necessary, not sufficient.
Where the bundled schema is lenient the lab records it instead of hiding it: the 3.0 Discriminator definition has no `additionalProperties: false`, so `defaultMapping` is accepted by the 3.0 validator although the 3.0.4 Discriminator Object does not define it.

## Worked example

Implementation: [implementation](../labs/src/api_labs/f27_reference/syntax_reference.py).
Test: [test](../labs/tests/f27_reference/test_openapi_3_0_vs_3_1_vs_3_2_and_json_schema_2020_12_syntax_reference.py).

The module is data plus three small functions.
`embed` puts a fragment into the smallest valid document of a feature set, `spec_errors` asks the validator that the `openapi` field selects, and `doc_row_support` repeats that for all three feature sets.
This is a simplified excerpt of the real file (the full file also has the keyword catalog, the semantics table, the field extractor, and the `$dynamicRef` fixture):

```python
VERSIONS: Final[tuple[Version, ...]] = ("3.0", "3.1", "3.2")
PATCH: Final[dict[Version, str]] = {"3.0": "3.0.4", "3.1": "3.1.2", "3.2": "3.2.1"}


def spec_errors(document: JsonObject) -> tuple[str, ...]:
    """Validate a whole document against the bundled meta-schema of its feature set."""
    version = feature_set(document)
    if version == "3.0":
        found = OpenAPIV30SpecValidator(document).iter_errors()
    elif version == "3.1":
        found = OpenAPIV31SpecValidator(document).iter_errors()
    else:
        found = OpenAPIV32SpecValidator(document).iter_errors()
    return tuple(sorted(str(error.message).splitlines()[0] for error in found))


SchemaRow(
    "nullable",
    {"type": "string", "nullable": True},
    {"type": ["string", "null"]},
    ((None, True), ("x", True), (1, False)),
    rejected_by_30=True,
    inert_in_31=True,
)
```

The test that guards the central trap (simplified excerpt, from the real test file):

```python
@pytest.mark.unit
def test_nullable_is_accepted_by_a_31_document_yet_does_nothing() -> None:
    nullable = {"type": "string", "nullable": True}
    assert spec_errors(embed("3.1", "schema", nullable)) == ()
    assert verdicts("3.0", nullable, [None]) == (True,)
    assert verdicts("3.1", nullable, [None]) == (False,)
```

Captured run, from `20-API-Engineering/labs` with the locked workspace environment, CPython 3.14.6, macOS 27.3 (Darwin 27.3.0) arm64, single execution by the verifier:

```text
$ uv run --frozen pytest tests/f27_reference/test_openapi_3_0_vs_3_1_vs_3_2_and_json_schema_2020_12_syntax_reference.py -q
........................................................................ [ 51%]
....................................................................     [100%]
140 passed in 4.04s
```

The acceptance matrix below is printed by `doc_row_support` for each row (a scratch script, not a test; every row is also asserted equal to the recorded set by `test_document_row_is_accepted_exactly_where_the_table_says`):

```text
construct | 3.0 | 3.1 | 3.2
control: plain tag | accept | accept | accept
webhooks | reject | accept | accept
paths omitted | reject | accept | accept
info.summary | reject | accept | accept
license.identifier | reject | accept | accept
jsonSchemaDialect | reject | accept | accept
$self | reject | reject | accept
mutualTLS scheme | reject | accept | accept
path item query | reject | reject | accept
additionalOperations | reject | reject | accept
in: querystring | reject | reject | accept
style: cookie | reject | reject | accept
tag kind and parent | reject | reject | accept
server name | reject | reject | accept
device authorization flow | reject | reject | accept
oauth2MetadataUrl | reject | reject | accept
security scheme deprecated | reject | reject | accept
itemSchema | reject | reject | accept
components.mediaTypes | reject | reject | accept
dataValue and serializedValue | reject | reject | accept
response without description | reject | reject | accept
discriminator defaultMapping | accept | reject | accept
xml nodeType | reject | reject | accept
link server | accept | reject | accept
```

How to read the last two rows: `discriminator defaultMapping` is accepted by the 3.0 validator only because that bundled Discriminator definition is lenient, and `link server` is rejected by the 3.1 validator only because the bundled 3.1 schema calls the field `body`.
The lab's `test_bundled_31_schema_calls_the_link_server_field_body` pins that defect so an upgrade of `openapi-spec-validator` that fixes it makes the test fail loudly and prompts a review of this table.

Test inventory (140 test items): 24 document rows, 13 schema rows checked for native behavior and for 3.0 rejection, a 3.0-spelling divergence check for the 6 rows that have a 3.0 spelling, 7 per-vocabulary catalog checks plus one 57-keyword count check, 18 semantic cases, the `$dynamicRef` fixture, bundled-schema pins, and 21 field-delta checks per direction.
Mutation checks (flip an expected verdict, drop a catalog keyword) were not run by the drafter or the verifier, because lab checks were paused by instruction; the tests are designed to be discriminating but that is unproven here.

## Pitfalls

> [!warning] `nullable: true` survives an upgrade and does nothing
> Trigger: a 3.0 description is upgraded by editing `openapi: 3.0.4` to `3.1.2` only.
> Symptom: the document validates, then a generated client or validator rejects `null` for fields that used `nullable: true`, because 3.1 has no such keyword and treats it as an unknown annotation (lab: `verdicts("3.1", {"type": "string", "nullable": True}, [None])` is `(False,)`).
> Fix: use `type: [string, "null"]` (Upgrading from OpenAPI 3.0 to 3.1), and add a lint rule that rejects `nullable` in any document whose `openapi` starts with `3.1` or `3.2`.

> [!warning] Boolean `exclusiveMinimum` is an error in 3.1 and a wrong answer in validators that skip the meta-schema
> Trigger: `minimum: 0` with `exclusiveMinimum: true` carried into a 3.1 document.
> Symptom: the 3.1 dialect meta-schema check in `openapi-spec-validator` reports `True is not of type 'number'`; a validator that runs the schema without checking it compared `0.5` against `True` (equal to `1` in Python) and rejected a value the 3.0 reading accepts (lab: `(True,)` under 3.0, `(False,)` under 3.1).
> Fix: write `exclusiveMinimum: 0` and remove the sibling `minimum`.

> [!warning] `$ref` siblings changed meaning
> Trigger: `{"$ref": "...", "description": "..."}` or `{"$ref": "...", "maxLength": 2}` copied between versions.
> Symptom: in 3.0 the siblings SHALL be ignored (OpenAPI 3.0.4 Section 4.7.23), in 3.1 and 3.2 they apply, so a constraint that was silently inert in 3.0 starts rejecting data after the upgrade (lab: `"abc"` fails `{"$ref": ..., "maxLength": 2}` under 2020-12).
> Fix: audit every Schema Object with `$ref` plus siblings before the version bump, and move constraints into `allOf` if the old behavior was intended.

> [!warning] `additionalProperties: false` with `allOf` rejects inherited properties
> Trigger: a "closed" object that composes a base schema through `allOf`.
> Symptom: every property that only the base declares is rejected, because `additionalProperties` reads only sibling `properties` and `patternProperties` (JSON Schema Core Section 10.3.2.3; lab: `{"a": 1}` is invalid).
> Fix: use `unevaluatedProperties: false` in 3.1 and 3.2 (lab: valid), and in 3.0 flatten the schema, since 3.0 has no such keyword.

> [!warning] Extensible recursion needs `$dynamicRef`, not `$ref: "#"`
> Trigger: closing a recursive `tree` schema from another schema with `unevaluatedProperties: false`.
> Symptom: only the root is closed and unknown properties in nested children are accepted (lab: `{"data": 1, "children": [{"data": 2, "oops": 3}]}` is valid with a static `$ref` and invalid with `$dynamicRef`).
> Fix: declare `$dynamicAnchor` in both schemas and recurse through `$dynamicRef` (JSON Schema Core Section 8.2.3.2).

> [!warning] `format` and `contentMediaType` are annotations, so "validated" payloads are not validated
> Trigger: relying on `format: email`, `date-time`, or `contentMediaType: application/json` to reject bad input at the edge.
> Symptom: `"not-an-email"` and `"{not json"` both validate unless the validator is configured to assert `format`, and `contentSchema` is never applied by default (JSON Schema Validation Section 7.2.1, Section 8.2; lab: `True`).
> Fix: enable the validator's format checker deliberately, document which formats it implements, and validate decoded content in application code.

> [!warning] A green `openapi-spec-validator` run can come from an obsolete meta-schema
> Trigger: pinning `openapi-spec-validator 0.9.0` and trusting it for a 3.1 Link Object that sets `server`.
> Symptom: the 3.1 validator rejects a Link that the 3.1.2 text allows, because the bundled schema dated `2022-10-07` names the field `body`; the latest published 3.1 schema (`2026-11-05`) names it `server` (lab test and fetched files).
> Fix: record the meta-schema iteration each tool uses in the CI log (the lab reads it from `$id`), and treat a disagreement between validator and text as a defect to report, since the text is authoritative.

> [!warning] Downgrading a 3.2 description is not a version-string edit
> Trigger: a consumer that only accepts `3.1.x` is fed a 3.2 document with the string changed.
> Symptom: `query`, `additionalOperations`, `querystring`, `itemSchema`, tag `kind`, `dataValue`, `$self`, optional `Response.description`, and the device flow are all rejected by the 3.1 meta-schema (lab acceptance matrix), and removing `description` from a Response breaks the 3.0 and 3.1 requirement that it exists.
> Fix: generate the lower version from the higher one with a converter that fails on each unsupported construct, instead of relabeling.

> [!warning] The upgrade guide says "no breaking changes" while the specification keeps the right to make them
> Trigger: treating `3.1` to `3.2` as risk-free.
> Symptom: the guide states that all existing 3.1 documents work after changing the version (Upgrading from OpenAPI 3.1 to 3.2), but the specification text states that "non-backwards compatible changes may be made in minor versions of the OAS where impact is believed to be low" (OpenAPI 3.2.1 Section 2.1).
> The one concrete tightening found in the fetched texts is a cookie parameter with `explode: false`: OpenAPI 3.2.1 Section 4.12.2.2 says `explode: false` "is invalid with `in: cookie`" for both `style: form` and `style: cookie`, while the 3.1.2 text has no such statement, and the `styles-for-cookie` definition in `3.2/schema/2026-11-12` does not enforce it, so a meta-schema run stays green and only the text (or a linter) catches it (as of 2026-11, read in the fetched files).
> Fix: run the full contract suite and a linter that implements the 3.2.1 text against the new version, instead of trusting the guide or the meta-schema.

## Security and robustness

Threat model: an OpenAPI description is code-adjacent input, parsed by documentation generators, SDK generators, gateways, and test tools, and often fetched from places an attacker can influence.
The specification's own security section lists the shared risks of JSON, YAML, and JSON Schema, plus tooling scenarios that differ in risk (OpenAPI 3.2.1 Section 6.1, Section 6.2).

- External references.
  Tools "may dereference automatically" resources on untrusted domains (OpenAPI 3.2.1 Section 6.5), and JSON Schema says implementations SHOULD NOT assume a network operation is needed for a network-addressable `$id` or `$ref` (JSON Schema Core Section 8.2.3).
  Resolve from an allow-listed registry, not the network, and fail on unknown hosts.
- Reference cycles.
  Cycles "may cause" resource exhaustion, so tooling must detect them (OpenAPI 3.2.1 Section 6.6; JSON Schema Core Section 9.4.1).
- Regular expressions.
  `pattern` and `patternProperties` can be crafted for catastrophic backtracking, and arbitrary code in patterns "MUST NOT be permitted" (JSON Schema Validation Section 10).
  Bound input length with `maxLength` before `pattern`, and prefer simple anchored patterns.
- Content decoding.
  Automatic decoding of `contentEncoding` and `contentMediaType` is risky, so implementations MUST NOT do it by default and applications should do it only when schema and instance share authority (JSON Schema Validation Section 8.2, Section 10).
- Security scheme resolution.
  A Security Requirement that names a scheme by URI can be hijacked by a component whose name equals that URI, because name lookup takes precedence, and resolution of a requirement in a referenced document is implementation-defined (OpenAPI 3.2.1 Section 6.3).
  Use component names only, and keep security schemes in the entry document.
- Rich text.
  `description` and similar fields allow CommonMark, which can contain HTML, so sanitize on render (OpenAPI 3.2.1 Section 6.7).
- Weak schemes are legal.
  Basic auth and OAuth implicit are supported for compatibility and "their inclusion in OpenAPI does not constitute an endorsement" (OpenAPI 3.2.1 Section 6.3).
  The 3.2 `deprecated` field on a security scheme is the in-document way to retire one, and the broader review checklist is in [[API-Security-and-OWASP-Top-10-2023-Verification-Checklist]].
- Mass assignment and data exposure.
  `readOnly` and `writeOnly` are annotations; enforcing them is "MAY" for the owning authority (JSON Schema Validation Section 9.4, OpenAPI 3.2.1 Section 4.24.5.2), so a schema that marks `id` read-only does not stop a client from sending it unless server code or a validator extension does.
  Closing request schemas with `unevaluatedProperties: false` is the schema-level defense, and it needs 3.1 or later.
- Discriminator as validation.
  Because a Discriminator cannot change the validation result (OpenAPI 3.2.1 Section 4.25), an unmapped value must still fail through the `oneOf`, and the spec says validation SHOULD fail when no schema can be determined (OpenAPI 3.2.1 Section 4.25.5).
- Documentation filtering.
  An empty Paths Object or empty Path Item is a legal way to hide operations from a viewer without removing the path (OpenAPI 3.2.1 Section 6.4); do not rely on filtering in the description as the access control.
- Defense in depth for the pipeline.
  Validate the description against the meta-schema and a semantic linter, pin the meta-schema iteration, run the lab-style acceptance matrix in CI for the versions you publish, and verify that the served implementation matches the description with contract tests ([[Response-Schema-Conformance-Enforcement-in-Test-Suites]]).

## The principal's view

The decision is which version to publish and which to accept, and it is a toolchain decision more than a spec decision.

- Publish 3.1 as the floor for new APIs.
  3.1 gives the complete 2020-12 keyword set (`unevaluatedProperties`, `prefixItems`, `const`, `if`, type arrays) with one dialect, and the Python stack in this book emits it: `fastapi 0.162.0` documents that it generates `3.1.0`, and `pydantic 2.14.3` generates 2020-12 schemas (installed package source).
  3.0 stays only where a named consumer cannot read 3.1, and each such pin has an owner and an expiry.
- Adopt 3.2 per feature, not per document.
  The additions with clear value are `query` for safe requests with bodies ([[The-HTTP-QUERY-Method-Safe-Requests-with-Bodies-RFC-10008]]), `itemSchema` for streams, and tag `parent` and `kind` for navigation.
  Each is wasted if a generator, gateway, or linter in the chain rejects `3.2.x`, so gate adoption on a measured toolchain matrix and keep a generated 3.1 artifact for consumers that lag.
- Make the version a governed attribute.
  Record, per API, the `openapi` value, the dialect, and the validator and meta-schema iteration, as part of the design-review checklist ([[Design-First-vs-Code-First-OpenAPI-and-CI-Drift-Gates]], [[OpenAPI-Linting-and-Automated-Style-Governance-with-Vacuum-and-Spectral]]).
  The organizational cost is a converter and a version-aware linter that the platform team owns; the benefit is that no team debates `nullable` in a review again.
- Know the limits of OpenAPI as a contract.
  The Discriminator cannot validate, `readOnly` cannot enforce, and `format` is advisory, so rules that must hold go into server code and into the schema where the schema can express them.
  When the contract needs streaming bidirectional calls, strong code generation, or a closed type system, a different paradigm fits better (see [[Numbers-Every-API-Engineer-Should-Know-Latencies-Limits-and-Throughput]] for cost comparisons and the protocol notes in this vault for gRPC and GraphQL).
- Trade-off to name: a stricter, newer description gives better tools and more rejections; the cost is migration work and a period of dual publishing.

## Interview questions

> [!question] L5: Why does `{"type": "string", "nullable": true}` accept `null` in OpenAPI 3.0 but not in 3.1?
>
> > [!success]- Answer
> > In 3.0, `nullable` is an OpenAPI keyword in the Schema Object that adds `null` to the allowed values when `type` is present (OpenAPI 3.0.4 Section 4.7.24.2).
> > In 3.1 the Schema Object is JSON Schema 2020-12 plus a base vocabulary that does not contain `nullable`, so it is an unknown annotation and `type: string` rejects `null`.
> > The 3.1 spelling is `type: [string, "null"]`.
> >
> > Follow-up: why does a 3.1 document with `nullable` still pass `openapi-spec-validator`?

> [!question] L5: Predict the output of this lab call.
> What do the two lines print?
>
> ```python
> schema = {"type": "string", "nullable": True}
> print(verdicts("3.0", schema, [None]))
> print(verdicts("3.1", schema, [None]))
> ```
>
> > [!success]- Answer
> > The first line prints `(True,)` and the second prints `(False,)`.
> > The 3.0 validator implements `nullable`, and the 3.1 validator treats it as an unknown keyword, so `type: string` rejects `None`.
> > Both results are asserted by `test_nullable_is_accepted_by_a_31_document_yet_does_nothing`.
> >
> > Follow-up: what does the document validator say about this schema in a 3.1 document?

> [!question] L5: How do you describe an uploaded PNG as a raw request body and as a base64 string inside JSON in 3.0.4 versus 3.1.2?
>
> > [!success]- Answer
> > In 3.0.4, raw binary is `type: string` with `format: binary`, and base64 text is `type: string` with `format: byte` (OpenAPI 3.0.4 Section 4.4.2).
> > In 3.1 and 3.2, raw binary omits `type` and sets `contentMediaType: image/png`, and encoded binary is `type: string` with `contentEncoding: base64` (or `base64url`) and `contentMediaType` (OpenAPI 3.2.1 Section 4.24.4.3).
> > `contentMediaType` is redundant when the Media Type Object key or the Encoding Object already names the type.
> >
> > Follow-up: why prefer `base64url` for a value in a query string or form body?

> [!question] L6: Debug this API.
> A team changed `openapi: 3.0.3` to `openapi: 3.1.0` and nothing else, and now clients receive validation errors for `null` coupons and for a `quantity` of `0.5` that used to be accepted.
> What happened?
>
> ```yaml
> coupon:
>   type: string
>   nullable: true
> quantity:
>   type: number
>   minimum: 0
>   exclusiveMinimum: true
> ```
>
> > [!success]- Answer
> > `nullable` is not a 3.1 keyword, so `null` fails `type: string`.
> > `exclusiveMinimum` must be a number in 3.1, so the boolean is a meta-schema error, and a validator that proceeds anyway compares `0.5` to `True`, which equals `1`, and rejects it.
> > The fix is `type: [string, "null"]` for `coupon` and `exclusiveMinimum: 0` with no `minimum` for `quantity`.
> > The lab reproduces both outcomes (`(True,)` versus `(False,)` for `0.5`, and the error `True is not of type 'number'`).
> >
> > Follow-up: what CI check would have caught this before release?

> [!question] L6: Why does `additionalProperties: false` break `allOf` inheritance, and what is the 3.1 fix and the 3.0 workaround?
>
> > [!success]- Answer
> > `additionalProperties` is evaluated against the `properties` and `patternProperties` in the same schema object only, so names declared in an `allOf` branch count as additional (JSON Schema Core Section 10.3.2.3).
> > `unevaluatedProperties: false` considers properties evaluated successfully by adjacent applicators, including `allOf` (JSON Schema Core Section 11.3).
> > 3.0 has no `unevaluatedProperties`, so flatten the composition into one schema with all properties.
> >
> > Follow-up: why do annotations from a failing `anyOf` branch not count as evaluated?

> [!question] L6: When does `format` reject a value, and what changes between OpenAPI 3.0 and 3.1 in how you should treat it?
>
> > [!success]- Answer
> > By default `format` is an annotation and never rejects, in 2020-12 and in the OAS dialects (JSON Schema Validation Section 7.2.1; OpenAPI 3.2.1 Section 4.24.3.1).
> > A validator may assert it when configured to, and a schema can require assertion through the `format-assertion` vocabulary, whose support is optional.
> > In 3.0, `binary` and `byte` carried content meaning, and in 3.1 that meaning moved to `contentMediaType` and `contentEncoding`, which are also annotations.
> >
> > Follow-up: what do you do when an edge service must reject malformed `date-time` values?

> [!question] L7+: Predict the output.
> With the `tree` and `strict-tree` schemas from the 2020-12 release notes, does `strict-tree` accept `{"data": 1, "children": [{"data": 2, "oops": 3}]}` when the tree recurses through `$dynamicRef: "#node"`, and when it recurses through `$ref: "#"`?
>
> > [!success]- Answer
> > With `$dynamicRef` it is rejected, and with `$ref: "#"` it is accepted.
> > `$dynamicRef` resolves to the outermost schema resource that defines the `node` anchor, which is `strict-tree`, so `unevaluatedProperties: false` applies at every level (JSON Schema Core Section 8.2.3.2).
> > A static `$ref: "#"` always points to `tree`, so only the root object is closed.
> > The lab measured `False` and `True` respectively and asserts both.
> >
> > Follow-up: what breaks if `strict-tree` forgets its own `$dynamicAnchor`?

> [!question] L7+: You own the API platform.
> Product teams want OpenAPI 3.2 for `query` and tag hierarchies, and your generators and gateway are 3.1-only.
> What do you decide?
>
> > [!success]- Answer
> > Publish 3.1 as the contract of record and generate the 3.2 view only for consumers that need it, or hold 3.2 until a measured toolchain matrix passes, because a 3.2 document fails a 3.1 validator on every new construct (lab acceptance matrix).
> > Put the version, dialect, and meta-schema iteration in the design-review checklist, and require a converter that fails closed on unsupported constructs.
> > Adopt `query` only after the gateway, caches, and clients are known to handle the method (see [[The-HTTP-QUERY-Method-Safe-Requests-with-Bodies-RFC-10008]]).
> >
> > Follow-up: what evidence would make you flip the decision to 3.2 now?

> [!question] L7+: A discriminator on `oneOf` is accepted by every validator but a payload with an unknown `petType` is accepted by your service.
> Is the discriminator broken?
>
> > [!success]- Answer
> > No, the Discriminator Object cannot change validation (OpenAPI 3.2.1 Section 4.25), so the result depends on the `oneOf` branches themselves.
> > If one branch accepts any object, the payload validates against that branch, and the discriminator only gives deserializers a hint.
> > The 3.2 `defaultMapping` names the schema for missing or unmapped values and expects it to exclude the mapped values, for example with `not: {enum: [...]}` (OpenAPI 3.2.1 Section 4.25.4).
> > Make every branch require its discriminating property with a `const`.
> >
> > Follow-up: how would you test that a new variant added to `mapping` is also in the `oneOf`?

> [!question] L7+: How do you tell whether a validator disagreement is your document or the tool?
>
> > [!success]- Answer
> > Record which meta-schema iteration the tool uses (the lab reads the bundled `$id`), compare it with the latest iteration for the minor release, and read the specification text, which is authoritative over the schema (OpenAPI 3.2.1 Section 4).
> > Then reduce the document to the smallest fragment that fails, as the lab's `embed` does, and run it through two independent validators.
> > The bundled 3.1 schema that names the Link field `body` is a concrete case where the tool was wrong and the text was right.
> >
> > Follow-up: where do you record the decision so the next upgrade revisits it?

## Related

Prerequisites: [[Google-AIP-Microsoft-Zalando-and-Stripe-Guidelines-Cross-Reference-Matrix]]

Next: [[Pydantic-v2-ConfigDict-Validators-Serializers-and-Types-Cheat-Sheet]]

See also: [[OpenAPI-3-1-Architecture-and-JSON-Schema-Alignment]], [[OpenAPI-3-2-Additions-QUERY-Method-Streaming-and-Tag-Hierarchies]], [[JSON-Schema-2020-12-Core-and-Validation-Vocabularies]], [[JSON-Schema-Composition-AllOf-AnyOf-OneOf-and-UnevaluatedProperties]], [[Polymorphism-and-Discriminators-in-OpenAPI-and-JSON-Schema]], [[YAML-Media-Type-RFC-9512-and-OpenAPI-YAML-Parser-Hazards]], [[Breaking-Change-Detection-and-Semantic-OpenAPI-Diffing]], [[HTTP-Methods-Status-Codes-and-Headers-Complete-Reference-RFC-9110-to-RFC-10008]], [[FastAPI-Starlette-and-ASGI-3-0-Lifecycle-and-Event-Reference]], [[API-Security-and-OWASP-Top-10-2023-Verification-Checklist]], [[API-Engineering-Glossary]], [[API-Engineering-Study-Plans-and-Reading-Paths-by-Role-and-Level]]

- Lab: `labs/tests/f27_reference/test_openapi_3_0_vs_3_1_vs_3_2_and_json_schema_2020_12_syntax_reference.py`

## Further reading

- [OpenAPI Specification v3.2.1](https://spec.openapis.org/oas/v3.2.1.html) - The current normative text; Sections 2.1, 4.9, 4.12, 4.14, 4.24, 4.25, and 6 carry most of this note.
- [OpenAPI Specification v3.1.2](https://spec.openapis.org/oas/v3.1.2.html) - The 3.1 baseline and the source of the Schema Object and Reference Object wording quoted here.
- [OpenAPI Specification v3.0.4](https://spec.openapis.org/oas/v3.0.4.html) - The closed Schema Object subset, `nullable`, and the `format: binary` and `format: byte` definitions.
- [OpenAPI Specification v3.2.0](https://spec.openapis.org/oas/v3.2.0.html) - Diff against 3.2.1 to see which changes were clarifications.
- [OpenAPI schema iterations index](https://spec.openapis.org/oas/) - The authoritative list of the current `schema`, `schema-base`, `meta`, and `dialect` dates per minor release.
- [OAS 3.2 dialect](https://spec.openapis.org/oas/3.2/dialect/2026-02-26) and [OAS 3.2 base vocabulary](https://spec.openapis.org/oas/3.2/meta/2026-02-26) - The exact `$vocabulary` declaration and the `defaultMapping` and `nodeType` definitions.
- [Upgrading from OpenAPI 3.0 to 3.1](https://learn.openapis.org/upgrading/v3.0-to-v3.1.html) - The maintainers' migration checklist for the Schema Object.
- [Upgrading from OpenAPI 3.1 to 3.2](https://learn.openapis.org/upgrading/v3.1-to-v3.2.html) - The adoption roadmap for the 3.2 additions.
- [JSON Schema Core 2020-12](https://json-schema.org/draft/2020-12/json-schema-core) - Identifiers, references, applicators, annotations, and output formats.
- [JSON Schema Validation 2020-12](https://json-schema.org/draft/2020-12/json-schema-validation) - Assertions, `format`, content keywords, and security considerations.
- [JSON Schema 2020-12 release notes](https://json-schema.org/draft/2020-12/release-notes) - Why `prefixItems` and `$dynamicRef` exist and what changed from 2019-09.
