"""Unit tests that re-derive the OpenAPI 3.0/3.1/3.2 and JSON Schema 2020-12 reference tables."""

from __future__ import annotations

import pytest

from api_labs.f27_reference.syntax_reference import (
    DOC_ROWS,
    KEYWORDS,
    LOGICAL_OBJECTS,
    PATCH,
    SCHEMA_ROWS,
    SEMANTICS,
    VERSIONS,
    DocRow,
    SchemaRow,
    Semantic,
    Version,
    base_document,
    bundled_schema_id,
    catalog_keywords,
    doc_row_support,
    embed,
    feature_set,
    field_delta,
    metaschema_keywords,
    object_fields,
    semantic_verdict,
    spec_errors,
    tree_validity,
    verdicts,
)


def _doc_id(row: DocRow) -> str:
    return row.construct


def _schema_id(row: SchemaRow) -> str:
    return row.construct


def _semantic_id(case: Semantic) -> str:
    return case.name


def _instances(row: SchemaRow) -> list[object]:
    return [instance for instance, _ in row.probes]


def _expected(row: SchemaRow) -> tuple[bool, ...]:
    return tuple(valid for _, valid in row.probes)


@pytest.mark.unit
@pytest.mark.parametrize("version", VERSIONS)
def test_base_document_is_valid_in_every_feature_set(version: Version) -> None:
    document = base_document(version)
    assert document["openapi"] == PATCH[version]
    assert spec_errors(document) == ()


@pytest.mark.unit
def test_feature_set_reads_major_minor_and_ignores_the_patch() -> None:
    assert feature_set({"openapi": "3.0.4"}) == "3.0"
    assert feature_set({"openapi": "3.1.0"}) == "3.1"
    assert feature_set({"openapi": "3.2.1"}) == "3.2"
    with pytest.raises(ValueError, match="unsupported openapi version"):
        feature_set({"openapi": "2.0"})


@pytest.mark.unit
@pytest.mark.parametrize("row", DOC_ROWS, ids=_doc_id)
def test_document_row_is_accepted_exactly_where_the_table_says(row: DocRow) -> None:
    assert doc_row_support(row) == row.accepted_by


@pytest.mark.unit
def test_embed_deep_copies_the_fragment() -> None:
    row = next(r for r in DOC_ROWS if r.construct == "tag kind and parent")
    document = embed("3.2", row.placement, row.fragment)
    document["tags"][0]["name"] = "mutated"
    assert row.fragment[0]["name"] == "a"


@pytest.mark.unit
def test_an_omitted_paths_object_is_removed_not_emptied() -> None:
    row = next(r for r in DOC_ROWS if r.construct == "paths omitted")
    for version in VERSIONS:
        assert "paths" not in embed(version, row.placement, row.fragment)
    assert any("paths" in error for error in spec_errors(embed("3.0", row.placement, row.fragment)))


@pytest.mark.unit
@pytest.mark.parametrize("row", SCHEMA_ROWS, ids=_schema_id)
def test_native_snippets_validate_and_behave_as_probed(row: SchemaRow) -> None:
    if row.oas30 is not None:
        assert spec_errors(embed("3.0", "schema", row.oas30)) == ()
        assert verdicts("3.0", row.oas30, _instances(row)) == _expected(row)
    assert row.oas31 is not None
    for version in ("3.1", "3.2"):
        assert spec_errors(embed(version, "schema", row.oas31)) == ()
        assert verdicts(version, row.oas31, _instances(row)) == _expected(row)


@pytest.mark.unit
@pytest.mark.parametrize("row", SCHEMA_ROWS, ids=_schema_id)
def test_31_spelling_is_rejected_by_the_30_meta_schema(row: SchemaRow) -> None:
    assert row.oas31 is not None
    rejected = bool(spec_errors(embed("3.0", "schema", row.oas31)))
    assert rejected is row.rejected_by_30


