---
type: concept
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://semver.org/spec/v2.0.0.html"
  - "https://docs.confluent.io/platform/current/schema-registry/fundamentals/schema-evolution.html"
  - "https://docs.confluent.io/platform/current/schema-registry/fundamentals/serdes-develop/index.html"
  - "https://raw.githubusercontent.com/confluentinc/schema-registry/v8.4.0/json-schema-provider/src/main/java/io/confluent/kafka/schemaregistry/json/diff/SchemaDiff.java"
  - "https://raw.githubusercontent.com/confluentinc/schema-registry/v8.4.0/json-schema-provider/src/main/java/io/confluent/kafka/schemaregistry/json/diff/Difference.java"
  - "https://json-schema.org/draft/2020-12/json-schema-core"
  - "https://json-schema.org/draft/2020-12/json-schema-validation"
  - "https://google.aip.dev/180"
  - "https://google.aip.dev/185"
  - "https://buf.build/docs/breaking/"
  - "https://buf.build/docs/breaking/rules/"
  - "https://buf.build/docs/bsr/generated-sdks/"
  - "https://docs.pact.io/pact_broker/can_i_deploy"
  - "https://bazel.build/query/language"
  - "https://research.google/pubs/why-google-stores-billions-of-lines-of-code-in-a-single-repository/"
  - "https://github.com/changesets/changesets"
  - "https://peps.python.org/pep-0440/"
  - "https://docs.pypi.org/trusted-publishers/"
  - "https://docs.npmjs.com/generating-provenance-statements"
  - "https://api.github.com/advisories/GHSA-mrrh-fwg8-r2c3"
  - "https://api.github.com/advisories/GHSA-pjwm-rvh2-c87w"
  - "https://www.ietf.org/archive/id/draft-bhutton-json-schema-00.txt"
  - "https://www.ietf.org/archive/id/draft-bhutton-json-schema-01.txt"
  - "https://github.com/confluentinc/schema-registry/issues/209"
  - "https://api.github.com/repos/confluentinc/schema-registry/git/ref/tags/v8.4.0"
  - "https://raw.githubusercontent.com/pypi/warehouse/fc0d8e618fab5afbf41786529b35ff1c5b29f1c2/warehouse/forklift/legacy.py"
  - "https://docs.npmjs.com/policies/unpublish"
  - "https://docs.npmjs.com/cli/v11/commands/npm-publish"
  - "https://api-security.owasp.org/editions/2023/en/0x11-t10"
  - "https://github.com/changesets/changesets/blob/main/README.md"
---

# Managing Shared Schemas and Contracts Across Monorepos and Polyrepos: Central Schema Registries, Semantic Versioning, and Automated SDK Publish Pipelines

> [!summary] Claim
> A shared contract is safe to evolve only when one gate decides, at publish time and from the schema alone, whether the new version is contained in what every registered reader and writer already accepts, and a monorepo and a polyrepo differ only in who owns that gate: the commit graph (atomic change, no version needed) or a registry (pinned versions, `SemVer`, consumers registered).

Part of [API Governance at Organizational Scale](README.md) in [API Engineering](../README.md).

## TL;DR

