---
type: paper
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://www.rfc-editor.org/rfc/rfc4627.txt"
  - "https://www.rfc-editor.org/rfc/rfc7158.txt"
  - "https://www.rfc-editor.org/rfc/rfc7159.txt"
  - "https://www.rfc-editor.org/rfc/rfc8259.txt"
  - "https://www.rfc-editor.org/rfc/rfc7464.txt"
  - "https://www.rfc-editor.org/rfc/rfc9110.txt"
  - "https://www.rfc-editor.org/rfc/rfc8594.txt"
  - "https://www.rfc-editor.org/rfc/rfc8628.txt"
  - "https://www.rfc-editor.org/rfc/rfc9745.txt"
  - "https://www.ietf.org/archive/id/draft-zyp-json-schema-00.txt"
  - "https://www.ietf.org/archive/id/draft-zyp-json-schema-03.txt"
  - "https://www.ietf.org/archive/id/draft-zyp-json-schema-04.txt"
  - "https://www.ietf.org/archive/id/draft-fge-json-schema-validation-00.txt"
  - "https://www.ietf.org/archive/id/draft-wright-json-schema-00.txt"
  - "https://www.ietf.org/archive/id/draft-bhutton-json-schema-00.txt"
  - "https://json-schema.org/draft/2020-12/json-schema-core"
  - "https://raw.githubusercontent.com/OAI/OpenAPI-Specification/main/versions/1.2.md"
  - "https://raw.githubusercontent.com/OAI/OpenAPI-Specification/main/versions/2.0.md"
  - "https://spec.openapis.org/oas/v3.0.3.html"
  - "https://spec.openapis.org/oas/v3.1.0.html"
  - "https://spec.openapis.org/oas/v3.2.0.html"
  - "https://github.com/OAI/OpenAPI-Specification/releases"
  - "https://www.openapis.org/about"
  - "https://github.com/OAI/sig-moonwalk"
  - "https://raw.githubusercontent.com/pydantic/pydantic/main/HISTORY.md"
  - "https://raw.githubusercontent.com/fastapi/fastapi/master/docs/en/docs/release-notes.md"
  - "https://cwe.mitre.org/data/definitions/436.html"
  - "https://cwe.mitre.org/data/definitions/626.html"
  - "https://api-security.owasp.org/editions/2023/en/0xa3-broken-object-property-level-authorization/"
---

# From Douglas Crockford's JSON (RFC 4627 / RFC 8259) and Swagger 1.x/2.0 to OpenAPI 3.0, 3.1 (JSON Schema 2020-12 Alignment), and 3.2 (2025-2026)

> [!summary] Claim
> Machine-readable Web API contracts moved from a zero-grammar JavaScript subset (RFC 4627, 2006) to an Internet Standard wire format (RFC 8259, STD 90, 2017), through a Swagger 1.x/2.0 and OpenAPI 3.0 era whose Schema Object was a private fork of JSON Schema Draft-04 (`nullable: true`, no type arrays), to OpenAPI 3.1 (2021), whose Schema Object is JSON Schema Draft 2020-12, and OpenAPI 3.2 (2025), which adds `itemSchema` streaming, a `query` operation, `$self`, and hierarchical tags.

Part of [History and Primary Sources](README.md) in [API Engineering](../README.md).

## TL;DR

Mechanism: JSON is six value types in a UTF-8 text grammar `(RFC 8259 Section 3)`; JSON Schema layers validation keywords on top `(JSON Schema 2020-12 Core Section 4.3)`; Swagger 2.0 fused one document, one schema dialect, and one body parameter `(Swagger 2.0 Parameter Object)`; OpenAPI 3.0 split transport (`servers`, `requestBody`) from payload but kept a private Draft-04 subset `(OAS 3.0.3 Section 4.7.24)`; OpenAPI 3.1 made the Schema Object a superset of Draft 2020-12 `(OAS 3.1.0 Section 4.8.24)`; OpenAPI 3.2 added `itemSchema`, `query`, `$self`, `parent` tags, and `deviceAuthorization` `(OAS 3.2.0 Sections 4.14, 4.9, 4.1, 4.22, 4.28)`.
Contract rule: an OpenAPI 3.0 Schema Object `type` MUST be a single string and nullability is `nullable: true` `(OAS 3.0.3 Section 4.7.24)`; an OpenAPI 3.1+ Schema Object is JSON Schema, so nullability is `type: ["string", "null"]` or `anyOf` with `{"type": "null"}`, and `nullable` is an unknown keyword that validators ignore.
Trap: bumping `openapi: 3.0.3` to `3.1.0` without rewriting `nullable` leaves a schema that now rejects `null` (measured in the lab), and `allOf` plus `additionalProperties: false` rejects every valid composed payload until you switch to `unevaluatedProperties: false`.
Portability: duplicate object keys are "unpredictable" by spec `(RFC 8259 Section 4)`; Python, Node.js, and Go all kept the last key in the runs recorded below, but nothing in the RFC requires it, and integers above `2**53 - 1` survive Python's parser yet round in Node.js and in Go's `any` decoding.
When not to use it: when wire density, sub-millisecond serialization, bidirectional streaming, or compiled stubs dominate, choose Protocol Buffers with gRPC, see [[The-Enterprise-RPC-Cycle-CORBA-XML-RPC-SOAP-WSDL-and-What-gRPC-Learned]].

## Mental model

```mermaid
flowchart TD
    subgraph S1["Era 1: Wire format (2006-2017)"]
        A["2006-07: RFC 4627 Informational<br/>JSON text = object or array<br/>application/json"] --> B["2013-03: RFC 7158, 2014-03: RFC 7159<br/>JSON text = any value"]
        B --> C["2017-12: RFC 8259 / STD 90<br/>UTF-8 MUST, no BOM, 2**53-1 interop bound"]
    end

    subgraph S2["Era 2: Schema and description (2009-2017)"]
        E["2009-12: draft-zyp-json-schema-00<br/>2010-11: draft-03, required: true per property<br/>2013-01: draft-04, required array"] --> F["2011-08: Swagger 1.0<br/>2014-03: Swagger 1.2, split documents"]
        F --> G["2014-09: Swagger 2.0<br/>one document, Draft-04 subset, in: body"]
        G --> H["2017-07: OpenAPI 3.0.0<br/>requestBody, servers, components<br/>nullable: true, no type arrays"]
        E -.->|"private subset"| H
    end

    subgraph S3["Era 3: Reconciliation (2020-2023)"]
        I["2020-12: JSON Schema 2020-12<br/>prefixItems, unevaluatedProperties"] --> J["2021-02: OpenAPI 3.1.0<br/>Schema Object = 2020-12 superset<br/>webhooks, no nullable"]
        H -.->|"3.6 years"| J
        J --> J2["2023-06: FastAPI 0.99.0<br/>emits 3.1.0 by default"]
    end

    subgraph S4["Era 4: Streaming and horizon (2025-2026)"]
        K["2025-09: OpenAPI 3.2.0<br/>itemSchema, query, $self, tag parent/kind<br/>querystring, deviceAuthorization"] --> L["Moonwalk SIG: OpenAPI 4.0 exploration<br/>no planned end date"]
    end

    C --> E
    J --> K
```

