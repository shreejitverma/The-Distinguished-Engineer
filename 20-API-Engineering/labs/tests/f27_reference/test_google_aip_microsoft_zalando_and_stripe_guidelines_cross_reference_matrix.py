"""Lab tests for "API Design Guidelines Cross-Reference Matrix"."""

from __future__ import annotations

from datetime import UTC, datetime, timedelta, timezone
from typing import Any

import pytest

from api_labs.f27_reference.guideline_matrix import (
    AIP_REASON,
    GOOGLE_RPC_HTTP,
    MATRIX,
    POLICIES,
    ApiError,
    Dimension,
    Guide,
    NotStarted,
    Outcome,
    Problem,
    ProblemKind,
    ReplayCache,
    Reply,
    UnsupportedProblem,
    action_request,
    apply_aip_update,
    apply_stripe_metadata_update,
    azure_ga_may_follow_preview,
    camps,
    check_api_version,
    decode_cursor,
    detect_case,
    encode_cursor,
    format_timestamp,
    http_date,
    idempotency_material,
    is_split,
    is_zalando_date_time,
    json_field_name,
    list_page,
    merge_patch,
    next_params,
    page_ids,
    parse_stripe_version,
    render_error,
    retry_wait_seconds,
    should_retry,
    stance,
    to_camel,
    validate_stripe_metadata,
    version_carrier,
    walk_pages,
)

ITEMS = [f"id{n}" for n in range(7)]
NOW = datetime(2026, 11, 29, 12, 0, 0, tzinfo=UTC)


@pytest.mark.unit
def test_matrix_has_a_sourced_cell_for_every_dimension_and_guide() -> None:
    assert set(MATRIX) == set(Dimension)
    for dimension, row in MATRIX.items():
        assert set(row) == set(Guide), dimension
        for guide, cell in row.items():
            assert (cell.guide, cell.dimension) == (guide, dimension)
            assert cell.choice
            assert cell.position
            assert cell.ref
            assert (cell.choice + cell.position + cell.ref).isascii()


@pytest.mark.unit
def test_json_field_case_splits_google_and_azure_from_zalando_and_stripe() -> None:
    assert camps(Dimension.JSON_FIELD_CASE) == {
        "camelCase": [Guide.AIP, Guide.AZURE],
        "snake_case": [Guide.ZALANDO, Guide.STRIPE],
    }
    assert is_split(Dimension.JSON_FIELD_CASE)
    assert camps(Dimension.REQUEST_ENCODING) == {
        "json": [Guide.AIP, Guide.AZURE, Guide.ZALANDO],
        "form_v1_json_v2": [Guide.STRIPE],
    }


@pytest.mark.unit
def test_stripe_is_the_only_unix_seconds_and_only_form_encoded_guide() -> None:
    assert camps(Dimension.TIMESTAMP_FORMAT)["unix_seconds"] == [Guide.STRIPE]
    assert camps(Dimension.REQUEST_ENCODING)["form_v1_json_v2"] == [Guide.STRIPE]
    assert stance(Dimension.IDEMPOTENCY, Guide.AIP).choice == "request_id_field"


@pytest.mark.unit
@pytest.mark.parametrize("guide", list(Guide))
def test_field_case_choice_in_the_table_matches_what_the_adapter_emits(guide: Guide) -> None:
    emitted = detect_case(json_field_name("page_token", guide))
    assert emitted == stance(Dimension.JSON_FIELD_CASE, guide).choice


@pytest.mark.unit
def test_case_helpers() -> None:
    assert to_camel("next_page_token") == "nextPageToken"
    assert to_camel("name") == "name"
    assert detect_case("nextPageToken") == "camelCase"
    assert detect_case("next_page_token") == "snake_case"
    assert detect_case("next-page-token") == "kebab-case"
    assert detect_case("token") == "single_word"
    assert detect_case("Next_Page") == "other"