@pytest.mark.unit
@pytest.mark.parametrize("row", [r for r in SCHEMA_ROWS if r.oas30 is not None], ids=_schema_id)
def test_30_spelling_changes_behavior_under_the_31_keyword_set_where_flagged(
    row: SchemaRow,
) -> None:
    assert row.oas30 is not None
    same = verdicts("3.1", row.oas30, _instances(row)) == _expected(row)
    assert (not same) is row.inert_in_31


@pytest.mark.unit
def test_nullable_is_accepted_by_a_31_document_yet_does_nothing() -> None:
    nullable = {"type": "string", "nullable": True}
    assert spec_errors(embed("3.1", "schema", nullable)) == ()
    assert spec_errors(embed("3.2", "schema", nullable)) == ()
    assert verdicts("3.0", nullable, [None]) == (True,)
    assert verdicts("3.1", nullable, [None]) == (False,)
    assert verdicts("3.2", nullable, [None]) == (False,)


@pytest.mark.unit
def test_boolean_exclusive_bound_is_a_31_meta_schema_error_and_a_silent_wrong_answer() -> None:
    legacy = {"type": "number", "minimum": 0, "exclusiveMinimum": True}
    errors = spec_errors(embed("3.1", "schema", legacy))
    assert errors == ("True is not of type 'number'",)
    assert verdicts("3.0", legacy, [0.5]) == (True,)
    assert verdicts("3.1", legacy, [0.5]) == (False,)


@pytest.mark.unit
def test_example_is_still_accepted_in_31_and_32_but_examples_is_not_in_30() -> None:
    assert spec_errors(embed("3.1", "schema", {"type": "string", "example": "a"})) == ()
    assert spec_errors(embed("3.2", "schema", {"type": "string", "example": "a"})) == ()
    assert spec_errors(embed("3.0", "schema", {"type": "string", "examples": ["a"]})) != ()


@pytest.mark.unit
@pytest.mark.parametrize("vocabulary", sorted(KEYWORDS))
def test_keyword_catalog_equals_the_published_vocabulary_meta_schema(vocabulary: str) -> None:
    assert catalog_keywords(vocabulary) == metaschema_keywords(vocabulary)


@pytest.mark.unit
def test_the_catalog_counts_fifty_seven_keywords_with_unique_names() -> None:
    names = [keyword.name for keywords in KEYWORDS.values() for keyword in keywords]
    assert len(names) == 57
    assert len(set(names)) == 57
    assert {keyword.kind for keywords in KEYWORDS.values() for keyword in keywords} == {
        "identifier",
        "reserved",
        "applicator",
        "assertion",
        "annotation",
    }
    sections = {k.section.split()[0] for keywords in KEYWORDS.values() for k in keywords}
    assert sections == {"Core", "Validation"}


@pytest.mark.unit
@pytest.mark.parametrize("case", SEMANTICS, ids=_semantic_id)
def test_semantic_case_gets_the_verdict_the_specification_requires(case: Semantic) -> None:
    assert semantic_verdict(case) is case.valid


@pytest.mark.unit
def test_format_becomes_an_assertion_only_when_a_format_checker_is_supplied() -> None:
    case = next(c for c in SEMANTICS if c.name == "format is an annotation by default")
    assert semantic_verdict(case) is True
    assert semantic_verdict(case, assert_formats=True) is False


@pytest.mark.unit
def test_dynamic_ref_lets_the_strict_schema_close_children_but_a_static_ref_does_not() -> None:
    nested_extra = {"data": 1, "children": [{"data": 2, "oops": 3}]}
    root_extra = {"data": 1, "oops": 1}
    assert tree_validity(nested_extra, dynamic=True) is False
    assert tree_validity(nested_extra, dynamic=False) is True
    assert tree_validity(root_extra, dynamic=False) is False
    assert tree_validity({"data": 1, "children": [{"data": 2}]}, dynamic=True) is True