The diagram traces four eras.
In Era 1 the wire format lost its root restriction and gained a mandatory encoding: RFC 7159 widened the root from "object or array" to "any value", and RFC 8259 fixed UTF-8 as the interchange encoding.
In Era 2 JSON Schema Draft-04 fed Swagger 2.0, which in turn fed OpenAPI 3.0, but OpenAPI 3.0 kept its own subset (the dotted arrow) and added `nullable`, so standard JSON Schema validators could not consume OpenAPI 3.0 schemas directly.
In Era 3 JSON Schema Draft 2020-12 and OpenAPI 3.1.0 closed that gap, and the dotted arrow records the 3.6 years between OpenAPI 3.0.0 and 3.1.0 release dates; the measured ecosystem lag is that FastAPI shipped 3.1.0 output 28 months after the spec.
In Era 4 OpenAPI 3.2.0 describes streams and queries natively, while the Moonwalk SIG explores OpenAPI 4.0 without a delivery date.

## How it works

### 1. RFC 4627: the first grammar and the object-or-array root

RFC 4627 (Douglas Crockford, July 2006, Informational) registered `application/json` `(RFC 4627 Section 6)`.
It describes JSON as a format "derived from the object literals of JavaScript" `(RFC 4627 Section 1)`, with six value types: object, array, number, string, boolean, and null `(RFC 4627 Section 2.1)`.
Its root rule was grammar, not prose: `JSON-text = object / array`, stated as "A JSON text is a serialized object or array" `(RFC 4627 Section 2)`.
A bare `"hello"`, `42`, `true`, or `null` was therefore not a JSON text under RFC 4627.
RFC 4627 allowed UTF-8, UTF-16, and UTF-32 and told parsers to detect the encoding from the null-byte pattern of the first four octets `(RFC 4627 Section 3)`:

| First four octets | Encoding |
|---|---|
| `00 00 00 xx` | UTF-32BE |
| `00 xx 00 xx` | UTF-16BE |
| `xx 00 00 00` | UTF-32LE |
| `xx 00 xx 00` | UTF-16LE |
| `xx xx xx xx` | UTF-8 |

RFC 4627 also let parsers set their own limits on text size, nesting depth, and number range `(RFC 4627 Section 4)`.

JSON hijacking is a related but separate hazard.
A site that answers an authenticated `GET` with a top-level array can be included cross-origin through `<script src=...>`, and old browser engines let the including page observe the evaluated array through overridden constructors or setters.
The object-or-array root rule did not prevent this, because an array was a legal root under RFC 4627; the common mitigations were never part of the RFC: ambient-cookie-free authentication, non-`GET` or non-array responses, and unparseable prefixes such as `)]}',` on the first line.
RFC 4627 itself says nothing about the attack, so treat the dates and names that circulate for it as folklore unless you cite a primary advisory.

### 2. RFC 7158, RFC 7159, and RFC 8259 (STD 90)

RFC 7158 (Tim Bray, March 2013, Standards Track) obsoleted RFC 4627 `(RFC 7158 header: Obsoletes: 4627)`.
RFC 7159 (March 2014) in turn obsoleted RFC 7158 `(RFC 7159 header: Obsoletes: 4627, 7158)`.
RFC 7159 changed the root: "A JSON text is a serialized value", with the note that "certain previous specifications of JSON constrained a JSON text to be an object or an array" `(RFC 7159 Section 2)`.
From then on a bare string, number, boolean, or `null` is a conforming JSON text.
RFC 8259 (December 2017, STD 90) obsoleted RFC 7159 and tightened interchange:
"JSON text exchanged between systems that are not part of a closed ecosystem MUST be encoded using UTF-8" `(RFC 8259 Section 8.1)`.
"Implementations MUST NOT add a byte order mark (U+FEFF) to the beginning of a networked-transmitted JSON text", while parsers MAY ignore one `(RFC 8259 Section 8.1)`.

#### The IEEE 754 interoperability bound

RFC 8259 defines the number grammar in decimal and sets no range `(RFC 8259 Section 6)`.
It then warns that software which reads numbers as IEEE 754 binary64 can agree only on integers in `[-(2**53)+1, (2**53)-1]`:
"numbers that are integers and are in the range [-(2**53)+1, (2**53)-1] are interoperable in the sense that implementations will agree exactly on their numeric values" `(RFC 8259 Section 6)`.
The bound is `2**53 - 1 = 9007199254740991`, which is `Number.MAX_SAFE_INTEGER` in ECMAScript.
Whether a value above it is lost depends on the parser, not the format: in the runs recorded under Portability, Python's `json.loads("9007199254740993")` returned the exact `int`, Node.js returned `9007199254740992`, and Go's `any` decoding returned the `float64` `9.007199254740992e+15`.
The portable fix is a string-typed identifier, which OpenAPI expresses as `type: string` (optionally with a `format`).

#### The duplicate-key hazard

"The names within an object SHOULD be unique" `(RFC 8259 Section 4)`.
"When the names within an object are not unique, the behavior of software that receives such an object is unpredictable.
Many implementations report the last name/value pair only.
Other implementations report an error or fail to parse the object" `(RFC 8259 Section 4)`.
Last-wins is therefore common but not required.
When two components in one request path disagree about which duplicate wins, that is an interpretation conflict `(CWE-436)`, covered under Pitfalls.

#### RFC 7464 JSON text sequences

RFC 7464 (Nicolas Williams, February 2015, Standards Track) defines `application/json-seq`.
Each element is `RS JSON-text LF`, with `RS = %x1E` `(RFC 7464 Section 2.2)`.
Sequences MUST be UTF-8 `(RFC 7464 Section 2)`.
Parsers split on `0x1E`; consecutive RS bytes are not empty elements `(RFC 7464 Section 2.1)`.
A malformed element is not fatal: the parser "should skip to the next RS" `(RFC 7464 Section 2.3)`.
A top-level number, `true`, `false`, or `null` is accepted only if followed by whitespace or LF, because otherwise it may have been truncated `(RFC 7464 Section 2.4)`.
The lab's `parse_json_text_sequence` implements this framing and its test drops a truncated record while keeping the next one.

### 3. JSON Schema from draft-zyp-00 to Draft-04

The first Internet-Draft, `draft-zyp-json-schema-00` (Kris Zyp, 5 December 2009), proposed JSON Schema as a media type.
`draft-zyp-json-schema-03` (Kris Zyp and Gary Court, 22 November 2010) listed `required` among the per-property keywords, as a boolean on the property schema `(draft-zyp-json-schema-03 Section 5.7)`.
Draft-04 was split in two Internet-Drafts: core `draft-zyp-json-schema-04` (Francis Galiegue, Kris Zyp, and Gary Court, 31 January 2013) and validation `draft-fge-json-schema-validation-00` (1 February 2013).
Draft-04 changes that matter downstream:

