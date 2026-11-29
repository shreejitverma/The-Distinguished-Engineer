"""Unit tests for streaming partial JSON validation using experimental_allow_partial."""

from typing import TypedDict

import pytest
from pydantic import BaseModel, TypeAdapter, ValidationError

from api_labs.f21_ai_and_llm_api_engineering import (
    streaming_partial_json_validation_in_pydantic_v2_experimental_allow_partial as stream_engine,
)


class CatalogItem(BaseModel):
    id: int
    name: str
    price: float = 0.0


class CatalogState(TypedDict, total=False):
    title: str
    items: list[CatalogItem]


class ArticleState(TypedDict, total=False):
    title: str
    summary: str
    views: int
    published: bool


class NestedModel(BaseModel):
    query: str = ""
    items: list[CatalogItem] = []


@pytest.mark.unit
def test_streaming_partial_json_trailing_strings_progressive() -> None:
    """Verifies progressive structured updates as incomplete tokens stream in."""
    chunks = [
        '{"title": "Sum',
        'mer Sale 2026", "it',
        'ems": [{"id": 1, "name": "Shirt',
        '", "price": 29.99}, {"id": 2, "name": "Sho',
        'es", "price": 89.50}]}',
    ]

    states: list[CatalogState] = list(
        stream_engine.stream_partial_json(
            chunks,
            CatalogState,
            partial_mode="trailing-strings",
        )
    )

    assert len(states) == 5
    assert states[0] == {"title": "Sum"}
    assert states[1] == {"title": "Summer Sale 2026"}
    assert states[2] == {
        "title": "Summer Sale 2026",
        "items": [CatalogItem(id=1, name="Shirt", price=0.0)],
    }
    assert states[3] == {
        "title": "Summer Sale 2026",
        "items": [
            CatalogItem(id=1, name="Shirt", price=29.99),
            CatalogItem(id=2, name="Sho", price=0.0),
        ],
    }
    assert states[4] == {
        "title": "Summer Sale 2026",
        "items": [
            CatalogItem(id=1, name="Shirt", price=29.99),
            CatalogItem(id=2, name="Shoes", price=89.50),
        ],
    }


@pytest.mark.unit
def test_streaming_partial_json_mode_comparison_on_vs_trailing_strings() -> None:
    """Demonstrates that 'on' drops unclosed strings, whereas 'trailing-strings' includes them."""
    partial_chunk = '{"title": "Breaking News", "summary": "An earthquake has occ'

    adapter = TypeAdapter(ArticleState)

    res_on = adapter.validate_json(partial_chunk, experimental_allow_partial="on")
    assert res_on == {"title": "Breaking News"}
    assert "summary" not in res_on

    res_trailing = adapter.validate_json(
        partial_chunk, experimental_allow_partial="trailing-strings"
    )
    assert res_trailing == {
        "title": "Breaking News",
        "summary": "An earthquake has occ",
    }


@pytest.mark.unit
def test_streaming_partial_json_strict_off_fails_on_incomplete() -> None:
    """Confirms that experimental_allow_partial='off' rejects truncated JSON with json_invalid."""
    adapter = TypeAdapter(ArticleState)
    incomplete_json = '{"title": "Unfinished'

    with pytest.raises(ValidationError) as exc_info:
        adapter.validate_json(incomplete_json, experimental_allow_partial=False)

    errors = exc_info.value.errors()
    assert len(errors) == 1
    assert errors[0]["type"] == "json_invalid"
    assert "EOF while parsing a string" in errors[0]["msg"]


@pytest.mark.unit
def test_streaming_partial_json_list_of_models_error_suppression_on_last() -> None:
    """Verifies that TypeAdapter(list[Item]) suppresses errors only on the final element."""
    adapter = TypeAdapter(list[CatalogItem])

    # Element 1 is cut off mid-definition: {"id": 2
    stream_mid_element = '[{"id": 1, "name": "Apple"}, {"id": 2'
    parsed = adapter.validate_json(stream_mid_element, experimental_allow_partial=True)
    # The last element {"id": 2} is missing required 'name', so it is suppressed/omitted
    assert parsed == [CatalogItem(id=1, name="Apple", price=0.0)]

    # When trailing-strings is used and name is partially provided:
    stream_with_partial_name = '[{"id": 1, "name": "Apple"}, {"id": 2, "name": "Ban'
    parsed_trailing = adapter.validate_json(
        stream_with_partial_name, experimental_allow_partial="trailing-strings"
    )
    assert parsed_trailing == [
        CatalogItem(id=1, name="Apple", price=0.0),
        CatalogItem(id=2, name="Ban", price=0.0),
    ]