@pytest.mark.unit
def test_bundled_meta_schema_iterations_are_pinned_and_older_than_the_latest_published() -> None:
    assert bundled_schema_id("3.0") == "https://spec.openapis.org/oas/3.0/schema/2021-09-28"
    assert bundled_schema_id("3.1") == "https://spec.openapis.org/oas/3.1/schema/2022-10-07"
    assert bundled_schema_id("3.2") == "https://spec.openapis.org/oas/3.2/schema/2025-11-23"


@pytest.mark.unit
def test_bundled_31_schema_calls_the_link_server_field_body() -> None:
    server = {"url": "https://example.com"}
    with_server = {"operationId": "listItems", "server": server}
    with_body = {"operationId": "listItems", "body": server}
    assert spec_errors(embed("3.1", "link", with_server)) != ()
    assert spec_errors(embed("3.1", "link", with_body)) == ()
    assert spec_errors(embed("3.0", "link", with_server)) == ()
    assert spec_errors(embed("3.2", "link", with_server)) == ()
    assert spec_errors(embed("3.2", "link", with_body)) != ()


_ADDED_30_TO_31 = {
    "info": {"summary"},
    "license": {"identifier"},
    "components": {"pathItems"},
    "reference": {"description", "summary"},
    "link": {"body"},
}
_REMOVED_30_TO_31 = {
    "path-item": {"$ref"},
    "link": {"server"},
    "header": {"allowEmptyValue", "allowReserved"},
}
_ADDED_31_TO_32 = {
    "server": {"name"},
    "components": {"mediaTypes"},
    "path-item": {"$ref", "additionalOperations", "query"},
    "media-type": {"description", "itemEncoding", "itemSchema", "prefixEncoding"},
    "encoding": {"encoding", "itemEncoding", "prefixEncoding"},
    "response": {"summary"},
    "link": {"server"},
    "tag": {"kind", "parent", "summary"},
    "example": {"dataValue", "serializedValue"},
    "oauth-flows": {"deviceAuthorization"},
    "security-scheme": {"deprecated", "oauth2MetadataUrl"},
}
_REMOVED_31_TO_32 = {"link": {"body"}}


@pytest.mark.unit
@pytest.mark.parametrize("logical", LOGICAL_OBJECTS)
def test_field_delta_30_to_31_matches_the_recorded_table(logical: str) -> None:
    added, removed = field_delta("3.0", "3.1", logical)
    assert added == _ADDED_30_TO_31.get(logical, set())
    assert removed == _REMOVED_30_TO_31.get(logical, set())


@pytest.mark.unit
@pytest.mark.parametrize("logical", LOGICAL_OBJECTS)
def test_field_delta_31_to_32_matches_the_recorded_table(logical: str) -> None:
    added, removed = field_delta("3.1", "3.2", logical)
    assert added == _ADDED_31_TO_32.get(logical, set())
    assert removed == _REMOVED_31_TO_32.get(logical, set())


@pytest.mark.unit
def test_path_item_operations_grow_from_eight_methods_to_nine_plus_a_map() -> None:
    methods = {"get", "put", "post", "delete", "options", "head", "patch", "trace"}
    assert methods <= object_fields("3.0", "path-item")
    assert methods <= object_fields("3.1", "path-item")
    assert methods <= object_fields("3.2", "path-item")
    assert "query" not in object_fields("3.1", "path-item")
    assert "query" in object_fields("3.2", "path-item")
    assert "additionalOperations" in object_fields("3.2", "path-item")


@pytest.mark.unit
def test_every_logical_object_resolves_to_a_non_empty_field_set_except_the_30_reference() -> None:
    for version in VERSIONS:
        for logical in LOGICAL_OBJECTS:
            fields = object_fields(version, logical)
            assert fields, (version, logical)
    assert object_fields("3.0", "reference") == {"$ref"}


@pytest.mark.unit
def test_security_scheme_fields_union_the_four_30_scheme_definitions() -> None:
    fields = object_fields("3.0", "security-scheme")
    assert {"type", "name", "in", "scheme", "bearerFormat", "flows", "openIdConnectUrl"} <= fields