1. `required` became an array of unique strings on the object schema `(draft-fge-json-schema-validation-00 Section 5.4.3)`, enforced in Python by `(jsonschema 4.26.0 jsonschema/_keywords.py, required)`.
2. `exclusiveMinimum` and `exclusiveMaximum` are booleans that modify `minimum` and `maximum` `(draft-fge-json-schema-validation-00 Section 5.1.3)`.
   Draft 2020-12 made them standalone numbers; the lab shows each dialect rejects the other spelling at `check_schema` time and that `{"minimum": 0, "exclusiveMinimum": true}` and `{"exclusiveMinimum": 0}` give the same verdicts for `0` and `1`.
3. `allOf`, `anyOf`, `oneOf`, and `not` compose subschemas `(jsonschema 4.26.0 jsonschema/_keywords.py, allOf)`.
4. The `id` keyword alters the URI resolution scope `(draft-zyp-json-schema-04 Section 7.2)`.
5. Array-form `items` validates tuples `(jsonschema 4.26.0 jsonschema/_legacy_keywords.py, items_draft3_draft4)`.

Draft-04 was republished in October 2016 as `draft-wright-json-schema-00` (Austin Wright, 13 October 2016), which is the "Wright Draft 00" OpenAPI 3.0 names as its base `(OAS 3.0.3 Section 4.7.24)`.
Draft 2020-12 is `draft-bhutton-json-schema-00` (Austin Wright, Henry Andrews, Ben Hutton, Greg Dennis; 8 December 2020).
I did not re-read the Draft-06, Draft-07, and 2019-09 texts for this note, so their individual keyword additions are deliberately not listed here.

### 4. Swagger 1.0 to 2.0

The Swagger 2.0 revision history gives the dates: 1.0 on 2011-08-10, 1.1 on 2012-08-22, 1.2 on 2014-03-14, and 2.0 on 2014-09-08 `(Swagger 2.0 spec, Revision History)`.
Swagger 1.2 used several documents: a Resource Listing served by default at `/api-docs` `(Swagger 1.2 Section 5.1)` pointing to separate API Declarations `(Swagger 1.2 Section 5.2)`.
Swagger 2.0 is a single document rooted at `swagger: "2.0"` with `host`, `basePath`, and `schemes`.
Its Schema Object adopts a listed subset of JSON Schema and states adjusted definitions for `items`, `allOf`, `properties`, and `additionalProperties` `(Swagger 2.0 Schema Object)`.
Differences you can check in the spec text:

1. `anyOf`, `oneOf`, `not`, and `patternProperties` are not in its list of adopted JSON Schema properties.
2. An extra primitive `"file"` is used for parameters and responses `(Swagger 2.0 Data Types)`.
3. `discriminator` is a string naming a property that must be in `required` `(Swagger 2.0 Schema Object)`.
4. Array serialization uses `collectionFormat` with `csv`, `ssv`, `tsv`, `pipes`, and `multi` for non-body parameters `(Swagger 2.0 Parameter Object)`.
5. A request body is a parameter with `in: body` carrying one schema, or `formData` parameters `(Swagger 2.0 Parameter Object)`.

The OpenAPI Initiative describes itself as an open governance structure under the Linux Foundation and says the OpenAPI Specification "was originally based on the Swagger Specification, donated by SmartBear Software" `(openapis.org/about)`.
This note does not date the donation, because the sources fetched for it do not.

### 5. OpenAPI 3.0.0 (2017-07-26) and the Schema Object fork

The GitHub release tag `3.0.0` was published on 2017-07-26, and `3.0.3` on 2020-02-21 `(GitHub OAI/OpenAPI-Specification releases)`.
Transport and structure changes, each visible in the 3.0.3 text:

1. `servers` replaces `host`, `basePath`, and `schemes`.
2. `requestBody` carries a `content` map from media type to schema, replacing `in: body`.
3. Each response carries a `content` map, so different media types can have different schemas.
4. `components` replaces `definitions` and also holds `responses`, `parameters`, `examples`, `requestBodies`, `headers`, `securitySchemes`, `links`, and `callbacks` `(OAS 3.0.3 Section 4.7.7)`.
5. `style` and `explode` replace `collectionFormat`; the seven styles are `matrix`, `label`, `form`, `simple`, `spaceDelimited`, `pipeDelimited`, and `deepObject` `(OAS 3.0.3 Section 4.7.12)`.
6. `links` and `callbacks` are new.

The Schema Object "is an extended subset of the JSON Schema Specification Wright Draft 00" `(OAS 3.0.3 Section 4.7.24)`.
Verifiable divergences from standard JSON Schema in that section and in `openapi-schema-validator 0.9.0`:

1. `type` "Value MUST be a string. Multiple types via an array are not supported." `(OAS 3.0.3 Section 4.7.24)`.
   The lab's `OpenAPIV30SpecValidator` rejects `{"type": ["string", "null"]}`.
2. `nullable: true` is an OpenAPI keyword, implemented in `(openapi-schema-validator 0.9.0 openapi_schema_validator/_keywords.py, type)` and wired into `(openapi-schema-validator 0.9.0 openapi_schema_validator/validators.py, OAS30Validator)`.
3. `discriminator` is an object with `propertyName` and `mapping`, handled by `(openapi-schema-validator 0.9.0 openapi_schema_validator/_keywords.py, handle_discriminator)`.
4. A singular `example` keyword exists on the Schema Object.

For roughly 3.6 years between 3.0.0 and 3.1.0, tools that spoke JSON Schema could not consume OpenAPI 3.0 schemas without rewriting these keywords.
Rewriters existed; this note does not list them because none was checked.

### 6. OpenAPI 3.1.0 (2021-02-16): the Schema Object becomes JSON Schema

The release tag `3.1.0` was published on 2021-02-16; patch releases `3.1.1` (2024-10-24) and `3.1.2` (2025-09-19) followed `(GitHub OAI/OpenAPI-Specification releases)`.
The Schema Object text is: "This object is a superset of the JSON Schema Specification Draft 2020-12", and "Unless stated otherwise, the property definitions follow those of JSON Schema and do not add any additional semantics" `(OAS 3.1.0 Section 4.8.24)`.
The default dialect is selected by `jsonSchemaDialect` on the OpenAPI Object `(OAS 3.1.0 Section 4.8.1)`.
Consequences, each exercised in the lab:

1. `nullable` has no definition in the 3.1.0 text.
   In `openapi-schema-validator 0.9.0` the 3.1 validator is built in `(openapi-schema-validator 0.9.0 openapi_schema_validator/validators.py, _build_oas31_validator)`.
   The lab measured `OAS30Validator({"type": "string", "nullable": True}).is_valid(None)` as `True` and the `OAS31Validator` verdict as `False`.
   `OpenAPIV31SpecValidator` still accepts the document, because an unknown keyword is not an error, so the failure shows only at request time.