@pytest.mark.unit
def test_timestamps_per_guide() -> None:
    plus_one = timezone(timedelta(hours=1))
    moment = datetime(2015, 5, 28, 14, 7, 17, tzinfo=plus_one)
    assert format_timestamp(moment, Guide.ZALANDO) == "2015-05-28T13:07:17Z"
    assert format_timestamp(moment, Guide.AIP) == "2015-05-28T13:07:17Z"
    assert format_timestamp(moment, Guide.AZURE) == "2015-05-28T13:07:17Z"
    assert format_timestamp(moment, Guide.STRIPE) == 1432818437
    fractional = datetime(2015, 5, 28, 13, 7, 17, 123456, tzinfo=UTC)
    assert format_timestamp(fractional, Guide.AIP) == "2015-05-28T13:07:17.123456Z"
    assert format_timestamp(fractional, Guide.AZURE) == "2015-05-28T13:07:17.123Z"
    assert format_timestamp(fractional, Guide.STRIPE) == 1432818437
    with pytest.raises(ValueError, match="naive"):
        format_timestamp(datetime(2015, 5, 28, 13, 7, 17), Guide.AIP)


@pytest.mark.unit
def test_zalando_requires_upper_case_t_and_z_that_rfc_3339_would_allow_lower_case() -> None:
    assert is_zalando_date_time("2015-05-28T14:07:17Z")
    assert is_zalando_date_time("2015-05-28T14:07:17+01:00")
    assert not is_zalando_date_time("2015-05-28t14:07:17z")
    assert not is_zalando_date_time("2015-05-28 14:07:17Z")
    rfc_example = datetime(1994, 11, 6, 8, 49, 37, tzinfo=UTC)
    assert http_date(rfc_example) == "Sun, 06 Nov 1994 08:49:37 GMT"


@pytest.mark.unit
@pytest.mark.parametrize("guide", list(Guide))
def test_every_dialect_walks_the_same_collection_in_the_same_pages(guide: Guide) -> None:
    pages = walk_pages(ITEMS, guide, 3)
    assert pages == [["id0", "id1", "id2"], ["id3", "id4", "id5"], ["id6"]]


@pytest.mark.unit
def test_end_of_collection_signal_differs_in_each_dialect() -> None:
    last_aip = list_page(ITEMS, Guide.AIP, {"page_size": "7"})
    assert "nextPageToken" not in last_aip
    assert next_params(Guide.AIP, last_aip) is None
    azure = list_page(ITEMS, Guide.AZURE, {"api-version": "2024-01-01", "maxpagesize": "7"})
    assert "nextLink" not in azure
    assert next_params(Guide.AZURE, azure) is None
    zalando = list_page(ITEMS, Guide.ZALANDO, {"limit": "7"})
    assert "next" not in zalando
    stripe = list_page(ITEMS, Guide.STRIPE, {"limit": "7"})
    assert stripe["has_more"] is False
    assert next_params(Guide.STRIPE, stripe) is None
    mid = list_page(ITEMS, Guide.STRIPE, {"limit": "3"})
    assert mid["has_more"] is True
    assert next_params(Guide.STRIPE, mid) == {"starting_after": "id2"}


@pytest.mark.unit
def test_aip_page_size_rules() -> None:
    many = [f"b{n}" for n in range(1500)]
    assert len(page_ids(list_page(many, Guide.AIP, {"page_size": "5000"}), Guide.AIP)) == 1000
    assert len(page_ids(list_page(many, Guide.AIP, {"page_size": "0"}), Guide.AIP)) == 50
    assert len(page_ids(list_page(many, Guide.AIP, {}), Guide.AIP)) == 50
    with pytest.raises(ApiError) as excinfo:
        list_page(many, Guide.AIP, {"page_size": "-1"})
    assert excinfo.value.code == "INVALID_ARGUMENT"