@pytest.mark.unit
def test_streaming_partial_json_split_multibyte_utf8() -> None:
    """Ensures buffer handles multi-byte UTF-8 code points split across chunk boundaries."""
    buffer: stream_engine.StreamingJSONBuffer[ArticleState] = stream_engine.StreamingJSONBuffer(
        ArticleState, partial_mode="trailing-strings"
    )

    # U+20AC (EURO SIGN) encodes as b'\xe2\x82\xac'.
    chunk1 = b'{"summary": "Price: 15\xe2\x82'
    chunk2 = b'\xac special"}'

    state1 = buffer.feed(chunk1)
    # The incomplete 2 bytes of the 3-byte Euro sign are truncated by jiter's partial decoder
    assert state1 is not None
    assert state1 == {"summary": "Price: 15"}

    state2 = buffer.feed(chunk2)
    assert state2 is not None
    assert state2 == {"summary": "Price: 15\u20ac special"}


@pytest.mark.unit
def test_streaming_partial_json_incomplete_primitive_tokens() -> None:
    """Verifies that incomplete primitive literals (bool, null, numbers) omit until recognized."""
    adapter = TypeAdapter(ArticleState)

    # Incomplete boolean 'tru'
    assert adapter.validate_json(
        '{"title": "Doc", "published": tru', experimental_allow_partial="trailing-strings"
    ) == {"title": "Doc"}

    # Completed boolean 'true'
    assert adapter.validate_json(
        '{"title": "Doc", "published": true', experimental_allow_partial="trailing-strings"
    ) == {"title": "Doc", "published": True}

    # Incomplete float '-' or '3.'
    class NumericState(TypedDict, total=False):
        score: float

    num_adapter = TypeAdapter(NumericState)
    assert (
        num_adapter.validate_json('{"score": -', experimental_allow_partial="trailing-strings")
        == {}
    )
    assert (
        num_adapter.validate_json('{"score": 3.', experimental_allow_partial="trailing-strings")
        == {}
    )
    assert num_adapter.validate_json(
        '{"score": 3.14', experimental_allow_partial="trailing-strings"
    ) == {"score": 3.14}


@pytest.mark.unit
def test_streaming_partial_json_non_last_element_type_error_raises() -> None:
    """Verifies that schema validation failures in non-last elements are NOT suppressed."""
    adapter = TypeAdapter(list[CatalogItem])

    # Element 0 has an invalid type ('not_an_int')
    corrupted_stream = '[{"id": "not_an_int", "name": "First"}, {"id": 2, "name": "Sec'

    with pytest.raises(ValidationError) as exc_info:
        adapter.validate_json(corrupted_stream, experimental_allow_partial="trailing-strings")

    errors = exc_info.value.errors()
    assert any(err["loc"] == (0, "id") for err in errors)


@pytest.mark.unit
def test_streaming_partial_json_corrupted_syntax_raises() -> None:
    """Confirms that syntax errors other than premature EOF raise ValidationError."""
    adapter = TypeAdapter(ArticleState)
    malformed_json = '{"title": 12345, "invalid": {corrupted json syntax}}'

    with pytest.raises(ValidationError) as exc_info:
        adapter.validate_json(malformed_json, experimental_allow_partial="trailing-strings")

    errors = exc_info.value.errors()
    assert any(err["type"] == "json_invalid" for err in errors)


@pytest.mark.unit
def test_streaming_partial_json_typed_dict_vs_base_model_field_isolation() -> None:
    """Demonstrates that TypedDict propagates allow_partial into fields; BaseModel resets it."""
    # TypedDict with nested list[CatalogItem]
    td_adapter = TypeAdapter(CatalogState)
    stream_payload = '{"title": "Store", "items": [{"id": 1, "name": "Book"}, {"id": 2'

    # TypedDict allows partial error suppression in items' last element
    td_result = td_adapter.validate_json(
        stream_payload, experimental_allow_partial="trailing-strings"
    )
    assert td_result == {
        "title": "Store",
        "items": [CatalogItem(id=1, name="Book", price=0.0)],
    }

    # BaseModel resets state.allow_partial = false in ModelFieldsValidator
    bm_adapter = TypeAdapter(NestedModel)
    with pytest.raises(ValidationError) as exc_info:
        bm_adapter.validate_json(stream_payload, experimental_allow_partial="trailing-strings")

    errors = exc_info.value.errors()
    # Fails because items.1 is missing required field 'name'
    assert any(err["loc"] == ("items", 1, "name") for err in errors)


@pytest.mark.unit
def test_streaming_json_buffer_lifecycle() -> None:
    """Tests buffer state management across partial and completion phases."""
    buffer: stream_engine.StreamingJSONBuffer[ArticleState] = stream_engine.StreamingJSONBuffer(
        ArticleState, partial_mode="trailing-strings"
    )

    assert not buffer.is_complete()
    assert buffer.feed('{"title": "Deep Dive') == {"title": "Deep Dive"}
    assert not buffer.is_complete()

    assert buffer.feed('", "views": 100') == {"title": "Deep Dive", "views": 100}
    assert not buffer.is_complete()

    assert buffer.feed("}") == {"title": "Deep Dive", "views": 100}
    assert buffer.is_complete()
    assert buffer.finish() == {"title": "Deep Dive", "views": 100}