2. Tuples use `prefixItems`, and `items` applies to the remaining elements `(jsonschema 4.26.0 jsonschema/_keywords.py, prefixItems)` `(jsonschema 4.26.0 jsonschema/_keywords.py, items)`.
3. `unevaluatedProperties` sees annotations from `allOf`, `anyOf`, `oneOf`, and references, so closed composition works `(jsonschema 4.26.0 jsonschema/_keywords.py, unevaluatedProperties)`.
   Under Draft-04, `additionalProperties` only looks at `properties` and `patternProperties` of the same schema object `(jsonschema 4.26.0 jsonschema/_keywords.py, additionalProperties)`, so an `allOf` of two object schemas with `additionalProperties: false` at the parent rejects `{"id": ..., "name": ...}`.
   The lab's `evaluate_composition_allof` returns `False` under Draft-04 and `True` under 2020-12 for the same instance.
4. A top-level `webhooks` map `(OAS 3.1.0 Section 4.8.1)` and `pathItems` under `components` `(OAS 3.1.0 Section 4.8.7)` are added.

#### Adoption timing, measured from release notes

FastAPI 0.99.0 (2023-06-30) added "support for OpenAPI 3.1.0" and its notes say it "uses JSON Schema 2020-12" `(FastAPI release notes 0.99.0)`.
Installed FastAPI 0.162.0 sets `self.openapi_version = "3.1.0"` by default and documents that you can assign `"3.0.2"` for tools that reject 3.1 `(fastapi 0.162.0 fastapi/applications.py, FastAPI.__init__)`.
Pydantic 2.0 was released 2023-06-30 `(Pydantic HISTORY v2.0)`, and `GenerateJsonSchema.schema_dialect` is `'https://json-schema.org/draft/2020-12/schema'` in 2.14.3 `(pydantic 2.14.3 pydantic/json_schema.py, GenerateJsonSchema)`.
The gap between the 3.1.0 tag (2021-02-16) and FastAPI's default (2023-06-30) is 28 months.
That is one project's lag, not an industry measurement; I did not measure gateways or code generators.

### 7. OpenAPI 3.2.0 (2025-09-19)

The release tag `3.2.0` was published on 2025-09-19, and `3.2.1` on 2026-09-10 `(GitHub OAI/OpenAPI-Specification releases; as of 2026-11)`.

#### `itemSchema` for sequential media types

`itemSchema` on the Media Type Object is "a schema describing each item within a sequential media type" `(OAS 3.2.0 Section 4.14)`.
"Unlike `schema`, which is applied to the complete content (treated as an array ...), `itemSchema` MUST be applied to each item in the stream independently", and both MAY appear together `(OAS 3.2.0 Section 4.14)`.

```yaml
responses:
  "200":
    description: Real-time telemetry feed
    content:
      text/event-stream:
        itemSchema:
          $ref: "#/components/schemas/TelemetryEvent"
      application/json-seq:
        itemSchema:
          $ref: "#/components/schemas/TelemetryEvent"
```

#### The `query` operation

The Path Item Object has a `query` field: "A definition of a QUERY operation, as defined in the most recent IETF draft (draft-ietf-httpbis-safe-method-w-body ...) or its RFC successor" `(OAS 3.2.0 Section 4.9)`.
`GET` content has "no generally defined semantics" `(RFC 9110 Section 9.3.1)`, and senders and recipients are recommended to support URIs of at least 8000 octets `(RFC 9110 Section 4.1)`, which is why large structured queries moved to `POST`, see [[Reading-Fieldings-2000-Dissertation-Why-REST-Was-Written-for-the-Web-and-Where-JSON-APIs-Diverged]] and [[The-HTTP-QUERY-Method-Safe-Requests-with-Bodies-RFC-10008]].
The lab's showcase document has a `query` operation under `/records` and `OpenAPIV32SpecValidator` accepts it `(openapi-spec-validator 0.9.0 openapi_spec_validator/validation/keywords.py, OpenAPIV32PathValidator)`.

#### `$self`

`$self` "provides the self-assigned URI of this document, which also serves as its base URI", and references MUST use the target's `$self` when present `(OAS 3.2.0 Section 4.1)`.
It makes relative `$ref` resolution independent of where a copy was fetched from.

#### Tags: `parent`, `summary`, `kind`

`parent` names the tag this one is nested under; the parent MUST exist and circular parent references MUST NOT be used `(OAS 3.2.0 Section 4.22)`.
`kind` is a free string, with `nav`, `badge`, and `audience` as common values and a published registry `(OAS 3.2.0 Section 4.22)`.
The lab's tag validator class is `(openapi-spec-validator 0.9.0 openapi_spec_validator/validation/keywords.py, OpenAPIV32TagsValidator)`.

#### `in: "querystring"`

`in` takes one of `query`, `querystring`, `header`, `path`, or `cookie` `(OAS 3.2.0 Section 4.12)`.
A `querystring` parameter treats the whole query string as one value described through `content`, MUST NOT appear more than once, and MUST NOT share an operation or path item with any `in: "query"` parameter `(OAS 3.2.0 Section 4.12)`.

#### `deviceAuthorization`

OAuth Flows gains `deviceAuthorization`, and `deviceAuthorizationUrl` is REQUIRED for it, beside `tokenUrl` `(OAS 3.2.0 Sections 4.28, 4.29)`.
The grant itself is RFC 8628, the OAuth 2.0 Device Authorization Grant.

### 8. Moonwalk (OpenAPI 4.0 exploration)

The OAI `sig-moonwalk` repository describes Moonwalk as exploring the future of the specification, including 4.x, and says "There is no planned end date to 4.0, so we strongly recommend using the 3.x versions that exist today" `(github.com/OAI/sig-moonwalk README, as of 2026-11)`.
Its published principles are semantics, signatures, inclusion, foundational interfaces, separation of concerns, and mechanical upgrading from 3.x `(github.com/OAI/sig-moonwalk README)`.
Treat anything beyond those principles as design discussion, not specification.

## Numbers and limits