@pytest.mark.unit
def test_stripe_limit_bounds_and_cursor_rules() -> None:
    many = [f"cus_{n}" for n in range(25)]
    assert len(page_ids(list_page(many, Guide.STRIPE, {}), Guide.STRIPE)) == 10
    assert len(page_ids(list_page(many, Guide.STRIPE, {"limit": "100"}), Guide.STRIPE)) == 25
    for bad in ("0", "101", "-3"):
        with pytest.raises(ApiError):
            list_page(many, Guide.STRIPE, {"limit": bad})
    with pytest.raises(ApiError, match="exclusive"):
        list_page(many, Guide.STRIPE, {"starting_after": "cus_1", "ending_before": "cus_9"})
    with pytest.raises(ApiError) as excinfo:
        list_page(many, Guide.STRIPE, {"starting_after": "cus_nope"})
    assert excinfo.value.code == "resource_missing"
    before = list_page(many, Guide.STRIPE, {"ending_before": "cus_5", "limit": "3"})
    assert page_ids(before, Guide.STRIPE) == ["cus_2", "cus_3", "cus_4"]
    assert before["has_more"] is True


@pytest.mark.unit
def test_azure_next_link_is_absolute_and_carries_api_version() -> None:
    body = list_page(ITEMS, Guide.AZURE, {"api-version": "2024-01-01", "maxpagesize": "3"})
    link = body["nextLink"]
    assert link.startswith("https://")
    assert "api-version=2024-01-01" in link
    assert next_params(Guide.AZURE, body) is not None
    with pytest.raises(ApiError) as excinfo:
        list_page(ITEMS, Guide.AZURE, {"maxpagesize": "3"})
    assert excinfo.value.code == "MissingApiVersionParameter"


@pytest.mark.unit
def test_zalando_page_object_links() -> None:
    first = list_page(ITEMS, Guide.ZALANDO, {"limit": "3"})
    assert set(first) == {"self", "first", "next", "items"}
    second = list_page(ITEMS, Guide.ZALANDO, {"limit": "3", "cursor": first["next"]})
    assert set(second) == {"self", "first", "prev", "next", "items"}
    assert second["prev"] == first["self"]
    assert list_page([], Guide.ZALANDO, {})["items"] == []


@pytest.mark.unit
def test_cursor_round_trip_and_rejection() -> None:
    assert decode_cursor(encode_cursor(42)) == 42
    for bad in ("!!!", encode_cursor(3)[:-1] + "~", "bm90LWEtY3Vyc29y"):
        with pytest.raises(ApiError):
            decode_cursor(bad)


@pytest.mark.unit
@pytest.mark.parametrize("kind", list(ProblemKind))
def test_aip_error_status_comes_from_the_rpc_code_table(kind: ProblemKind) -> None:
    rendered = render_error(Problem(kind, "books/1", "nope"), Guide.AIP)
    error = rendered.body["error"]
    assert error["code"] == rendered.status == GOOGLE_RPC_HTTP[error["status"]]
    info = error["details"][0]
    assert info["@type"].endswith("google.rpc.ErrorInfo")
    assert AIP_REASON.match(info["reason"])
    assert len(info["reason"]) <= 63
    assert info["domain"] == "api.example.com"


@pytest.mark.unit
def test_aip_reason_regex_rejects_what_aip_193_rejects() -> None:
    for good in ("CPU_AVAILABILITY", "NO_STOCK", "A1B"):
        assert AIP_REASON.match(good)
    for bad in ("ERROR_", "_ERROR", "1ERROR", "no_stock", "A"):
        assert AIP_REASON.match(bad) is None


@pytest.mark.unit
@pytest.mark.parametrize("kind", list(ProblemKind))
def test_azure_header_code_equals_body_code(kind: ProblemKind) -> None:
    rendered = render_error(Problem(kind, "x", "m", retry_after_seconds=30), Guide.AZURE)
    assert rendered.headers["x-ms-error-code"] == rendered.body["error"]["code"]
    assert set(rendered.body["error"]) <= {"code", "message", "target", "details", "innererror"}
    expect_retry = kind is ProblemKind.RATE_LIMITED
    assert ("retry-after" in rendered.headers) is expect_retry