- Mechanism: a registry stores immutable, content-addressed schema versions per subject, accepts a publish only if every `$ref` is an exact pin to an existing version and the change is contained in the previous version for the subject's compatibility direction, then fans the new version out to dependents and SDK builds in dependency order.
- Contract rule: compatibility is language containment between two schemas, and its direction depends on who evolves first: a response schema must satisfy `L(new) <= L(old)` (Confluent `FORWARD`), a request schema must satisfy `L(old) <= L(new)` (Confluent `BACKWARD`), and a read-modify-write resource needs both (`FULL`); `SemVer` is only the human-readable encoding of that verdict (breaking -> `MAJOR`, one-directional -> `MINOR`, equivalent -> `PATCH`).
- Trap: Confluent's default `BACKWARD` assumes consumers upgrade before producers (right for a rewindable Kafka topic, wrong for an HTTP response), and in an open content model (`additionalProperties` omitted or `true`) adding even an optional property is not backward compatible; the lab reproduces the eight strict-policy rows of both Confluent content-model tables with a containment checker and confirms each verdict with a real `jsonschema` witness instance.
- Portability fact: nothing here depends on the transport, but versions do not translate for free: a `SemVer` pre-release such as `1.0.0-x.7.z.92` has no PEP 440 spelling, `SemVer` ignores build metadata while PEP 440 orders local versions, and a package index binds a name and version to one artifact (PyPI's upload handler returns `200` for a byte-identical re-upload and `400` for changed content or a filename used by a deleted file; npm says a name and version "can never be used again"), so the pipeline must be idempotent on identical content and fail on changed content (lab: 22 tests pass on CPython 3.14.6 only; other interpreters were not run).
- When not to use it: when every producer and consumer deploys atomically from one commit (a monorepo with no external clients and no rolling deploy), the registry and the version numbers are ceremony and a post-commit consumer check is enough; and Google's own public APIs expose only a major version (AIP-185), so a three-number version on the wire is optional.

## Mental model

```mermaid
flowchart LR
    Author["Schema author<br/>edits schema in a PR"] --> Gate{"Publish gate"}
    Gate -->|"dangling or unpinned $ref"| Reject["Reject with reasons"]
    Gate -->|"declared bump below needed bump"| Reject
    Gate -->|"breaks a registered consumer<br/>pinned to this major"| Reject
    Gate -->|"all checks pass"| Store[("Registry<br/>immutable subject@version<br/>+ sha256 of canonical JSON")]
    Store --> Cascade["Cascade plan<br/>re-pin dependents, topological order"]
    Cascade --> Sdk["SDK build per subject<br/>PEP 440 or npm version"]
    Sdk --> Index[("Package index<br/>name+version bound to one digest")]
    Mono["Monorepo commit<br/>producer + consumers together"] -->|"post-commit world check"| Store
```

The author's change meets one gate whose inputs are the previous version, the new schema with every `$ref` inlined from exact pins, and the readers and writers registered against the same major line.
A rejection carries machine-readable reasons, so the failure is a review comment and not a production incident.
An accepted version is frozen and hashed, which is what makes the later steps safe to retry: the cascade re-pins each dependent onto the new version and recomputes the bump from the resolved schemas, and the SDK step uploads a name and version that the index will accept only once per digest.
The monorepo path is the shortcut at the bottom: because producer and consumers change in one commit, the gate evaluates the world after the commit and no consumer needs to be "registered" at a stale version.

## How it works

### What the registry stores and why subjects are the unit

Confluent Schema Registry scopes everything by subject: "Compatibility checks apply per subject", versions belong to a subject, and an evolving schema "stays associated with the same subject and gets a new schema ID and version" (Confluent Platform docs, Schema Registry serdes, "Subject name strategy", as of 2026-11).
The subject name comes from a strategy: `TopicNameStrategy` is the default, `RecordNameStrategy` and `TopicRecordNameStrategy` group different record types.
For HTTP contracts the natural subject is the schema's stable name (`user`, `order`), not a topic, and the lab's `Registry.subjects` is exactly `dict[str, list[Entry]]`.
An `Entry` holds the subject, a parsed `SemVer`, the schema, and the tuple of pins it references (`schema_registry.py, Entry`), and its identity digest is the SHA-256 of canonical JSON (`sort_keys=True`, separators `(",", ":")`, ASCII).
Confluent leaves this to the user: schema normalization, which "makes Schema Registry treat semantically equivalent schemas as the same schema", is off by default, so "Schema Registry can treat two semantically equivalent schemas as different" unless `normalize.schemas=true` (serializer) or `normalize=true` (REST) is passed (Confluent Platform docs, "Schema normalization", as of 2026-11).
Hashing a canonical form fixes the same problem by construction, at the cost that two schemas differing only in key order are the same version and two schemas that are logically equal but written differently are not.

### Compatibility is language containment, and the direction is a property of the role

Confluent defines the modes in terms of who reads what: `BACKWARD` means "consumers using new schema can read data written with old schema", `FORWARD` means "data produced with a new schema can be read by consumers using the last schema", `FULL` is both, and the `_TRANSITIVE` variants check against every previous version instead of only the last (Confluent Platform docs, "Schema Evolution and Compatibility", as of 2026-11).
Write `L(s)` for the set of JSON instances valid under `s`.
Then `BACKWARD` is `L(old) <= L(new)`, `FORWARD` is `L(new) <= L(old)`, and `FULL` is both.
The lab implements exactly this: `compat_reasons(old, new, "backward")` returns `escapes(old, new)`, and `"forward"` returns `escapes(new, old)` (`schema_registry.py, compat_reasons`).
The doc states the consequence for upgrade order: with `BACKWARD` "there is no assurance that consumers using older schemas can read data produced using the new schema", so upgrade consumers first; with `FORWARD` upgrade producers first and make sure old data is no longer available to consumers.
Confluent chose `BACKWARD` as the default "so that you can rewind consumers to the beginning of the topic" and says `FORWARD` "is harder to work with".

That default is a Kafka decision.
An HTTP response schema has the opposite upgrade order: the server upgrades first, and old clients keep reading new responses for as long as they are deployed, so the safe direction is `FORWARD` (and `FULL` when a new client may also meet an old server during a rollback, as in [[Additive-Schema-Evolution-and-Tolerant-Reader-Patterns]]).
A request schema is `BACKWARD`: old clients keep sending old requests to the new server.
A resource that is read, modified, and written back through `PUT` is both, which is why a schema used for both directions may add only optional fields (see [[Additive-Schema-Evolution-and-Tolerant-Reader-Patterns]] for the rule and its sources).
AIP-180 expresses the same role dependence in prose: "Old clients must be able to work against newer servers (with the same major version number)", and new required fields "must not be added to existing request messages or resources" (AIP-180, "Guidance" and "Adding components", as of 2026-11).

### The open content model is where intuition fails

Confluent's JSON Schema table is split by content model, and the split is the whole point.
For the strict policy with an open content model (`additionalProperties` omitted or `true`), "Add optional field" is `FORWARD` only, "Remove optional field" is `BACKWARD` only, "Add required field" is `FORWARD` only, and "Remove required field" is `BACKWARD` only.
For a closed content model (`additionalProperties: false`), "Add optional field" is `BACKWARD` only, "Remove optional field" is `FORWARD` only, and adding or removing a required field is compatible in neither direction (Confluent Platform docs, "JSON Schema with strict policy", as of 2026-11).
In both tables, widening a scalar type and adding a union or `oneOf` variant are `BACKWARD` only, and narrowing a scalar type and removing a variant are `FORWARD` only; `STRICT` is the default policy, and the lenient policy "allows schema changes regardless of the content model" (same page, as of 2026-11).
Both tables follow from containment, which the lab proves by computing all eight rows of each instead of looking them up (the narrow and remove-variant rows as the reverses of the widen and add-variant rows).
In an open model the old schema accepts `{"id": 1, "nick": 5}` because `nick` is unconstrained; a new schema that declares `nick` as a string rejects it, so `L(old)` is not contained in `L(new)` and adding the optional field is not backward compatible.
In a closed model the old schema rejects `nick` entirely, so nothing in `L(old)` can mention it and the addition is backward compatible, while a new instance carrying `nick` is not in `L(old)`, so it is not forward compatible.
The lab's `_object_escapes` encodes that case analysis in one short function: a required property of the target that the source does not guarantee, a source property the closed target disallows, an open source against a closed target, and, for an open source, every target property compared against "any value" (`schema_registry.py, _object_escapes`).

The Confluent implementation is a structural diff, not a containment proof.
`SchemaDiff.compare(compatibleChanges, original, update)` walks both schemas, emits `Difference` records, and accepts the change only if every `Difference.Type` is in a permitted set (`COMPATIBLE_CHANGES_STRICT` or `COMPATIBLE_CHANGES_LENIENT`); the type names carry the content-model distinction directly, for example `OPTIONAL_PROPERTY_ADDED_TO_OPEN_CONTENT_MODEL`, `REQUIRED_PROPERTY_ADDED_TO_OPEN_CONTENT_MODEL`, and `PROPERTY_REMOVED_FROM_CLOSED_CONTENT_MODEL` (confluentinc/schema-registry release tag `v8.4.0`, `json-schema-provider/.../json/diff/SchemaDiff.java` and `Difference.java`; the same type names and the fixpoint loop are also on `master` at commit `9e9624a3a2`, 2026-11-25, and the tags `v7.9.0` and `v8.0.0` predate them).
It handles recursive schemas by iterating to a fixpoint: a cycle is first truncated optimistically as compatible, and the pairs later found incompatible are fed back until the set stops growing (`SchemaDiff.compare`, comment above the `while (true)` loop).
The lab refuses recursive `$ref` instead (`UnsupportedSchema`), which is the fail-closed choice when the checker cannot decide.

### Fail closed on what the checker cannot decide

Deciding containment for arbitrary JSON Schema is not a job for a short function: `pattern`, `oneOf`, `allOf`, `if`/`then`, `dependentRequired`, and `patternProperties` interact.
The lab supports `type`, `enum`, `properties`, `required`, `additionalProperties` (boolean only), `items`, `minimum`, `maximum`, `minLength`, `maxLength`, `anyOf`, and annotations, and raises `UnsupportedSchema` for any other keyword on either side.
The registry turns that exception into a rejection (`unsupported schema: ...`), never into an accept.
`anyOf` is sound but incomplete: a source `anyOf` must have every branch inside the target, and a target `anyOf` must contain the source in at least one branch, which misses a source object that is split across two target branches.
A sound-but-incomplete checker can reject a safe change but cannot accept an unsafe one, and that is the correct failure direction for a gate (the lab's witness test confirms three backward verdicts with `jsonschema.Draft202012Validator`).

### Transitive modes add nothing under true containment

Confluent notes that non-transitive modes check "X-2 <==> X-1 and X-1 <==> X, but not necessarily X-2 <==> X", and links an example of changes that are incrementally compatible but not transitively so.
Set containment is transitive: `L(a) <= L(b)` and `L(b) <= L(c)` give `L(a) <= L(c)`.
So for a sound containment checker, `FORWARD` and `FORWARD_TRANSITIVE` accept and reject the same sequences, and the lab's test asserts that on a three-step chain for `FORWARD` and `FULL`.
Real registries can differ because their checks are structural and depend on defaults (Avro field defaults are the classic case), not because the idea of compatibility is intransitive.
This is the one place where the lab's model is simpler than the product, and it is a reason to prefer a `_TRANSITIVE` mode in production anyway: the cost is one more check per publish, and it removes a class of "each step was fine" regressions in structural checkers.

### Semantic versioning as the human encoding

SemVer 2.0.0 gives the rules the lab encodes.
A released version "MUST NOT be modified" and "Any modifications MUST be released as a new version" (item 3).
`PATCH` is for backward compatible bug fixes (item 6), `MINOR` is for new backward compatible functionality and "MUST be incremented if any public API functionality is marked as deprecated" (item 7), and `MAJOR` is for any backward incompatible change (item 8).
A pre-release has lower precedence than its normal version (item 9), build metadata "MUST be ignored when determining version precedence" (item 10), and precedence compares major, minor, and patch numerically, then pre-release identifiers left to right: numeric identifiers compare numerically, alphanumeric ones lexically in ASCII order, numeric ones sort below alphanumeric ones, and a longer identifier list wins when all earlier identifiers are equal (item 11).
The lab's `SemVer.key()` returns `(major, minor, patch, 0 if pre else 1, ids)` where each pre-release id is `(0, int, "")` or `(1, 0, text)`, which reproduces the spec's example chain `1.0.0-alpha < 1.0.0-alpha.1 < 1.0.0-alpha.beta < 1.0.0-beta < 1.0.0-beta.2 < 1.0.0-beta.11 < 1.0.0-rc.1 < 1.0.0` in a test, and `SemVer.parse` uses the official regular expression from semver.org, so `01.0.0`, `1.0`, `1.0.0-`, and `1.0.0-01` are rejected.
The regex must be applied with `re.fullmatch` and `re.ASCII`, because in Python `$` also matches before a trailing newline and `\d` matches non-ASCII digits; the draft lab used `re.match` and accepted `"1.0.0\n"`, which this verification fixed and pinned with a test.

SemVer says "declare a public API" (item 1) and does not say what a breaking change is.
That is the registry's job: `required_bump(old, new, direction)` returns `MAJOR` when the change violates the direction, `NONE` when the canonical JSON is identical, `PATCH` when the two languages are mutually contained (a `description` change), and `MINOR` otherwise (`schema_registry.py, required_bump`).
`Registry.check` then compares the declared bump (`version.bump_from(latest.version)`) to the needed bump and rejects an under-declared one; over-declaring is allowed because it is safe, only noisy.
Two policy choices are visible in the code and worth stating: the baseline for a publish is the latest stable version in the same major line, so a `1.x` backport after `2.0.0` is judged against `1.x` and not against `2.0.0` (`Registry._baseline`); and a pre-release is stored and ref-checked but exempt from the compatibility and consumer gates (`Registry.check` returns before either runs), because SemVer item 9 says it "might not satisfy the intended compatibility requirements".

Google makes the opposite choice for public APIs: "Google APIs must not expose minor or patch version numbers", a user sees `v1`, never `v1.4.2`, and "major versions are updated in place with minor/patch equivalent changes" (AIP-185, "Guidance", as of 2026-11).
Both are coherent.
A registry needs three numbers because it also versions artifacts (SDK packages) that consumers pin; a wire protocol needs one because a client cannot choose a minor version of a live server.
The note [[API-Versioning-Strategies-URI-Header-Media-Type-and-Channel-AIP-185]] owns the wire-level decision; this note owns the registry and package versions behind it.

### References are pins, and a pin graph is a DAG by construction

A schema that reuses another schema must say which version.
Confluent's model is a reference of "A name for the reference", "A subject for the referenced schema", and "A version of the referenced schema under that subject"; "Typically, you register the referenced schemas first", then register the referencing schema with those coordinates, and `GET /subjects/{subject}/versions/{version}/referencedby` lists the schemas that reference a version (Confluent Platform docs, "Schema references": "Confluent Platform 5.5.0 and later and Confluent Cloud fully support schema references", as of 2026-11).
JSON Schema 2020-12 is explicit that a reference is only an identifier: "The resolved URI produced by these keywords is not necessarily a network locator", and implementations "SHOULD NOT assume they should perform a network operation when they encounter a network-addressable URI" (JSON Schema Core 2020-12 Section 8.2.3).
"Direct References with `$ref`" resolve against the base URI and the resolution "is safe to perform on schema load" (Section 8.2.3.1).
That gives a registry room to define its own scheme.
The lab uses `registry:<subject>@<semver>`; `Registry.pins` rejects any `$ref` that is neither a local `#...` fragment nor an exact pin, and rejects a pin whose subject or version is not registered (`dangling $ref`).
Because a pin can only name a version that already exists, a cycle between subjects is unrepresentable, and a "latest" reference does not exist as an input.
Resolution inlines pins and local `#/$defs/...` references into one schema before containment runs (`Registry.resolve`, `Registry._inline`), because a change inside `address@1.1.0` changes what `user` accepts even though `user` itself is byte-identical.

The installed `referencing 0.37.0` shows the generic Python version of this design: `referencing.Registry` is an immutable `Mapping[URI, Resource]` whose `get_or_retrieve` crawls known resources and calls a retrieval hook for unknown URIs; its docstring says "Registries are immutable, and their methods return new instances of the registry with the additional resources added to them" (referencing 0.37.0 referencing/_core.py, Registry.get_or_retrieve).
The lab does not use it for pins because the registry already knows every legal target and a retrieval hook is exactly the "network operation" that a gate should not perform.

AIP-185 adds a constraint worth carrying into the registry: "A new major version of an API must not depend on a previous major version of the same API", and different versions "must be able to work at the same time within a single client application for a reasonable transition period".
In registry terms, `user@2.0.0` should not pin `address@1.x` unless the team accepts that retiring `address` 1.x now also retires `user` 2.x.

### The cascade: one change, a topological list of republishes

A new `address@1.1.0` does not change `user@1.0.0`, because that version pins `address@1.0.0`.
To ship the improvement, every dependent must be re-pinned, republished, and rebuilt, in an order where a dependency is published before anything that pins it.
`Registry.dependents(subject, version)` walks reverse pins transitively, and `Registry.plan_cascade(subject, version)` takes the affected subjects, repeatedly selects those whose own pins do not point at another still-unplanned affected subject (Kahn's algorithm over the latest entries), re-pins their latest schema with `_repin`, recomputes the bump from the resolved before and after schemas, and appends a `Planned(subject, version, schema, bump)` (`schema_registry.py, plan_cascade`).
The planner resolves against a scratch copy of the registry that receives each planned entry, because `order` pins the not-yet-published `user@1.1.0` and could not resolve against the real registry.
The lab's diamond (`order` pins both `user` and `address`; `user` pins `address`) plans `user` before `order`, and a breaking `address@2.0.0` yields `user@2.0.0` and `order@2.0.0`: a major bump propagates through every pin because the dependents' resolved schemas lost a required property.
Confluent's `referencedby` endpoint is the lookup half of this; the planning half is left to the caller.
Monorepo tools expose the same reverse-dependency question as a query: Bazel's query language has `rdeps(expr, expr)` and, in Sky Query mode, `allrdeps` (Bazel query language reference, as of 2026-11).
Release tools for JS monorepos package the planning half: Changesets "lets contributors declare how their changes should be released" and then handles "updating package versions, changelogs, and publishing", with a focus on "keeping packages that rely on each other up to date" (Changesets README, as of 2026-11).

### Consumer-driven gating: registering what a reader or writer relies on

Compatibility between consecutive versions is necessary and not sufficient.
A consumer may rely on a property that the schema never promised, or may have been written against version 1.0.0 and never upgraded.
The registry therefore holds `Consumer(name, subject, major, schema, role)`: the schema a downstream reads (`role="reader"`, requires `L(new) <= L(consumer)`) or writes (`role="writer"`, requires `L(consumer) <= L(new)`), pinned to a major line.
`Registry._consumer_reasons` evaluates each consumer on the subject whose `major` equals the new version's major, so a breaking publish as `2.0.0` does not touch a consumer pinned to major 1, which is the whole mechanism by which a new major protects deployed consumers.
Pact's `can-i-deploy` is the deployment-time sibling of the same idea: `pact-broker can-i-deploy --pacticipant Foo --version 24 --to-environment production` answers with exit code `0` ("yes") when "All required verification results are published and successful" and `1` ("no") otherwise, `record-deployment` tells the broker what is deployed where, and a "Dry run" mode shows the result while the exit code "is always successful", so a team can run the check before enforcing it (Pact docs, "Can I Deploy", as of 2026-11).
The distinction to keep: a registered reader schema is a declared need checked against schemas, while a Pact verification is an executed interaction checked against a running provider; the first is cheap and total over declared fields, the second catches semantic drift the schema cannot express (see [[Consumer-Driven-Contract-Testing-vs-Bi-Directional-Contract-Verification]]).

### Monorepo versus polyrepo: who owns the gate

In a monorepo the producer schema and every consumer live in one commit graph.
The gate can evaluate the post-commit world: for each registered consumer of a changed subject, take the changeset's updated consumer schema if it has one and check containment (`monorepo_gate(registry, Changeset(producers, consumers))`).
Nothing needs a version number to coordinate the change; the commit is the version, and a breaking change is legal if and only if the same commit repairs every consumer.
Google's monolithic repository is described as "a common source of truth for tens of thousands of developers" (Potvin and Levenberg, Communications of the ACM 59, 2016, pp. 78-87, abstract; the article body was not fetched, so no further claims are made from it).
Buf states the same logic for protobuf: the `WIRE` and `WIRE_JSON` categories suit the case where "all of your clients are in a monorepo", because you "want to determine who's depending on deprecated features by a broken build instead of at runtime" (Buf docs, "Rules and categories", `WIRE` and `WIRE_JSON` section, as of 2026-11).

A polyrepo has no shared commit.
Producer and consumers merge on their own schedules, so the registry replaces the commit graph: consumers register what they rely on, versions are immutable and pinned, a breaking change must be a new major, and old majors stay resolvable until a migration closes them.
The cost is the version matrix and the lag between a consumer's declaration and its deployment; the benefit is that nobody has to coordinate a flag day.

Three facts blunt the monorepo advantage.
First, a monorepo gate sees only the consumers inside the repository, and AIP-180 warns that its guidance "assumes that APIs are intended to be called from a range of consumers, written in multiple languages and with no control over how and when consumers update", while an API "only called by client code written by the same team as the API producer, or deployed in a way which can enforce updates" "should carefully consider its own compatibility requirements" (AIP-180, "Guidance", note paragraph, as of 2026-11).
Second, atomic source changes do not produce atomic deployments: during a rolling deploy two builds of the same service coexist and exchange messages, so wire compatibility between adjacent commits is still required inside a monorepo; Buf's `FILE` category (the default) protects generated code, `WIRE_JSON` protects encoded messages, and the docs call `WIRE_JSON` "the recommended minimum level".
Third, public SDKs and mobile apps are outside any commit graph.
The practical hybrid is a monorepo for internal subjects with the post-commit check, and the registry gate (with real versions and registered external consumers) for any subject that crosses the organization's boundary.

### Protobuf has the same problem with a different checker

For `.proto`, the detector is `buf breaking`, which "compares the current version of your Protobuf schema against a past version" that can be "a BSR module, a Git repository, a tarball, or a Buf image", for example `buf breaking --against '.git#branch=main'`.
It offers four categories from strictest to most lenient, `FILE` (default), `PACKAGE`, `WIRE_JSON`, and `WIRE`, and warns that `FILE` "is absolutely necessary for C++ and Python" because moving a type between files breaks generated imports there but not in Go (Buf docs, "Detecting breaking changes" and "Rules", as of 2026-11).
The deleted-enum-value example in the docs shows why: removing `ARENA_FOO` is "perfectly wire compatible, but all code that referred to `ARENA_FOO` then fails to compile".
That is AIP-180's source compatibility versus wire compatibility, and it is why a registry that publishes SDKs must run a generated-code check and not only a wire check.
[[Protobuf-Governance-Linting-and-Breaking-Change-Gates-with-Buf]] and [[Protobuf-Schema-Evolution-Invariants-Reserved-Tags-and-Unknown-Fields]] own the proto details; the pipeline in this note is format-agnostic.

### The automated SDK publish pipeline

The pipeline's contract is three properties.
It is deterministic: the same schema content yields the same artifact digest (`SdkArtifact.digest` is the entry's SHA-256).
It is idempotent: uploading an artifact whose name and version already exist with the same digest is a no-op (`PackageIndex.upload` returns `"unchanged"`).
It is immutable: the same name and version with a different digest is an error (`PublishRejected: ... already exists with a different digest`), mirroring SemVer item 3.
A re-run of a half-failed pipeline must converge, and it can only do so if step two of three is safe to repeat.
The real indexes enforce the same contract.
PyPI's upload handler treats a file as existing if its filename or BLAKE2-256 digest is already stored, returns `HTTPOk` when filename, SHA-256, and BLAKE2-256 all match, answers `400` "File already exists" otherwise, and rejects a filename "previously used by a file that has since been deleted" (warehouse `main` at commit `fc0d8e618f`, 2026-11-25, warehouse/forklift/legacy.py, `_is_duplicate_file` and `file_upload`).
npm is stricter about deletion: "Once `package@version` has been used, you can never use it again", "even if that package is unpublished", and `npm publish` "will fail if the package name and version combination already exists" (npm docs, "Unpublish policy" and `npm publish`, as of 2026-11).

Version spelling is the first portability problem.
PEP 440 public versions have the form `[N!]N(.N)*[{a|b|rc}N][.postN][.devN]`, and normalization accepts the spellings `alpha`, `beta`, `c`, `pre`, and `preview` for `a`, `b`, `rc`, `rc`, and `rc`; a missing pre-release number means `0` (PEP 440, "Public version identifiers" and "Normalization").
`SemVer.to_pep440` maps `alpha`, `beta`, and `rc` with an optional single numeric identifier (`1.0.0-rc.1` -> `1.0.0rc1`, `1.0.0-rc` -> `1.0.0rc0`) and raises for everything else (`1.0.0-x.7.z.92`, `1.0.0-rc.1.2`).
Build metadata is a second mismatch: SemVer ignores it in precedence, while PEP 440 local version labels (`+label`, letters, digits, and periods only) participate in ordering and "SHOULD NOT be used when publishing upstream projects to a public index server", so the lab's SDK step drops build metadata instead of mapping it.

Authentication is the second.
PyPI Trusted Publishing exchanges short-lived OpenID Connect identity tokens for a short-lived project-scoped API token, and "it's only valid for 15 minutes from time of creation", so no long-lived upload token sits in CI (PyPI docs, "Publishing to PyPI with a Trusted Publisher", as of 2026-11).
npm provenance needs `permissions: id-token: write`, a GitHub-hosted runner, and `npm publish --provenance`; with trusted publishing the attestations are generated without the flag, and the docs are explicit that provenance "does not guarantee the package has no malicious code", only a verifiable link to the source and build instructions (npm docs, "Generating provenance statements", as of 2026-11).
Buf's registry takes a different route that removes the publish step from consumers: the BSR "generates SDKs for every commit, not just commits on a module's default label", consumers install `npm install @buf/connectrpc_eliza.bufbuild_es`-style packages from their normal package manager, and they can pin the default label, another label, or "an exact commit ID, for reproducible builds" (Buf docs, "Consuming generated SDKs", as of 2026-11).
How to make the generated code itself idiomatic is the subject of [[Multi-Language-SDK-Engineering-Idiomatic-Generators-Retries-and-Pagination-Iterators]] and [[Generating-Typed-Async-SDKs-with-OpenAPI-Python-Client-and-OpenAPI-Generator]]; this note stops at "a correct, immutable, traceable package version exists".

### Where this sits in the governance estate

The gate is the enforcement point for decisions made elsewhere: what counts as breaking is set by the [[Running-an-API-Design-Review-Board-Lightweight-AIPs-and-Review-Checklists]], how a rule reaches hundreds of repositories without blocking delivery is [[Rolling-Out-Automated-API-Linting-Across-Hundreds-of-Repositories]], the service chassis that wires publish and check steps into every repository is [[Golden-Path-API-Service-Templates-and-Internal-Platform-Chassis]], the changelog derived from bump classes belongs to [[Public-Developer-Platform-Engineering-Sandboxes-Docs-and-Changelog-Automation]], and what to do when a `MAJOR` is unavoidable is [[Multi-Year-API-Migrations-Strangler-Fig-Proxies-and-Client-Telemetry-Tracking]].
Who owns a subject, and why the schema tends to mirror the org chart, is [[Socio-Technical-API-Ownership-Conways-Law-and-Domain-Boundary-Antipatterns]].
The OpenAPI diff tooling that feeds `required_bump` on real specs is [[Breaking-Change-Detection-and-Semantic-OpenAPI-Diffing]], and the three-way split between wire, source, and semantic compatibility is [[Compatibility-Taxonomy-Wire-Source-and-Semantic-Compatibility-AIP-180]].

## Numbers and limits

| Quantity | Value | Source or measurement |
|---|---|---|
| Confluent default compatibility mode | `BACKWARD` (non-transitive) | Confluent Platform docs, "Schema Evolution and Compatibility" (as of 2026-11) |
| Confluent schema reference parts | name, subject, version | Confluent Platform docs, "Schema references" (as of 2026-11) |
| Confluent schema normalization default | off | Confluent Platform docs, "Schema normalization" (as of 2026-11) |
| `serializer` setting `latest.compatibility.strict` | defaults to `true` (applies only with `use.latest.version=true`) | Confluent Platform docs, serdes configuration (as of 2026-11) |
| SemVer precedence ignores | build metadata | SemVer 2.0.0 item 10 |
| Buf breaking categories | 4: `FILE` (default), `PACKAGE`, `WIRE_JSON`, `WIRE` | Buf docs, "Detecting breaking changes" (as of 2026-11) |
| PyPI trusted-publisher token lifetime | 15 minutes | PyPI docs, "Publishing to PyPI with a Trusted Publisher" (as of 2026-11) |
| Compromised `tj-actions/changed-files` window | 2025-03-14 to 2025-03-15; more than 23,000 repositories affected; fixed in `v46.0.1` | GHSA-mrrh-fwg8-r2c3 (CVE-2025-30066) |
| Malicious `ua-parser-js` versions | `0.7.29`, `0.8.0`, `1.0.0`; fixed in `0.7.30`, `0.8.1`, `1.0.1` | GHSA-pjwm-rvh2-c87w (CVE-2021-4229) |
| `escapes(new, old)` on an object with 10 / 100 / 1000 string properties `p0000`... (new adds one property) | `10.7`-`13.0` / `90.9`-`116.8` / `973.7`-`1092.3` microseconds per call, about `1` microsecond per property | Re-measured by the verifier: median of 7 repeats of 50 `time.perf_counter` calls, two runs, `uv run --frozen python -I` in `labs/`, CPython `3.14.6`, macOS `27.3` arm64 (Darwin `27.3.0`), 2026-11 |
| SHA-256 of canonical JSON, the three old schemas | `4.0`-`4.1` / `24.6`-`26.4` / `238.7`-`269.1` microseconds per call; canonical size `292` / `2632` / `26032` bytes | Same method and machine |
| 100 consecutive publishes of a 100-property schema, `FORWARD` mode (`1.0.0`, then 99 `PATCH` publishes that change only `description`) | `47.4`-`49.7` ms total over two runs, about `0.5` ms per publish | Same machine, wall clock, one pass per run |
| Lab test run | `22 passed in 0.27s` | `uv run --frozen pytest ... -v`, CPython `3.14.6`, pytest `9.2.0`, macOS `27.3` arm64 |

The measured rows say the gate is linear in schema size and sub-millisecond for realistic schemas, so it belongs on the pull-request path and not in a nightly job.
They do not say anything about a production registry: the lab is in-memory and single-threaded, and a networked registry adds its own latency and an availability dependency (see Pitfalls).
Every measured number is two runs in one session on one machine; none is a benchmark, and the run-to-run spread is up to about 25 percent.

## Portability

| Dimension | Result | Evidence |
|---|---|---|
| CPython `3.14.6` (macOS `27.3` arm64) | 22 passed | Ran: `uv run --frozen pytest` from `labs/` (see Worked example) |
| CPython `3.12.16`, `3.13.18`, `3.14.10`, `3.15.2`, `3.15.2t` | Not run | Lab matrix checks were paused by the user's instruction of 2026-11-11; no claim is made |
| Dependency versions used | `jsonschema 4.26.0`, `referencing 0.37.0`, `pydantic 2.14.3`, `packaging 26.3` | Read from `importlib.metadata` in the pinned `labs/.venv`; `packaging` is a transitive dependency, not pinned in `pyproject.toml` |
| Servers (Uvicorn, Hypercorn, Granian) and HTTP/1.1, HTTP/2, HTTP/3 | Not applicable | The lab is an in-process library with no sockets; the contract check is independent of transport |
| Confluent compatibility semantics across formats | Differ between Avro, Protobuf, and JSON Schema | Confluent Platform docs: "Avro, Protobuf, and JSON Schema have different compatibility rules" |
| Confluent JSON Schema policies | `STRICT` (default) and `LENIENT`; `LENIENT` allows changes regardless of the content model | Confluent Platform docs, "JSON Schema with lenient policy" and the `LOGICAL` section (as of 2026-11) |
| Confluent checker source | structural diff over `Difference.Type`, not containment | `SchemaDiff.java` and `Difference.java` at release tag `v8.4.0` (the `OPEN_CONTENT_MODEL` type names exist from `v8.3.0` and the fixpoint loop from `v8.4.0`; `COMPATIBLE_CHANGES_STRICT` is already in `v8.2.0`, while `v8.0.0` has a single `COMPATIBLE_CHANGES` set and `UNOPEN` names) |
| `SemVer` to PEP 440 | only `alpha`/`beta`/`rc` pre-releases map; build metadata is dropped | Lab test `test_pep440_mapping_preserves_order_and_rejects_unmappable_pre_releases`; PEP 440 |
| Buf generated-code strictness | `FILE` required for C++ and Python, `PACKAGE` enough for Go | Buf docs, "Rules and categories" (as of 2026-11) |
| npm provenance | needs a supported cloud runner (GitHub Actions, GitLab CI/CD) | npm docs, "Generating provenance statements" |

The honest summary is one interpreter and no server matrix.
Confluent's checker and this lab agree on the open and closed content-model rows, which the lab asserts, but the lab is not a reimplementation of Confluent's `Difference.Type` set, and the two will diverge on constructs the lab refuses (`oneOf`, `pattern`, `if`).

## Worked example

The implementation is [implementation](../labs/src/api_labs/f22_api_governance_at_organizational_scale/schema_registry.py) and the test is [test](../labs/tests/f22_api_governance_at_organizational_scale/test_contract_governance_in_monorepos_vs_polyrepos_central_schema_registries.py).
The three load-bearing pieces follow as simplified excerpts of the real code.

Containment of two object schemas (the core of every verdict):

```python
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
```

The last loop is the open-content-model rule: a property the source never mentions may still carry any value, so it is compared as the empty schema `{}`.

The version-and-compatibility gate (simplified excerpt of `Registry.check`, with the consumer and transitive branches elided):

```python
def check(self, subject: str, version: SemVer, schema: Schema) -> list[str]:
    existing = [e for e in self.subjects.get(subject, []) if e.version.key() == version.key()]
    if existing:
        same = existing[0].digest == digest(schema)
        return [] if same else [f"{subject}@{version} is immutable and its content differs"]
    self.pins(schema)                      # dangling or unpinned $ref -> returned as reasons
    fresh = self.resolve(schema)           # inline pins and local $defs
    latest = self._baseline(subject, version)
    old = self.resolve(latest.schema)
    needed = required_bump(old, fresh, self.mode.direction)
    have = version.bump_from(latest.version)
    if _BUMP_RANK[have] < _BUMP_RANK[needed]:
        return [f"change needs a {needed} bump, got {have}"]
    return self._consumer_reasons(subject, version, fresh)
```

The idempotent index (simplified excerpt of `PackageIndex.upload`):

```python
def upload(self, artifact: SdkArtifact) -> Literal["uploaded", "unchanged"]:
    key = (artifact.name, artifact.version)
    if key not in self.files:
        self.files[key] = artifact.digest
        return "uploaded"
    if self.files[key] != artifact.digest:
        raise PublishRejected([f"{key[0]} {key[1]} already exists with a different digest"])
    return "unchanged"
```

Observed behavior, from one script run with `uv run --frozen python -I` in `labs/` on CPython `3.14.6` (re-captured byte for byte by the verifier, 2026-11) (a `FORWARD` registry holding `user@1.0.0` with required `id` and `email`; the new schema drops `email`; the `2.0.0` line prints the first 12 hex characters of the digest; the last line is a second registry in `Mode.NONE` with a registered reader `billing` that requires `id` and `email`):

```text
1.1.0 -> ['change needs a major bump, got minor: [\'forward: /email: required by the target but not guaranteed\', "forward: /email: type [\'array\', \'boolean\', \'integer\', \'null\', \'number\', \'object\'] is not accepted"]']
1.0.1 -> ['change needs a major bump, got patch: [\'forward: /email: required by the target but not guaranteed\', "forward: /email: type [\'array\', \'boolean\', \'integer\', \'null\', \'number\', \'object\'] is not accepted"]']
2.0.0 -> 16b2b12bbdb7
['breaks consumer billing: /email: required by the target but not guaranteed', "breaks consumer billing: /email: type ['array', 'boolean', 'integer', 'null', 'number', 'object'] is not accepted"]
```

The second reason per rejection is the open-content-model rule speaking: the new schema no longer mentions `email`, so an instance may carry `email` with any type, which the old string-typed `email` forbids.
The real `jsonschema` validator agrees with the verdicts in `test_every_backward_verdict_has_a_witness_the_real_validator_confirms`, for example `{"id": 1, "nick": 5}` is valid under the old open schema and invalid under the schema that adds `nick: string`.

Test run, captured once by the verifier after the regex fix with `uv run --frozen pytest tests/f22_api_governance_at_organizational_scale/test_contract_governance_in_monorepos_vs_polyrepos_central_schema_registries.py -v` from `labs/`, CPython `3.14.6`, pytest `9.2.0`, macOS `27.3` arm64 (test file path shortened to `T`):

```text
collected 22 items

T::test_semver_precedence_follows_the_spec_chain_and_ignores_build_metadata PASSED [  4%]
T::test_pep440_mapping_preserves_order_and_rejects_unmappable_pre_releases PASSED [  9%]
T::test_containment_reproduces_the_confluent_strict_json_schema_tables[open] PASSED [ 13%]
T::test_containment_reproduces_the_confluent_strict_json_schema_tables[closed] PASSED [ 18%]
T::test_narrowing_integer_to_a_subset_is_forward_only PASSED [ 22%]
T::test_every_backward_verdict_has_a_witness_the_real_validator_confirms[open-add-optional] PASSED [ 27%]
T::test_every_backward_verdict_has_a_witness_the_real_validator_confirms[closed-remove-optional] PASSED [ 31%]
T::test_every_backward_verdict_has_a_witness_the_real_validator_confirms[retype] PASSED [ 36%]
T::test_unsupported_keywords_and_recursive_refs_fail_closed PASSED [ 40%]
T::test_refs_must_be_exact_pins_to_published_versions PASSED [ 45%]
T::test_versions_are_immutable_and_identical_republish_is_a_noop PASSED [ 50%]
T::test_bump_class_follows_the_change_for_a_response_contract PASSED [ 54%]
T::test_registry_rejects_an_under_declared_bump_and_accepts_the_right_one PASSED [ 59%]
T::test_additive_change_needs_minor_and_documentation_change_needs_patch PASSED [ 63%]
T::test_consumer_pinned_to_a_major_blocks_a_breaking_publish_in_that_major_only PASSED [ 68%]
T::test_writer_consumer_blocks_a_publish_that_stops_accepting_what_it_sends PASSED [ 72%]
T::test_containment_is_transitive_so_transitive_modes_decide_the_same_way PASSED [ 77%]
T::test_cascade_repins_dependents_in_dependency_order_and_propagates_majors PASSED [ 81%]
T::test_prerelease_skips_the_compat_gate_but_not_ref_integrity PASSED [ 86%]
T::test_monorepo_gate_checks_the_post_commit_world_and_needs_no_versions PASSED [ 90%]
T::test_sdk_publish_is_idempotent_and_a_version_never_changes_its_digest PASSED [ 95%]
T::test_pydantic_generated_schemas_flow_through_the_gate PASSED [100%]

============================== 22 passed in 0.27s ==============================
```

The last test feeds `BaseModel.model_json_schema()` output from `pydantic 2.14.3` through the gate: a model with `nick: str | None = None` produces `"nick": {"anyOf": [{"type": "string"}, {"type": "null"}], "default": null, "title": "Nick"}` (observed in a probe run on the same machine), which exercises the `anyOf` and annotation paths, is accepted as `1.1.0` and rejected as `1.0.1`, and a model that drops `email` is rejected as `1.2.0` and accepted as `2.0.0`.

Known limits of the lab, none hidden by a test: pins are matched on SemVer precedence plus the exact build string, so a pin that differs from the stored version only in build metadata is reported as dangling; the consumer gate checks declared schemas only and not semantics; `additionalProperties` accepts booleans only; and the monorepo gate does not compute the affected set itself, it iterates all registered consumers.

## Pitfalls

> [!warning] Using the Kafka default `BACKWARD` for an HTTP response schema
> Trigger: a registry left on `BACKWARD` (Confluent's default) guards a schema whose producer is a server and whose consumers are deployed clients.
> Symptom: removing a required response field is accepted as a `MINOR`, because `BACKWARD` only asks that the new schema read old data; old clients then fail on the missing field.
> Lab: with `Registry(mode=Mode.BACKWARD)` the publish of `order@1.1.0` without `email` returned version `1.1.0`, and with `Mode.FORWARD` the same publish was rejected.
> Fix: choose the direction from the role (response `FORWARD`, request `BACKWARD`, read-modify-write `FULL`), per Confluent's own upgrade-order guidance, and set it per subject.

> [!warning] "Add an optional field" is not backward compatible in an open model
> Trigger: a schema without `additionalProperties: false` gains a typed optional property.
> Symptom: a registry in `BACKWARD` rejects a change the author believes is additive, or a registry in `FULL` rejects every additive change; the author weakens the mode to `NONE` to get unblocked.
> Cause: instances of the old schema may already carry that name with another type (Confluent strict policy, open content model: add optional is `FORWARD` only).
> Fix: decide open versus closed on purpose per subject; for request schemas that must grow, close the model or accept that additions are a `MINOR` under the response direction only.

> [!warning] Mutable references in the publish pipeline
> Trigger: a CI step references an action or a schema by a moving name (`latest`, a tag).
> Symptom: on 2025-03-14 and 2025-03-15 the `tj-actions/changed-files` tags `v1.0.0`, `v35.7.7-sec`, and `v44.5.1` were retroactively moved to malicious commit `0e58ed8671d6b60d0890c21b07f8835ace038e67`, and secrets printed to workflow logs in more than 23,000 repositories (GHSA-mrrh-fwg8-r2c3, CVE-2025-30066, fixed in `v46.0.1`).
> Fix: pin third-party actions to a full commit SHA, give the publish job its own minimal credentials, and treat registry references the same way: exact pins, never `latest` (`Registry.pins` rejects anything else).

> [!warning] Publishing is the credential-bearing step
> Trigger: a long-lived registry token is available to every CI job that can publish.
> Symptom: `ua-parser-js` shipped malware in three versions, `0.7.29`, `0.8.0`, and `1.0.0`, and the advisory says "Any computer that has this package installed or running should be considered fully compromised" and that its secrets should be rotated from a different computer (GHSA-pjwm-rvh2-c87w, CVE-2021-4229); the fix was new versions `0.7.30`, `0.8.1`, and `1.0.1`, because a published version is not edited.
> Fix: use Trusted Publishing (15-minute tokens on PyPI) or npm provenance, publish only from a protected branch, and remember that provenance proves where a package was built, not that it is benign.

> [!warning] Rewriting a published version
> Trigger: a pipeline rerun rebuilds `1.2.0` from changed inputs (a regenerated SDK, a bumped generator) and uploads again.
> Symptom: two consumers hold different bytes under the same version; or the index refuses the second upload and the release is stuck half-published.
> Lab: `PackageIndex.upload` accepts an identical digest as `"unchanged"` and raises on a different one; SemVer item 3 says modifications "MUST be released as a new version".
> Fix: make the build deterministic, hash the inputs, and have the pipeline fail loudly on a digest mismatch instead of overwriting.

> [!warning] Trusting the schema for semantic compatibility
> Trigger: the gate passes, and the meaning changed (a field's unit, a default's behavior, an ordering guarantee).
> Symptom: the registry reports `PATCH` or no change while clients break; AIP-180 names this "semantic compatibility" and notes it "can be tricky in practice".
> Fix: keep the registry for structure, add consumer-driven tests for behavior ([[Consumer-Driven-Contract-Testing-vs-Bi-Directional-Contract-Verification]]), and write the semantic promises into the schema description that a human reviewer must touch.

> [!warning] Version spellings that do not survive the target ecosystem
> Trigger: a SemVer pre-release such as `1.0.0-x.7.z.92` or a build string with a hyphen reaches a Python or npm packaging step.
> Symptom: `to_pep440` raises in the lab; in practice a publish step fails late, after the schema was already accepted.
> Fix: restrict pre-release identifiers to `alpha`, `beta`, and `rc` with one numeric part at the registry gate, so the failure happens before any artifact exists.

> [!warning] A checker that guesses
> Trigger: a gate that skips constructs it cannot analyze.
> Symptom: `pattern`, `oneOf`, or recursive `$ref` slips through and a breaking change ships.
> Lab: unsupported keywords and recursive `$ref` raise `UnsupportedSchema` and become rejections.
> Fix: fail closed, and widen the supported subset deliberately with a test that proves each new construct with a witness instance.

## Security and robustness

- Threat model: the registry is a high-value integrity target, because everything downstream (generated SDKs, validators, gateways) trusts what it serves; the attackers are a compromised CI job, a malicious dependency, a maintainer account takeover, and an insider with merge rights.
- Immutability is a security control, not just hygiene: a version bound to one digest means a consumer can pin, verify, and detect substitution; the lab refuses same-version republish with different content at both the registry (`is immutable and its content differs`) and the package index.
- Publish with the narrowest identity available: OIDC Trusted Publishing issues a project-scoped token valid for 15 minutes (PyPI docs), npm provenance links the package to its source and build through a Sigstore-signed attestation (npm docs); neither prevents a malicious change from being merged, so the review gate on the schema repository and the registry gate remain required.
- Pin everything that executes in the publish job by immutable reference (full commit SHA for actions, exact registry pins for schemas), and keep the publish job separate from jobs that run untrusted pull-request code.
- Input validation on the registry itself: schemas are untrusted input to a checker that recurses, so bound depth and size, refuse recursive references (the lab raises `UnsupportedSchema`), and never dereference a network URI (JSON Schema 2020-12 Core Section 8.2.3 says implementations "SHOULD NOT assume they should perform a network operation"), which also closes the server-side request forgery path that a `$ref` fetcher would open (OWASP API Security Top 10 2023, "API7:2023 - Server Side Request Forgery").
- Defense against the registry being down: Confluent's deserializer, even with `use.latest.version=true`, "still tries to fetch the schema for the message's schema ID", and fails with a schema-not-found error if the ID was deleted; so deleting a registered schema can fail deserialization of existing messages, and runtime consumers should cache fetched schemas and never depend on the registry for a request path that has no fallback.
- Authorization: separate "register consumer", "publish", and "delete" permissions per subject, because registering a consumer can only tighten the gate while publishing loosens it, and deletion is destructive; log every one with the identity and the digest.
- Do not use the compatibility gate as the only barrier for a security-relevant field: loosening a constraint (a larger `maxLength`, a removed `enum` value check) is "compatible" in the request direction and can still reopen an injection or authorization boundary; see OWASP API Security Top 10 2023, "API3:2023 - Broken Object Property Level Authorization", for why property-level changes need review beyond structure.

## The principal's view

The decision is not "monorepo or registry"; it is which subjects cross a boundary you do not control, and for those the answer is a registry with real versions and registered consumers, whatever the repository layout.
For internal subjects whose every consumer is in the same commit graph, a post-commit check (the lab's `monorepo_gate`) is simpler and strictly stronger: it needs no version, cannot be bypassed by an unregistered consumer, and turns a breaking change into one reviewable diff.
The trade-off is that the monorepo path assumes lockstep deployment, and rolling deploys, mobile apps, and queued messages break that assumption within hours, which is why the wire-compatibility rule survives even there.
The registry path buys independence and pays for it with a version matrix, a migration program for every `MAJOR`, and a new availability dependency.

Choose the compatibility direction per subject from the role, write it into the subject's metadata, and make `FULL_TRANSITIVE` the default for anything stored or retried, because stored data, message queues, and retries mean an old version can reappear long after the "latest" moved.
Choose open or closed content models deliberately: open models are what makes additive evolution cheap for response schemas, closed models are what makes request validation strict, and the two interact with the compatibility mode as the Confluent tables show.
Version the wire with a major number only if you want the Google model (AIP-185), and version the artifacts (schemas, SDKs) with full `SemVer`; keep the mapping between them in one place so a `v2` path and a `2.x` package cannot drift.

Buy rather than build the checker unless the format is unusual: Confluent's registry, `buf breaking`, and OpenAPI diff tools already encode years of edge cases, and this note's small containment checker exists to explain them, not to replace them.
Build the cascade and the SDK pipeline in your own repository, because those depend on your package indexes, your ownership model, and your release policy.
Choose a different paradigm when the contract is the data and not the interface: for event streams that must be replayed from the beginning, `BACKWARD_TRANSITIVE` on a registry is the standard answer (Confluent: "best practice for Protobuf is to use `BACKWARD_TRANSITIVE`"), and for a single team that owns both sides and deploys atomically, none of this is worth the operational cost.

The organizational failure mode is a gate that is right and slow.
Measure time from "publish requested" to "SDK available"; with the lab's costs the gate itself is under a millisecond, so every minute beyond that is review, cascade, or CI queueing, and those are the parts to fix.

## Interview questions

> [!question] L5: Why is adding an optional property to a JSON Schema not automatically backward compatible?
>
> > [!success]- Answer
> > In an open content model the old schema already accepts that property name with any value.
> > A new schema that constrains it, for example to a string, rejects instances such as `{"id": 1, "nick": 5}` that the old schema accepted.
> > Backward compatibility means every old instance is valid under the new schema, so the change fails it.
> > Confluent's strict-policy table for the open content model lists "Add optional field" as forward compatible only; in a closed model (`additionalProperties: false`) it is backward compatible.
> >
> > Follow-up: What changes if the new property is added with no type constraint?

> [!question] L5: What does each `SemVer` component promise, and which one does a build-metadata suffix change?
>
> > [!success]- Answer
> > `PATCH` is backward compatible bug fixes, `MINOR` is new backward compatible functionality (and deprecation), `MAJOR` is any backward incompatible change.
> > Build metadata after `+` is ignored when determining precedence, so `1.0.0+a` and `1.0.0+b` have the same precedence.
> > A released version must never be modified; a fix is a new version.
> >
> > Follow-up: Where does `1.0.0-rc.1` sort relative to `1.0.0` and `1.0.0-beta.11`?

> [!question] L5: When a response schema is registered under Confluent's default mode, which direction does the gate check, and is it the right one?
>
> > [!success]- Answer
> > The default is `BACKWARD`: consumers using the new schema can read data written with the old schema.
> > For an HTTP response the server upgrades first and old clients keep reading new responses, so the needed direction is `FORWARD` (new data readable by old consumers).
> > The default exists so Kafka consumers can rewind to the start of a topic.
> >
> > Follow-up: Which mode covers a resource that clients read and write back with `PUT`?

> [!question] L6: Predict the output.
> ```python
> old = {"type": "object", "properties": {"id": {"type": "integer"}}, "required": ["id"]}
> new = {**old, "properties": {**old["properties"], "nick": {"type": "string"}}}
> print(required_bump(old, new, "forward"), required_bump(old, new, "backward"), required_bump(old, new, "full"))
> ```
>
> > [!success]- Answer
> > It prints `minor major major` (run in the lab on CPython `3.14.6`).
> > Under `forward` the new schema is contained in the old one (the old schema accepts any `nick`), but the old schema is not contained in the new one, so the languages are not equal and the bump is `minor`.
> > Under `backward` the old instance `{"id": 1, "nick": 5}` is not valid under the new schema, so it is `major`.
> > `full` requires both directions and fails on the backward half.
> >
> > Follow-up: How does the output change if both schemas add `"additionalProperties": false`?

> [!question] L6: Debug this API: the registry for `order` is in `BACKWARD` mode, a PR removes the required `email` field from the response schema, the gate accepts it as `1.1.0`, and mobile clients crash.
>
> > [!success]- Answer
> > The gate answered the wrong question.
> > `BACKWARD` asks whether the new schema accepts old data, and it does: an open schema with no `email` accepts any old order.
> > The clients are old readers of new data, which is the `FORWARD` question, and the lab rejects the same publish under `Mode.FORWARD` because `email` is required by the old schema and not guaranteed by the new one.
> > Fix the mode per subject (response `FORWARD` or `FULL`), register the mobile app as a reader consumer pinned to major `1`, and require `2.0.0` for the removal.
> >
> > Follow-up: What would the mobile team need to register so the gate also protects a field they rely on but the schema never promised?

> [!question] L6: Why are `$ref`s in a registry exact pins to published versions, and what does the registry gain?
>
> > [!success]- Answer
> > A pin can only name a version that already exists, so dangling references are rejected at publish and a cycle between subjects cannot be created.
> > A resolved, pinned schema never changes under a consumer, so SDK builds are reproducible.
> > JSON Schema 2020-12 treats a `$ref` URI as an identifier and says implementations should not assume a network fetch, so a registry-defined scheme such as `registry:subject@1.2.0` is conformant.
> > The cost is the cascade: every dependent must be re-pinned and republished when a dependency changes.
> >
> > Follow-up: In what order must the cascade republish `user` and `order` when `order` pins both `user` and `address` and `user` pins `address`?

> [!question] L6: How should a rerun behave when your SDK publish job failed after uploading to PyPI but before tagging the release?
>
> > [!success]- Answer
> > It must converge without side effects: rebuild deterministically, compute the digest, and treat an identical name, version, and digest as success.
> > A different digest under the same version must fail, because a version must stay bound to one artifact and consumers may already hold the first one (lab: `PackageIndex.upload` returns `"unchanged"` or raises; PyPI behaves the same way, returning `200` for a byte-identical file and `400` "File already exists" for changed content; the warehouse source notes that `twine upload --skip-existing` keys on that message, so a rerun that uses it must compare digests itself or it will skip a changed file silently).
> > The tagging step then runs.
> > If the build is not deterministic, fix that instead of overwriting.
> >
> > Follow-up: Which SemVer rule states the immutability requirement?

> [!question] L7+: Where do you put the gate in a 300-service company that is half monorepo and half polyrepo?
>
> > [!success]- Answer
> > Split by who can see the consumers.
> > Subjects whose consumers are all inside one commit graph get a post-commit check that evaluates the changed producer against the updated consumers, with no version needed.
> > Subjects consumed across repositories, by external clients, or by mobile apps get the registry gate with immutable versions, registered consumers pinned to a major, and a migration program for each `MAJOR`.
> > Keep wire compatibility everywhere, because rolling deploys make adjacent commits coexist even inside a monorepo.
> > AIP-180 says the same: its guidance assumes consumers the producer cannot control, and an API with a limited, controllable set of consumers "should carefully consider its own compatibility requirements".
> >
> > Follow-up: What do you do about a subject that starts internal and later becomes public?

> [!question] L7+: Argue for or against exposing `MINOR` and `PATCH` numbers on a public API.
>
> > [!success]- Answer
> > Against, for the wire: a client cannot choose a minor version of a live server, so the extra numbers carry no choice, and AIP-185 requires Google APIs to expose only the major version while updating minor and patch changes in place.
> > For, for artifacts: SDK and schema packages are pinned by consumers, so the three numbers drive dependency resolution, changelogs, and security advisories.
> > The principal's answer is both, with one mapping from the major in the path to the major of the package line.
> >
> > Follow-up: What breaks if `v2` of an API depends on types from `v1`?

> [!question] L7+: Why can a sound containment checker make `FORWARD_TRANSITIVE` redundant, and why should you still use a transitive mode?
>
> > [!success]- Answer
> > Language containment is transitive, so if each adjacent pair is contained, the whole chain is.
> > Real registry checkers are structural diffs that depend on defaults, so adjacent compatibility does not always imply compatibility with an older version.
> > Stored data and retries mean old versions reappear, so checking against all versions is a cheap defense against checker blind spots.
> >
> > Follow-up: Which kind of data in your system makes old versions reappear?

## Related

Prerequisites: [[Golden-Path-API-Service-Templates-and-Internal-Platform-Chassis]]

Next: [[Multi-Year-API-Migrations-Strangler-Fig-Proxies-and-Client-Telemetry-Tracking]]

See also: [[02-Programming-Languages/Python/Python-Backend-Interview-Prep/08-Microservices-and-Messaging]]

See also: [[Additive-Schema-Evolution-and-Tolerant-Reader-Patterns]], [[Anatomy-of-Breaking-Changes-in-HTTP-and-JSON-APIs]], [[Compatibility-Taxonomy-Wire-Source-and-Semantic-Compatibility-AIP-180]], [[API-Versioning-Strategies-URI-Header-Media-Type-and-Channel-AIP-185]], [[Breaking-Change-Detection-and-Semantic-OpenAPI-Diffing]], [[Consumer-Driven-Contract-Testing-vs-Bi-Directional-Contract-Verification]], [[Protobuf-Governance-Linting-and-Breaking-Change-Gates-with-Buf]], [[Protobuf-Schema-Evolution-Invariants-Reserved-Tags-and-Unknown-Fields]], [[Generating-Typed-Async-SDKs-with-OpenAPI-Python-Client-and-OpenAPI-Generator]], [[Multi-Language-SDK-Engineering-Idiomatic-Generators-Retries-and-Pagination-Iterators]], [[Running-an-API-Design-Review-Board-Lightweight-AIPs-and-Review-Checklists]], [[Rolling-Out-Automated-API-Linting-Across-Hundreds-of-Repositories]], [[Public-Developer-Platform-Engineering-Sandboxes-Docs-and-Changelog-Automation]], [[Socio-Technical-API-Ownership-Conways-Law-and-Domain-Boundary-Antipatterns]]

- Lab: `labs/tests/f22_api_governance_at_organizational_scale/test_contract_governance_in_monorepos_vs_polyrepos_central_schema_registries.py`

## Further reading

- [Semantic Versioning 2.0.0](https://semver.org/spec/v2.0.0.html): the eleven rules and the official regular expression; items 3, 8, 9, 10, and 11 are the ones a registry encodes.
- [Confluent Schema Evolution and Compatibility](https://docs.confluent.io/platform/current/schema-registry/fundamentals/schema-evolution.html): the mode definitions, the upgrade-order consequences, and the JSON Schema open and closed content-model tables.
- [Confluent Schema Registry serdes and references](https://docs.confluent.io/platform/current/schema-registry/fundamentals/serdes-develop/index.html): subjects, schema references, normalization, and the `latest.compatibility.strict` behavior.
- [Confluent `SchemaDiff.java`](https://raw.githubusercontent.com/confluentinc/schema-registry/v8.4.0/json-schema-provider/src/main/java/io/confluent/kafka/schemaregistry/json/diff/SchemaDiff.java) and [`Difference.java`](https://raw.githubusercontent.com/confluentinc/schema-registry/v8.4.0/json-schema-provider/src/main/java/io/confluent/kafka/schemaregistry/json/diff/Difference.java): how a production JSON Schema checker enumerates change types and handles recursive cycles.
- [JSON Schema 2020-12 Core](https://json-schema.org/draft/2020-12/json-schema-core): Section 8.2.3 on references as identifiers, and Section 8.2.4 on `$defs`.
- [AIP-180 Backwards compatibility](https://google.aip.dev/180): source, wire, and semantic compatibility, and the scope caveat.
- [AIP-185 API Versioning](https://google.aip.dev/185): why a public API exposes a major version only.
- [Buf breaking change detection](https://buf.build/docs/breaking/) and [rules](https://buf.build/docs/breaking/rules/): the four categories and when each fits a monorepo or a public API.
- [Buf generated SDKs](https://buf.build/docs/bsr/generated-sdks/): per-commit SDK generation and exact-commit pinning.
- [Pact Can I Deploy](https://docs.pact.io/pact_broker/can_i_deploy): the deployment-time consumer gate.
- [PEP 440](https://peps.python.org/pep-0440/): the Python version scheme that SDK versions must map into.
- [PyPI Trusted Publishers](https://docs.pypi.org/trusted-publishers/) and [npm provenance](https://docs.npmjs.com/generating-provenance-statements): short-lived, attested publishing.
- [GHSA-mrrh-fwg8-r2c3](https://api.github.com/advisories/GHSA-mrrh-fwg8-r2c3) and [GHSA-pjwm-rvh2-c87w](https://api.github.com/advisories/GHSA-pjwm-rvh2-c87w): two primary records of what a compromised publish path costs.