| Dimension | Value | Source | Consequence |
|---|---|---|---|
| Safe integer interoperability range | `-(2**53)+1` to `(2**53)-1` (`9007199254740991`) | `(RFC 8259 Section 6)` | `9007199254740993` is `9007199254740993` in Python `int` and `9007199254740992` in Node.js (measured, `Darwin 27.3.0 arm64`) |
| Control characters in strings | `U+0000` through `U+001F` MUST be escaped | `(RFC 8259 Section 7)` | An unescaped control character is a syntax error |
| Escape forms | 8 two-character escapes: `\"`, `\\`, `\/`, `\b`, `\f`, `\n`, `\r`, `\t`, plus `\uXXXX` | `(RFC 8259 Section 7)` | `\u0000` is a legal escape and can reach C code, see CWE-626 below |
| Wire encoding | UTF-8 MUST; BOM MUST NOT be added | `(RFC 8259 Section 8.1)` | Parsers MAY ignore a BOM, so behavior differs |
| JSON text sequence framing | `RS` `0x1E` prefix, `LF` `0x0A` suffix | `(RFC 7464 Section 2.2)` | A truncated element is skipped, not fatal `(RFC 7464 Section 2.3)` |
| Recommended minimum URI length | 8000 octets | `(RFC 9110 Section 4.1)` | Bounds the size of a `GET` query |
| Swagger 2.0 `collectionFormat` values | 5: `csv`, `ssv`, `tsv`, `pipes`, `multi` | `(Swagger 2.0 Parameter Object)` | Replaced by `style` and `explode` in 3.0 |
| OpenAPI 3.0 and 3.1 parameter styles | 7: `matrix`, `label`, `form`, `simple`, `spaceDelimited`, `pipeDelimited`, `deepObject` | `(OAS 3.0.3 Section 4.7.12)`, `(OAS 3.1.0 Section 4.8.12)` | 3.2 adds `cookie` as a style, see `(OAS 3.2.0 Section 4.12)` |
| OpenAPI 3.2 parameter locations | 5: `query`, `querystring`, `header`, `path`, `cookie` | `(OAS 3.2.0 Section 4.12)` | `querystring` cannot coexist with `query` |
| OpenAPI 3.2 OAuth flows | 5: `implicit`, `password`, `clientCredentials`, `authorizationCode`, `deviceAuthorization` | `(OAS 3.2.0 Section 4.28)` | `deviceAuthorizationUrl` is REQUIRED for the device flow |
| Spec release tags | 3.0.0: 2017-07-26; 3.0.3: 2020-02-21; 3.1.0: 2021-02-16; 3.1.1: 2024-10-24; 3.1.2: 2025-09-19; 3.2.0: 2025-09-19; 3.2.1: 2026-09-10 | GitHub release `published_at` (as of 2026-11) | 3.0.0 to 3.1.0 is about 3.6 years |
| FastAPI default OpenAPI version change | 3.1.0, from FastAPI 0.99.0 on 2023-06-30 | FastAPI release notes | 28 months after the 3.1.0 tag |
| Lab test run | 13 passed in 0.17s | `uv run --frozen pytest` on CPython 3.14.6, `Darwin 27.3.0 arm64` | See Worked example |

## Portability

The JSON behaviors below were measured with `probe.py`, `probe.js`, and `probe.go` (a duplicate-key object, `9007199254740993`, and a bare string root) on `Darwin 27.3.0 arm64`, as of 2026-11.
Interpreters are the ones installed on this machine, not the vault's full pinned matrix; legs not run are marked.

| Case | CPython 3.12.13, 3.13.18, 3.14.6, 3.14.10, 3.15.0b3, 3.14.6t | Node.js v26.13.1 | Go 1.27.4 | Java / Jackson |
|---|---|---|---|---|
| `{"role":"user","role":"admin"}` | `{'role': 'admin'}` on every interpreter | `{"role":"admin"}` | `map[role:admin]` | not run: no Jackson here |
| `9007199254740993` | exact `int`; `float()` gives `9007199254740992.0` | `9007199254740992` | `9.007199254740992e+15` as `float64` via `any` | not run |
| bare string root `"s"` | accepted (RFC 7159 and later) | accepted | accepted | not run |

| Component | Version | What the lab or source proves |
|---|---|---|
| `jsonschema` | 4.26.0 | Draft-04 and 2020-12 validators give opposite verdicts on `allOf` plus closed object, lab test passes |
| `openapi-spec-validator` | 0.9.0 | Accepts valid 2.0, 3.0.3, 3.1.0, and 3.2.0 documents; rejects `type: ["string", "null"]` in 3.0.3 |
| `openapi-schema-validator` | 0.9.0 | `nullable` is honored by `OAS30Validator` and ignored by `OAS31Validator` |
| `pydantic` | 2.14.3 | `schema_dialect` is the 2020-12 URI `(pydantic 2.14.3 pydantic/json_schema.py, GenerateJsonSchema)` |
| `fastapi` | 0.162.0 | Default `openapi_version` is `"3.1.0"` `(fastapi 0.162.0 fastapi/applications.py, FastAPI.__init__)` |
| HTTP/1.1, HTTP/2, HTTP/3 | n/a | JSON and OpenAPI are representations and do not depend on the HTTP version; the `query` method is defined by an IETF draft per `(OAS 3.2.0 Section 4.9)`; not measured here |
| Uvicorn, Hypercorn, Granian | n/a | Not exercised: this lab is pure parsing and validation, no server |
| CPython 3.12.16, 3.15.2, 3.15.2t, Debian Trixie, Alpine musl | not run | Lab checks across the full matrix and containers are paused by the user (2026-11-11) |

## Worked example

The lab implements the pipeline this note describes: the RFC 4627 versus RFC 8259 root, duplicate-key policies, IEEE 754 loss, RFC 7464 parsing, Swagger 2.0 to OpenAPI 3.0.3 migration, OpenAPI 3.0 to 3.1 schema rewriting, `allOf` composition, `exclusiveMinimum` spelling, `nullable` semantics, and a full OpenAPI 3.2.0 document.

- Implementation: [implementation](../labs/src/api_labs/f23_history_and_primary_sources/json_schema_openapi_evolution.py)
- Unit tests: [test](../labs/tests/f23_history_and_primary_sources/test_history_of_json_json_schema_and_the_openapi_specification_swagger_to_3_2.py)

Below is a simplified excerpt (docstrings shortened, formatting condensed) from `json_schema_openapi_evolution.py`:

```python
"""Evolutionary mechanisms and schema validators from RFC 4627/8259 to OpenAPI 3.2."""

from __future__ import annotations

import json
from json import JSONDecoder
from typing import Any, cast

from jsonschema import Draft4Validator, Draft202012Validator  # type: ignore[import-untyped]

# RFC 8259 Section 6 / IEEE 754-2008 binary64 safe integer bounds
IEEE_754_MAX_SAFE_INTEGER: int = (2**53) - 1
IEEE_754_MIN_SAFE_INTEGER: int = -((2**53) - 1)


def validate_crockford_rfc4627(text: str) -> bool:
    """Valid JSON text under RFC 4627 Section 2: the root must be an object or array."""
    stripped = text.strip()
    if not stripped:
        return False
    if not (stripped.startswith("{") or stripped.startswith("[")):
        return False
    try:
        val = json.loads(stripped)
        return isinstance(val, (dict, list))
    except (json.JSONDecodeError, ValueError):
        return False


def parse_json_with_duplicate_keys(
    text: str, policy: str = "last"
) -> tuple[dict[str, Any], int]:
    """Parse JSON and handle duplicate keys per specified policy (RFC 8259 Section 4)."""
    duplicates_detected = 0

    def pairs_hook(pairs: list[tuple[str, Any]]) -> dict[str, Any]:
        nonlocal duplicates_detected
        seen: set[str] = set()
        res: dict[str, Any] = {}
        for key, val in pairs:
            if key in seen:
                duplicates_detected += 1
                if policy == "error":
                    msg = f"Duplicate key detected: {key}"
                    raise ValueError(msg)
                if policy == "first":
                    continue
                res[key] = val
            else:
                seen.add(key)
                res[key] = val
        return res

    decoder = JSONDecoder(object_pairs_hook=pairs_hook)
    result = decoder.decode(text)
    if not isinstance(result, dict):
        msg = "Root JSON value must be an object"
        raise TypeError(msg)
    return cast("dict[str, Any]", result), duplicates_detected


def evaluate_composition_allof(instance: dict[str, Any], use_unevaluated: bool) -> bool:
    """allOf plus a closed object: Draft-04 additionalProperties vs 2020-12 unevaluatedProperties."""
    branches: list[dict[str, Any]] = [
        {"type": "object", "properties": {"id": {"type": "string"}}, "required": ["id"]},
        {"type": "object", "properties": {"name": {"type": "string"}}, "required": ["name"]},
    ]
    if not use_unevaluated:
        draft4 = Draft4Validator({"allOf": branches, "additionalProperties": False})
        return bool(draft4.is_valid(instance))
    draft2020 = Draft202012Validator({"allOf": branches, "unevaluatedProperties": False})
    return bool(draft2020.is_valid(instance))
```