@pytest.mark.unit
@pytest.mark.parametrize("kind", list(ProblemKind))
def test_zalando_errors_are_rfc_9457_problem_json(kind: ProblemKind) -> None:
    rendered = render_error(Problem(kind, "/orders/1", "m", retry_after_seconds=7), Guide.ZALANDO)
    assert rendered.headers["content-type"] == "application/problem+json"
    assert rendered.body["status"] == rendered.status
    assert {"type", "title", "status", "detail", "instance"} == set(rendered.body)
    if kind is ProblemKind.RATE_LIMITED:
        assert rendered.headers["retry-after"] == "7"


@pytest.mark.unit
def test_stripe_errors_use_documented_codes_and_have_no_precondition_form() -> None:
    missing = render_error(Problem(ProblemKind.NOT_FOUND, "cus_1", "m"), Guide.STRIPE)
    assert (missing.status, missing.body["error"]["code"]) == (404, "resource_missing")
    limited = render_error(Problem(ProblemKind.RATE_LIMITED, "", "m"), Guide.STRIPE)
    assert (limited.status, limited.body["error"]["code"]) == (429, "rate_limit")
    invalid = render_error(Problem(ProblemKind.INVALID_FIELD, "email", "m"), Guide.STRIPE)
    assert invalid.body["error"]["param"] == "email"
    assert missing.body["error"]["param"] is None
    with pytest.raises(UnsupportedProblem):
        render_error(Problem(ProblemKind.PRECONDITION_FAILED, "x", "m"), Guide.STRIPE)


@pytest.mark.unit
def test_aborted_and_precondition_failed_are_both_409_vs_412() -> None:
    problem = Problem(ProblemKind.PRECONDITION_FAILED, "books/1", "stale etag")
    assert render_error(problem, Guide.AIP).status == 409
    assert render_error(problem, Guide.AZURE).status == 412
    assert render_error(problem, Guide.ZALANDO).status == 412


@pytest.mark.unit
def test_idempotency_material_placement_and_limits() -> None:
    uuid4 = "123e4567-e89b-42d3-a456-426614174000"
    assert idempotency_material(Guide.AIP, uuid4, NOW) == {"body": {"request_id": uuid4}}
    with pytest.raises(ValueError, match="36"):
        idempotency_material(Guide.AIP, uuid4[:-1], NOW)
    azure = idempotency_material(Guide.AZURE, uuid4, NOW)["headers"]
    assert azure == {
        "Repeatability-Request-ID": uuid4,
        "Repeatability-First-Sent": "Sun, 29 Nov 2026 12:00:00 GMT",
    }
    assert idempotency_material(Guide.ZALANDO, "k" * 300, NOW)["headers"]["Idempotency-Key"]
    assert idempotency_material(Guide.STRIPE, "k" * 255, NOW)["headers"] == {
        "Idempotency-Key": "k" * 255
    }
    with pytest.raises(ValueError, match="255"):
        idempotency_material(Guide.STRIPE, "k" * 256, NOW)


class _Counter:
    def __init__(self, status: int = 200) -> None:
        self.calls = 0
        self.status = status

    def __call__(self) -> Reply:
        self.calls += 1
        return Reply(self.status, f"run-{self.calls}")


@pytest.mark.unit
@pytest.mark.parametrize("guide", [Guide.STRIPE, Guide.ZALANDO, Guide.AIP])
def test_retry_with_same_key_replays_the_first_response(guide: Guide) -> None:
    cache, work = ReplayCache(POLICIES[guide]), _Counter()
    assert cache.submit("k", "fp", NOW, work) == (Outcome.EXECUTED, Reply(200, "run-1"))
    assert cache.submit("k", "fp", NOW, work) == (Outcome.REPLAYED, Reply(200, "run-1"))
    assert work.calls == 1


@pytest.mark.unit
def test_stripe_and_zalando_replay_errors_but_aip_re_executes_them() -> None:
    for guide, replays in ((Guide.STRIPE, True), (Guide.ZALANDO, True), (Guide.AIP, False)):
        cache, work = ReplayCache(POLICIES[guide]), _Counter(status=500)
        cache.submit("k", "fp", NOW, work)
        outcome, _ = cache.submit("k", "fp", NOW, work)
        assert (outcome is Outcome.REPLAYED) is replays, guide
        assert work.calls == (1 if replays else 2), guide


@pytest.mark.unit
def test_changed_parameters_are_rejected_by_stripe_and_zalando_only() -> None:
    for guide, rejects in ((Guide.STRIPE, True), (Guide.ZALANDO, True), (Guide.AIP, False)):
        cache, work = ReplayCache(POLICIES[guide]), _Counter()
        cache.submit("k", "amount=100", NOW, work)
        outcome, reply = cache.submit("k", "amount=999", NOW, work)
        assert (outcome is Outcome.REJECTED_MISMATCH) is rejects, guide
        assert (reply is None) is rejects, guide


@pytest.mark.unit
def test_stripe_keys_expire_at_24_hours_and_run_again() -> None:
    cache, work = ReplayCache(POLICIES[Guide.STRIPE]), _Counter()
    cache.submit("k", "fp", NOW, work)
    almost = NOW + timedelta(hours=24) - timedelta(seconds=1)
    assert cache.submit("k", "fp", almost, work)[0] is Outcome.REPLAYED
    assert cache.submit("k", "fp", NOW + timedelta(hours=24), work)[0] is Outcome.EXECUTED
    assert work.calls == 2


@pytest.mark.unit
def test_validation_failures_before_execution_are_not_saved() -> None:
    cache = ReplayCache(POLICIES[Guide.STRIPE])

    def reject() -> Reply:
        raise NotStarted

    with pytest.raises(NotStarted):
        cache.submit("k", "fp", NOW, reject)
    work = _Counter()
    assert cache.submit("k", "fp", NOW, work) == (Outcome.EXECUTED, Reply(200, "run-1"))


@pytest.mark.unit
def test_version_carriers() -> None:
    aip = version_carrier(Guide.AIP, "v1beta", "/books")
    assert (aip.path, aip.query, aip.headers) == ("/v1beta/books", {}, {})
    azure = version_carrier(Guide.AZURE, "2024-01-01-preview", "/books")
    assert (azure.path, azure.query) == ("/books", {"api-version": "2024-01-01-preview"})
    zalando = version_carrier(Guide.ZALANDO, "2", "/carts", media_name="x.zalando.cart")
    assert zalando.headers == {"Accept": "application/x.zalando.cart+json;version=2"}
    stripe = version_carrier(Guide.STRIPE, "2026-11-18.endive", "/customers")
    assert stripe.path == "/v1/customers"
    assert stripe.headers == {"Stripe-Version": "2026-11-18.endive"}


@pytest.mark.unit
def test_version_validators_reject_other_guides_formats() -> None:
    with pytest.raises(ValueError, match="AIP-185"):
        version_carrier(Guide.AIP, "v1.1", "/books")
    with pytest.raises(ValueError, match="AIP-185"):
        version_carrier(Guide.AIP, "2024-01-01", "/books")
    with pytest.raises(ValueError, match="Azure"):
        version_carrier(Guide.AZURE, "v1", "/books")
    with pytest.raises(ValueError, match="Zalando"):
        version_carrier(Guide.ZALANDO, "v2", "/carts")
    with pytest.raises(ValueError, match="Stripe"):
        version_carrier(Guide.STRIPE, "v1", "/customers")


@pytest.mark.unit
def test_azure_api_version_gate_messages_are_the_quoted_ones() -> None:
    supported = ("2023-05-01", "2024-01-01")
    assert check_api_version("2024-01-01", supported) is None
    missing = check_api_version(None, supported)
    assert missing is not None
    assert (missing.status, missing.code) == (400, "MissingApiVersionParameter")
    assert missing.message == (
        "The api-version query parameter (?api-version=) is required for all requests"
    )
    unsupported = check_api_version("2022-01-01", supported)
    assert unsupported is not None
    assert unsupported.code == "UnsupportedApiVersionValue"
    assert unsupported.message == (
        "Unsupported api-version '2022-01-01'. "
        "The supported api-versions are '2023-05-01, 2024-01-01'."
    )
    assert check_api_version("2024-13-45", ("2024-13-45",)) is not None