The last three functions of the file are reproduced verbatim (they are the ones added for the `2**53`, `exclusiveMinimum`, and `nullable` claims above; the lab file imports `OAS30Validator` and `OAS31Validator` from `openapi_schema_validator` at the top):

```python
def json_integer_roundtrip(text: str) -> tuple[int, float]:
    """Parse an integer JSON number and return (exact Python int, binary64 float of it).

    Python's json module keeps integers exact; the loss RFC 8259 Section 6 warns about
    appears only when the value is converted to an IEEE 754 binary64 float.
    """
    exact = json.loads(text)
    if not isinstance(exact, int) or isinstance(exact, bool):
        msg = "Input must be a JSON integer"
        raise TypeError(msg)
    return exact, float(exact)


def exclusive_minimum_semantics(value: float) -> tuple[bool, bool]:
    """Return (Draft-04 boolean-modifier verdict, Draft 2020-12 numeric verdict) for value > 0.

    Draft-04 writes {"minimum": 0, "exclusiveMinimum": true}; Draft 2020-12 writes
    {"exclusiveMinimum": 0}. Each dialect rejects the other's spelling at schema-check time.
    """
    draft4 = Draft4Validator({"minimum": 0, "exclusiveMinimum": True})
    draft2020 = Draft202012Validator({"exclusiveMinimum": 0})
    return bool(draft4.is_valid(value)), bool(draft2020.is_valid(value))  # pyright: ignore[reportUnknownMemberType]


def nullable_null_instance_verdicts(schema: dict[str, Any]) -> tuple[bool, bool]:
    """Return (OAS 3.0 verdict, OAS 3.1 verdict) for validating JSON null against schema.

    OAS 3.0 gives `nullable: true` meaning; the OAS 3.1 Schema Object is plain JSON Schema
    2020-12, where `nullable` is an unknown keyword and is ignored.
    """
    oas30 = OAS30Validator(schema)
    oas31 = OAS31Validator(schema)
    return bool(oas30.is_valid(None)), bool(oas31.is_valid(None))
```

The test suite runs without network access.
Captured with `uv run --frozen pytest tests/f23_history_and_primary_sources/test_history_of_json_json_schema_and_the_openapi_specification_swagger_to_3_2.py -v` on `Darwin 27.3.0 arm64` under CPython `3.14.6`, pytest 9.2.0 (the long path prefix and plugin list are elided, and the module path is cut from each test id):

```text
test_crockford_rfc4627_top_level_constraint PASSED [  7%]
test_rfc8259_root_values PASSED [ 15%]
test_rfc8259_duplicate_key_policies PASSED [ 23%]
test_rfc8259_ieee754_integer_loss_boundary PASSED [ 30%]
test_rfc7464_json_text_sequence_parsing PASSED [ 38%]
test_swagger2_to_openapi30_migration PASSED [ 46%]
test_openapi30_vs_31_nullable_and_type_arrays PASSED [ 53%]
test_json_schema_composition_allof_unevaluated PASSED [ 61%]
test_openapi32_spec_showcase_validates PASSED [ 69%]
test_all_eras_validation_suite PASSED [ 76%]
test_python_json_integers_are_exact_until_converted_to_float PASSED [ 84%]
test_exclusive_minimum_changed_from_boolean_modifier_to_number PASSED [ 92%]
test_nullable_only_means_something_in_openapi_30 PASSED [100%]
============================== 13 passed in 0.17s ==============================
```

## Pitfalls

> [!warning] `allOf` plus `additionalProperties: false` rejects every valid composed payload
> Trigger: composing models with `allOf` and putting `additionalProperties: false` on the parent in Swagger 2.0, OpenAPI 3.0, or JSON Schema Draft-04.
> Symptom: valid payloads fail with "Additional properties are not allowed", because the parent schema has no `properties` of its own (lab: `evaluate_composition_allof(..., use_unevaluated=False)` is `False` for `{"id": ..., "name": ...}`).
> Fix: in OpenAPI 3.0, drop the closed parent or repeat every property at the parent; in OpenAPI 3.1, use `unevaluatedProperties: false`.