@pytest.mark.unit
def test_azure_ga_must_be_a_later_date_than_its_preview() -> None:
    assert azure_ga_may_follow_preview("2021-06-04-preview", "2021-06-05")
    assert not azure_ga_may_follow_preview("2021-06-04-preview", "2021-06-04")
    assert not azure_ga_may_follow_preview("2021-06-04-preview", "2021-06-03")
    with pytest.raises(ValueError, match="preview"):
        azure_ga_may_follow_preview("2021-06-04", "2021-06-05")


@pytest.mark.unit
def test_stripe_version_parsing() -> None:
    named = parse_stripe_version("2024-09-30.acacia")
    assert (named.day.isoformat(), named.release) == ("2024-09-30", "acacia")
    assert parse_stripe_version("2020-08-27").release is None
    later = parse_stripe_version("2026-11-18.endive")
    assert later.day > named.day
    for bad in ("2024-09-30.", "acacia", "2024-9-30", "2024-02-31"):
        with pytest.raises(ValueError):  # noqa: PT011
            parse_stripe_version(bad)


@pytest.mark.unit
def test_custom_actions_in_each_dialect() -> None:
    assert action_request(Guide.AIP, "books", "les-miserables", "archive") == (
        "POST",
        "/v1/books/les-miserables:archive",
    )
    assert action_request(Guide.AZURE, "users", "Bob", "grant") == ("POST", "/users/Bob:grant")
    assert action_request(Guide.ZALANDO, "orders", "42", "cancellations") == (
        "POST",
        "/orders/42/cancellations",
    )
    assert action_request(Guide.STRIPE, "payment_intents", "pi_1", "capture") == (
        "POST",
        "/v1/payment_intents/pi_1/capture",
    )


@pytest.mark.unit
def test_action_name_rules_reject_the_other_guides_styles() -> None:
    with pytest.raises(ValueError, match="camelCase"):
        action_request(Guide.AIP, "books", "1", "archive_book")
    with pytest.raises(ValueError, match="':'"):
        action_request(Guide.AZURE, "users", "a:b", "grant")
    with pytest.raises(ValueError, match="kebab"):
        action_request(Guide.ZALANDO, "orders", "1", "cancelOrder")


BOOK: dict[str, Any] = {"name": "books/1", "title": "Old", "pages": 300, "tags": ["a"]}


@pytest.mark.unit
def test_aip_update_mask_semantics() -> None:
    body: dict[str, object] = {"title": "New", "pages": 0, "tags": []}
    implied = apply_aip_update(BOOK, body, None)
    assert implied == {"name": "books/1", "title": "New", "pages": 300, "tags": ["a"]}
    assert apply_aip_update(BOOK, body, []) == BOOK
    explicit = apply_aip_update(BOOK, body, ["pages", "tags"])
    assert explicit == {"name": "books/1", "title": "Old", "pages": 0, "tags": []}
    cleared = apply_aip_update(BOOK, {"title": "New"}, ["title", "pages"])
    assert cleared == {"name": "books/1", "title": "New", "tags": ["a"]}
    replaced = apply_aip_update(BOOK, {"title": "New"}, ["*"])
    assert replaced == {"title": "New", "name": "books/1"}
    with pytest.raises(ValueError, match="only path"):
        apply_aip_update(BOOK, body, ["*", "title"])