> [!warning] Version bump without rewriting `nullable` silently rejects `null`
> Trigger: changing `openapi: 3.0.3` to `3.1.0` on a document whose schemas use `type: string` with `nullable: true`.
> Symptom: the document still validates, but `null` now fails request or response validation (lab: `OAS30Validator` says `True`, `OAS31Validator` says `False` for `None`); the spec validator does not warn because unknown keywords are legal JSON Schema.
> Fix: rewrite to `type: ["string", "null"]` (the lab's `migrate_openapi30_to_openapi31_schema`) and add a contract test that sends `null`.

> [!warning] Duplicate object keys: components disagree, privilege escalates (CWE-436)
> Trigger: a request body such as `{"role": "user", "role": "admin"}` crossing two components that parse JSON differently `(RFC 8259 Section 4, CWE-436)`.
> Symptom: one component authorizes on one value and another acts on the other; in the runs above Python, Node.js, and Go all keep the last key, so a component that keeps the first or that rejects the object is the odd one out.
> Fix: reject duplicates at the edge with a strict parse (the lab's `policy="error"` uses `object_pairs_hook`) and forward the parsed, re-serialized body rather than the original bytes.

> [!warning] 64-bit integer identifiers lose digits in ECMAScript consumers
> Trigger: emitting database or snowflake-style 64-bit identifiers as JSON numbers above `9007199254740991` `(RFC 8259 Section 6)`.
> Symptom: `JSON.parse("9007199254740993")` returns `9007199254740992` in Node.js v26.13.1, so lookups hit the wrong or a missing record, while a Python consumer of the same bytes is exact, which makes the bug look intermittent.
> Fix: emit such identifiers as strings and declare `type: string` in the schema.

> [!warning] Draft-04 and 2020-12 spell exclusive bounds differently
> Trigger: copying `{"minimum": 0, "exclusiveMinimum": true}` into a 3.1 or 2020-12 schema, or `{"exclusiveMinimum": 0}` into a 3.0 or Draft-04 schema.
> Symptom: `check_schema` raises `SchemaError` in the wrong dialect (lab: both directions raise), and tools that skip schema checking may ignore the bound.
> Fix: pick the spelling by dialect and run `check_schema` in CI.

> [!warning] NUL bytes cross a representation boundary (CWE-626)
> Trigger: a JSON string containing the legal escape `\u0000` (`(RFC 8259 Section 7)`) that a validator checks as a full string and C-level code later treats as terminated at the NUL.
> Symptom: `"report.pdf\u0000.exe"` passes an extension check in the high-level layer while a lower layer sees `report.pdf`; CWE-626 describes this as a null byte meaning different things in different representations.
> Fix: reject `\u0000` in strings that reach file, path, or C API boundaries, with a schema `pattern` or a framework validator.

## Security and robustness

1. Parser differentials.
   Duplicate keys, a tolerated BOM `(RFC 8259 Section 8.1)`, and number range `(RFC 8259 Section 6)` are all left to the implementation.
   Parse once at the trust boundary with a strict parser, validate, and forward the re-serialized form.
2. Hostile schemas and instances.
   JSON Schema Core states that instances and schemas "are both frequently written by untrusted third parties", that validators "MUST NOT fall into an infinite loop", and, for annotation collection, that implementations "SHOULD guard against excessive consumption of system resources" `(JSON Schema 2020-12 Core Section 13)`.
   Do not resolve remote `$ref` targets while handling a request, and bound nesting and size; the numeric limits are your own policy, since the Core text gives none.
3. Mass assignment.
   OWASP API3:2023 Broken Object Property Level Authorization covers an API that binds client-supplied properties to internal objects `(OWASP API3:2023)`.
   Close the schema (`unevaluatedProperties: false` in 3.1+, Pydantic `extra="forbid"`) and use separate request and response models.
4. Hijacking-style cross-origin reads.
   Authenticate with an explicit `Authorization` header rather than an ambient cookie for sensitive reads, and keep arrays out of the top level of sensitive `GET` responses.
5. Deprecation signalling.
   When retiring an old document version, `Deprecation` `(RFC 9745)` and `Sunset` `(RFC 8594)` response headers tell clients the timeline.

## The principal's view

The decision this history informs is where the contract lives and which dialect it speaks.

1. Do not fork a standard for convenience.
   OpenAPI 3.0 kept a private Schema Object subset and added `nullable`; it took until 3.1.0, about 3.6 years later, to return to plain JSON Schema, and the migration is still silent-failure prone, as the `nullable` pitfall shows.
   Extend with vocabularies, not with changed meanings of existing keywords.
2. Pick one source of truth.
   Code-first (FastAPI with Pydantic, which emits 3.1.0 by default `(fastapi 0.162.0)`) removes drift but ties the public contract to a framework release.
   Contract-first, see [[Design-First-vs-Code-First-OpenAPI-and-CI-Drift-Gates]], suits many teams and languages, at the cost of keeping generated stubs in sync.
3. Pin a dialect and test the downgrade path.
   If clients still need 3.0, generate it from the 3.1 source with a tested converter, and record what cannot be expressed (for example `unevaluatedProperties`).
4. Choose a different protocol when the contract is not the bottleneck.
   Use Protocol Buffers and gRPC for internal services with strict stubs and streaming, see [[The-Enterprise-RPC-Cycle-CORBA-XML-RPC-SOAP-WSDL-and-What-gRPC-Learned]].
   Keep OpenAPI and JSON for public, browser-facing, cache-friendly APIs.
5. Plan for 3.2 selectively.
   `itemSchema` and `query` are worth using where the servers and clients you control support them; check generator and gateway support yourself, because this note did not measure it.

## Interview questions

> [!question] L5: Predict the output of duplicate keys under Python, Node.js, and Go
> Given `{"tier": "silver", "credits": 50, "tier": "gold"}`, what do Python `json.loads`, `JSON.parse`, and Go `encoding/json` into a map return, and what does RFC 8259 require?
>
> > [!success]- Answer
> > In the runs recorded in this note all three keep the last value, so `tier` is `"gold"` and `credits` is `50`.
> > RFC 8259 Section 4 says names SHOULD be unique and that otherwise behavior is unpredictable, noting that many implementations keep the last pair and others error.
> > It does not require any one behavior, so relying on last-wins is an interoperability bug.
> >
> > Follow-up: how would you make a Python gateway reject duplicates? (Answer: `json.JSONDecoder(object_pairs_hook=...)` that raises on a repeated key, as the lab does.)

> [!question] L5: What changed in the JSON root between RFC 4627 and RFC 7159, and did the old rule stop JSON hijacking?
> RFC 4627 Section 2 says a JSON text is an object or array.
> Why is it wrong to say that rule mitigated array hijacking?
>
> > [!success]- Answer
> > RFC 7159 Section 2 widened the root to any serialized value.
> > Under RFC 4627 an array was a legal root, so a sensitive top-level array was fully conforming and remained exposed to cross-origin `<script>` inclusion on old engines.
> > The mitigations (non-cookie authentication, no top-level arrays on sensitive reads, unparseable prefixes) come from web practice, not from the RFC.
> >
> > Follow-up: why does a `)]}',` prefix stop `<script>` execution yet leave the body parseable? (Answer: it is not valid script, so evaluation fails, while a client that fetches the text can strip the prefix before parsing.)

> [!question] L6: Debug this API - every valid `User` is rejected
> A team defines `User` as `allOf: [UserBase, UserSecrets]` and adds `additionalProperties: false` on the parent to stop mass assignment.
> Every valid payload fails under OpenAPI 3.0.
> Why, and what is the 3.1 fix?
>
> > [!success]- Answer
> > In Draft-04 and OpenAPI 3.0, `additionalProperties` considers only the `properties` and `patternProperties` of its own schema object.
> > The parent has none, so every property is "additional".
> > In OpenAPI 3.1 use `unevaluatedProperties: false`, which sees properties evaluated by the `allOf` branches while still rejecting truly unknown ones.
> > The lab proves this: the same instance is `False` under Draft-04 and `True` under 2020-12, and an instance with an extra `rogue` property is `False` under 2020-12.
> >
> > Follow-up: what can you not express in 3.0 after downgrading? (Answer: an `allOf`-aware closed schema; you must open the schema or repeat properties.)

> [!question] L6: Why does a version bump from 3.0.3 to 3.1.0 break `null` without any validation error?
> A 3.0.3 document uses `type: string` with `nullable: true`.
> A developer changes only the `openapi` field.
>
> > [!success]- Answer
> > The 3.1.0 Schema Object is JSON Schema 2020-12, which has no `nullable` keyword, and unknown keywords are ignored, so the document still validates.
> > Validating `null` against `{"type": "string", "nullable": true}` gives `True` with `OAS30Validator` and `False` with `OAS31Validator` in the lab.
> > Rewrite to `type: ["string", "null"]`, and add a test that actually sends `null`.
> >
> > Follow-up: which form handles a nullable `$ref`? (Answer: `anyOf` with the reference and `{"type": "null"}`, which is what the lab's migrator emits.)

> [!question] L6: Does Python lose precision on `9007199254740993` in JSON?
> What does RFC 8259 Section 6 say, and what do Python and Node.js return?
>
> > [!success]- Answer
> > RFC 8259 says only integers in `[-(2**53)+1, (2**53)-1]` are interoperable across software that reads numbers as binary64.
> > Python's `json.loads` returns an exact `int` (`9007199254740993`), and `float()` of it gives `9007199254740992.0`.
> > Node.js `JSON.parse` returns `9007199254740992`, and Go decoding into `any` returns a `float64`.
> > So the loss happens in the consumer, which is why identifiers should be strings.
> >
> > Follow-up: how does OpenAPI describe such an identifier? (Answer: `type: string`, optionally with a `format`.)

> [!question] L7: Design a 3.0 to 3.1 migration for thousands of services with 3.0 clients still in the field
> You own a gateway and a schema registry.
> How do you migrate?
>
> > [!success]- Answer
> > 1. Make 3.1 the stored source of truth and validate it as 3.1.
> > 2. Rewrite `nullable`, tuple `items`, and `exclusiveMinimum` forms with a deterministic converter (the lab implements the first two) and run `check_schema` on the result.
> > 3. Publish a derived 3.0 document for old generators and record what cannot be downgraded, such as `unevaluatedProperties` and `webhooks`.
> > 4. Add contract tests that send `null`, boundary numbers, and extra properties against both versions.
> > 5. Announce retirement with `Deprecation` `(RFC 9745)` and `Sunset` `(RFC 8594)` headers.
> >
> > Follow-up: which 3.1 constructs have no 3.0 form? (Answer: type arrays beyond null-plus-one, `unevaluatedProperties`, `$dynamicRef`, and `webhooks`.)

> [!question] L7: What does OpenAPI 3.2 add for streams and queries, and what does it not settle?
> Compare describing an event stream in 3.1 and in 3.2, and name the HTTP method the 3.2 `query` operation refers to.
>
> > [!success]- Answer
> > In 3.1 a `schema` describes the whole content, so a stream had to be modeled as an array or described out of band.
> > In 3.2 `itemSchema` on the Media Type Object applies to each item independently and may sit beside `schema` `(OAS 3.2.0 Section 4.14)`.
> > The Path Item `query` field refers to the HTTP QUERY method as defined by an IETF draft or its RFC successor `(OAS 3.2.0 Section 4.9)`, so server and client support is separate from the document format.
> > Moonwalk is exploration and has no planned end date to 4.0.
> >
> > Follow-up: how does `in: "querystring"` differ from `in: "query"`? (Answer: it treats the whole query string as one value via `content`, may appear once, and cannot coexist with `in: "query"` parameters.)

> [!question] L7: Why does RFC 7464 give fault isolation that a streamed JSON array does not?
> Contrast a truncated record in `application/json-seq` and in an unbounded JSON array.
>
> > [!success]- Answer
> > An unclosed array is not a valid JSON text, so a parser that only has a prefix cannot finish the document.
> > In a JSON text sequence each element is `RS JSON-text LF` `(RFC 7464 Section 2.2)`, and a parser that sees a malformed element "should skip to the next RS" `(RFC 7464 Section 2.3)`.
> > A top-level number or literal must be followed by whitespace or LF to count, because otherwise it may be truncated `(RFC 7464 Section 2.4)`.
> > The lab's test drops a truncated record and keeps the surrounding ones.
> >
> > Follow-up: how would 3.2 describe such a response? (Answer: `application/json-seq` with `itemSchema`.)

## Related

Prerequisites: [[The-Enterprise-RPC-Cycle-CORBA-XML-RPC-SOAP-WSDL-and-What-gRPC-Learned]]

Next: [[Evolution-of-API-Identity-From-HTTP-Basic-and-OAuth-1-0a-to-OAuth-2-1-OIDC-and-DPoP]]

See also: [[jq-Language]], [[When-to-Stop-Using-Text-Tools]]
- Lab: `labs/tests/f23_history_and_primary_sources/test_history_of_json_json_schema_and_the_openapi_specification_swagger_to_3_2.py`

## Further reading

- Douglas Crockford, RFC 4627: The application/json Media Type for JavaScript Object Notation (JSON) (July 2006)
  The first JSON grammar, with the object-or-array root and the null-byte encoding detection.
- Tim Bray, RFC 7158 (March 2013) and RFC 7159 (March 2014): The JavaScript Object Notation (JSON) Data Interchange Format
  The two intermediate revisions that widened the root to any value.
- Tim Bray, RFC 8259: The JavaScript Object Notation (JSON) Data Interchange Format (STD 90, December 2017)
  The current standard: UTF-8, the BOM rule, the `2**53` bound, and duplicate-key language.
- Nicolas Williams, RFC 7464: JavaScript Object Notation (JSON) Text Sequences (February 2015)
  `RS`/`LF` framing and the rule that malformed elements are skipped.
- Francis Galiegue, Kris Zyp, and Gary Court, `draft-zyp-json-schema-04` and `draft-fge-json-schema-validation-00` (January and February 2013)
  Draft-04, the base of Swagger 2.0 and OpenAPI 3.0: the `required` array and boolean `exclusiveMinimum`.
- Austin Wright, Henry Andrews, Ben Hutton, and Greg Dennis, `draft-bhutton-json-schema-00` and the JSON Schema 2020-12 Core specification (December 2020)
  The dialect OpenAPI 3.1 adopts, including `prefixItems`, `unevaluatedProperties`, and the security considerations in Section 13.
- Swagger RESTful API Documentation Specification 1.2 and Swagger 2.0 (versions/1.2.md, versions/2.0.md)
  The multi-document and single-document predecessors, with the revision history dates.
- OpenAPI Initiative, OpenAPI Specification 3.0.3, 3.1.0, and 3.2.0 (spec.openapis.org)
  The Schema Object fork, the 2020-12 superset, and the 3.2 additions, quoted by section above.
- OpenAPI Initiative, GitHub releases for OAI/OpenAPI-Specification
  Release dates used in the numbers table.
- OpenAPI Initiative, `OAI/sig-moonwalk` README
  The stated principles and the no-end-date statement for OpenAPI 4.0.
- IETF, RFC 9110 HTTP Semantics, RFC 9745 The Deprecation HTTP Response Header Field, RFC 8594 The Sunset HTTP Header Field, RFC 8628 OAuth 2.0 Device Authorization Grant
  The HTTP semantics, deprecation signalling, and device grant that the text cites.