@pytest.mark.unit
@pytest.mark.parametrize(
    ("target", "patch", "expected"),
    [
        ({"a": "b"}, {"a": "c"}, {"a": "c"}),
        ({"a": "b"}, {"b": "c"}, {"a": "b", "b": "c"}),
        ({"a": "b"}, {"a": None}, {}),
        ({"a": "b", "b": "c"}, {"a": None}, {"b": "c"}),
        ({"a": ["b"]}, {"a": "c"}, {"a": "c"}),
        ({"a": "c"}, {"a": ["b"]}, {"a": ["b"]}),
        ({"a": {"b": "c"}}, {"a": {"b": "d", "c": None}}, {"a": {"b": "d"}}),
        ({"a": [{"b": "c"}]}, {"a": [1]}, {"a": [1]}),
        (["a", "b"], ["c", "d"], ["c", "d"]),
        ({"a": "b"}, ["c"], ["c"]),
        ({"a": "foo"}, None, None),
        ({"a": "foo"}, "bar", "bar"),
        ({"e": None}, {"a": 1}, {"e": None, "a": 1}),
        ([1, 2], {"a": "b", "c": None}, {"a": "b"}),
        ({}, {"a": {"bb": {"ccc": None}}}, {"a": {"bb": {}}}),
    ],
)
def test_merge_patch_matches_the_rfc_7396_appendix_cases(
    target: Any, patch: Any, expected: Any
) -> None:
    assert merge_patch(target, patch) == expected


@pytest.mark.unit
def test_stripe_metadata_unset_syntax_differs_between_v1_and_v2() -> None:
    current = {"order_id": "6735", "plan": "pro"}
    assert apply_stripe_metadata_update(current, {"plan": ""}) == {"order_id": "6735"}
    assert apply_stripe_metadata_update(current, {"plan": None}, v2=True) == {"order_id": "6735"}
    assert apply_stripe_metadata_update(current, {"plan": ""}, v2=True) == {
        "order_id": "6735",
        "plan": "",
    }
    with pytest.raises(ValueError, match="no null"):
        apply_stripe_metadata_update(current, {"plan": None})


@pytest.mark.unit
def test_stripe_metadata_limits() -> None:
    validate_stripe_metadata({f"k{n}": "v" for n in range(50)})
    with pytest.raises(ValueError, match="50"):
        validate_stripe_metadata({f"k{n}": "v" for n in range(51)})
    validate_stripe_metadata({"k" * 40: "v" * 500})
    with pytest.raises(ValueError, match="key"):
        validate_stripe_metadata({"k" * 41: "v"})
    with pytest.raises(ValueError, match="key"):
        validate_stripe_metadata({"a[b]": "v"})
    with pytest.raises(ValueError, match="value"):
        validate_stripe_metadata({"k": "v" * 501})


@pytest.mark.unit
def test_wait_hints() -> None:
    assert retry_wait_seconds(Guide.AZURE, {"Retry-After": "180"}, NOW) == 180.0
    assert retry_wait_seconds(Guide.AZURE, {}, NOW) is None
    assert retry_wait_seconds(Guide.ZALANDO, {"retry-after": "30"}, NOW) == 30.0
    date_header = {"Retry-After": "Sun, 29 Nov 2026 12:01:30 GMT"}
    assert retry_wait_seconds(Guide.ZALANDO, date_header, NOW) == 90.0
    past = {"Retry-After": "Sun, 29 Nov 2026 11:00:00 GMT"}
    assert retry_wait_seconds(Guide.ZALANDO, past, NOW) == 0.0
    assert retry_wait_seconds(Guide.ZALANDO, {"X-RateLimit-Reset": "12"}, NOW) == 12.0
    both = {"Retry-After": "5", "X-RateLimit-Reset": "12"}
    assert retry_wait_seconds(Guide.ZALANDO, both, NOW) == 5.0
    assert retry_wait_seconds(Guide.STRIPE, {"Retry-After": "5"}, NOW) is None
    assert retry_wait_seconds(Guide.AIP, {"Retry-After": "5"}, NOW) is None


@pytest.mark.unit
def test_retry_verdicts() -> None:
    assert should_retry(Guide.STRIPE, 500, {"Stripe-Should-Retry": "true"}) is True
    assert should_retry(Guide.STRIPE, 429, {"stripe-should-retry": "false"}) is False
    assert should_retry(Guide.STRIPE, 500, {}) is None
    assert should_retry(Guide.AIP, 503, {}) is True
    for status in (409, 429, 500, 504):
        assert should_retry(Guide.AIP, status, {}) is False
    assert should_retry(Guide.AZURE, 503, {}) is None
    assert should_retry(Guide.ZALANDO, 429, {"Retry-After": "1"}) is None
