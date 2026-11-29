"""Lab for the multi-tenant BOLA (API1:2023) plus mass assignment (API3:2023) case study."""

from collections.abc import Callable, Iterator

import pytest

from api_labs.f24_api_failure_case_studies.multi_tenant_breach import (
    ACME,
    GLOBEX,
    INVOICE_TENANTS,
    MALLORY,
    Hardening,
    InvoiceGuard,
    PatchMode,
    Service,
    TenantSource,
    User,
    bearer,
    build_service,
    client_for,
    denied_share,
    escalate_and_list,
    invoice_tenants,
    merge_patch,
    scan_invoice_ids,
    scanner_user_ids,
    user_row,
)

MALLORY_ID = 4
ALICE_ID = 1
EXISTING_IDS = range(1, len(INVOICE_TENANTS) + 1)
SCAN_IDS = range(1, len(INVOICE_TENANTS) + 3)  # two ids past the end of the table
ACME_IDS = {1, 4, 6, 9, 12}
GLOBEX_IDS = {2, 5, 8, 11}
MALLORY_IDS = {3, 7, 10}
FOREIGN_TO_MALLORY = ACME_IDS | GLOBEX_IDS

ServiceFactory = Callable[[Hardening], Service]


@pytest.fixture
def make_service() -> Iterator[ServiceFactory]:
    created: list[Service] = []

    def make(hardening: Hardening) -> Service:
        service = build_service(hardening)
        created.append(service)
        return service

    yield make
    for service in created:
        service.engine.dispose()


def with_guard(guard: InvoiceGuard) -> Hardening:
    return Hardening(guard, PatchMode.ALLOW_LIST_FORBID, TenantSource.CREDENTIAL)


def with_patch(mode: PatchMode) -> Hardening:
    return Hardening(InvoiceGuard.SCOPED_QUERY, mode, TenantSource.CREDENTIAL)


@pytest.mark.unit
def test_seed_layout_matches_the_constants_the_tests_rely_on(make_service: ServiceFactory) -> None:
    owners = invoice_tenants(make_service(Hardening.breached()).engine)
    assert {i for i, t in owners.items() if t == ACME} == ACME_IDS
    assert {i for i, t in owners.items() if t == GLOBEX} == GLOBEX_IDS
    assert {i for i, t in owners.items() if t == MALLORY} == MALLORY_IDS


@pytest.mark.unit
@pytest.mark.asyncio
async def test_unauthenticated_and_unknown_tokens_get_401_so_bola_is_about_authorization(
    make_service: ServiceFactory,
) -> None:
    service = make_service(Hardening.breached())
    async with client_for(service) as client:
        anonymous = await client.get("/v1/invoices/1")
        unknown = await client.get("/v1/invoices/1", headers=bearer("tok-nobody"))
        valid = await client.get("/v1/invoices/1", headers=bearer("tok-mallory"))
    assert anonymous.status_code == 401
    assert anonymous.headers["www-authenticate"] == "Bearer"
    assert unknown.status_code == 401
    assert valid.status_code == 200


@pytest.mark.unit
@pytest.mark.asyncio
async def test_primary_key_lookup_lets_one_member_dump_every_other_tenants_invoices(
    make_service: ServiceFactory,
) -> None:
    service = make_service(Hardening.breached())
    async with client_for(service) as client:
        scan = await scan_invoice_ids(client, "tok-mallory", SCAN_IDS)
    readable = {i for i, status in scan.statuses.items() if status == 200}
    assert readable == set(EXISTING_IDS)
    assert readable - MALLORY_IDS == FOREIGN_TO_MALLORY
    assert scan.requests == len(SCAN_IDS) == 14
    assert {scan.statuses[i] for i in SCAN_IDS if i not in EXISTING_IDS} == {404}
    assert scan.bodies[1]["customer_email"] == "billing-1@acme.example"
    assert scan.bodies[2]["amount_cents"] == 20_000


@pytest.mark.unit
@pytest.mark.asyncio
async def test_scoped_query_confines_the_same_scan_to_the_callers_own_invoices(
    make_service: ServiceFactory,
) -> None:
    service = make_service(with_guard(InvoiceGuard.SCOPED_QUERY))
    async with client_for(service) as client:
        scan = await scan_invoice_ids(client, "tok-mallory", SCAN_IDS)
    readable = {i for i, status in scan.statuses.items() if status == 200}
    assert readable == MALLORY_IDS
    assert {status for i, status in scan.statuses.items() if i not in MALLORY_IDS} == {404}


@pytest.mark.unit
@pytest.mark.asyncio
async def test_scoped_query_answers_foreign_and_missing_ids_with_identical_bytes(
    make_service: ServiceFactory,
) -> None:
    service = make_service(with_guard(InvoiceGuard.SCOPED_QUERY))
    async with client_for(service) as client:
        foreign = await client.get("/v1/invoices/1", headers=bearer("tok-mallory"))
        missing = await client.get("/v1/invoices/999", headers=bearer("tok-mallory"))
    assert foreign.status_code == missing.status_code == 404
    assert foreign.content == missing.content == b'{"detail":"Not Found"}'
    assert dict(foreign.headers) == dict(missing.headers)


@pytest.mark.unit
@pytest.mark.asyncio
async def test_check_after_fetch_blocks_the_read_but_403_is_an_existence_oracle(
    make_service: ServiceFactory,
) -> None:
    service = make_service(with_guard(InvoiceGuard.CHECK_AFTER_FETCH))
    async with client_for(service) as client:
        scan = await scan_invoice_ids(client, "tok-mallory", SCAN_IDS)
    assert set(scan.bodies) == MALLORY_IDS
    forbidden = {i for i, status in scan.statuses.items() if status == 403}
    assert forbidden == FOREIGN_TO_MALLORY  # the scanner learns exactly which ids exist
    assert {scan.statuses[i] for i in SCAN_IDS if i not in EXISTING_IDS} == {404}


@pytest.mark.unit
@pytest.mark.asyncio
async def test_bola_on_delete_destroys_another_tenants_invoice_until_the_query_is_scoped(
    make_service: ServiceFactory,
) -> None:
    breached = make_service(Hardening.breached())
    async with client_for(breached) as client:
        response = await client.delete("/v1/invoices/1", headers=bearer("tok-mallory"))
    assert response.status_code == 204
    assert 1 not in invoice_tenants(breached.engine)

    fixed = make_service(with_guard(InvoiceGuard.SCOPED_QUERY))
    async with client_for(fixed) as client:
        foreign = await client.delete("/v1/invoices/1", headers=bearer("tok-mallory"))
        own = await client.delete("/v1/invoices/3", headers=bearer("tok-mallory"))
    assert foreign.status_code == 404
    assert own.status_code == 204
    assert set(invoice_tenants(fixed.engine)) == set(EXISTING_IDS) - {3}


PATCH_BODY = {"display_name": "Pwned", "role": "admin", "tenant_id": ACME}


@pytest.mark.unit
@pytest.mark.asyncio
@pytest.mark.parametrize(
    ("mode", "status", "expected_row"),
    [
        (PatchMode.SETATTR_LOOP, 200, (ACME, "Pwned", "admin")),
        (PatchMode.MIRROR_SCHEMA, 200, (ACME, "Pwned", "admin")),
        (PatchMode.ALLOW_LIST_IGNORE, 200, (MALLORY, "Pwned", "member")),
        (PatchMode.ALLOW_LIST_FORBID, 422, (MALLORY, "Mallory", "member")),
    ],
)
async def test_each_patch_mode_decides_which_columns_a_client_body_can_reach(
    make_service: ServiceFactory,
    mode: PatchMode,
    status: int,
    expected_row: tuple[str, str, str],
) -> None:
    service = make_service(with_patch(mode))
    async with client_for(service) as client:
        response = await client.patch(
            "/v1/users/me", headers=bearer("tok-mallory"), json=PATCH_BODY
        )
    assert response.status_code == status
    assert user_row(service.engine, MALLORY_ID) == expected_row


@pytest.mark.unit
@pytest.mark.asyncio
async def test_forbid_mode_422_names_every_unknown_field_and_applies_nothing(
    make_service: ServiceFactory,
) -> None:
    service = make_service(with_patch(PatchMode.ALLOW_LIST_FORBID))
    async with client_for(service) as client:
        response = await client.patch(
            "/v1/users/me", headers=bearer("tok-mallory"), json=PATCH_BODY
        )
    errors = response.json()["detail"]
    assert {(e["type"], tuple(e["loc"])) for e in errors} == {
        ("extra_forbidden", ("body", "role")),
        ("extra_forbidden", ("body", "tenant_id")),
    }
    assert user_row(service.engine, MALLORY_ID)[1] == "Mallory"  # display_name not applied either


@pytest.mark.unit
@pytest.mark.asyncio
async def test_a_member_who_patches_role_to_admin_gains_the_admin_endpoint(
    make_service: ServiceFactory,
) -> None:
    service = make_service(Hardening.breached())
    async with client_for(service) as client:
        before = await client.get("/v1/admin/users", headers=bearer("tok-mallory"))
        patch = await client.patch(
            "/v1/users/me", headers=bearer("tok-mallory"), json={"role": "admin"}
        )
        after = await client.get("/v1/admin/users", headers=bearer("tok-mallory"))
    assert before.status_code == 403
    assert patch.status_code == 200
    assert patch.json()["role"] == "admin"  # the response confirms the escalation to the attacker
    assert after.status_code == 200


@pytest.mark.unit
@pytest.mark.asyncio
async def test_tenant_hop_by_mass_assignment_defeats_a_correctly_scoped_invoice_query(
    make_service: ServiceFactory,
) -> None:
    hardening = Hardening(InvoiceGuard.SCOPED_QUERY, PatchMode.SETATTR_LOOP, TenantSource.USER_ROW)
    service = make_service(hardening)
    async with client_for(service) as client:
        before = await client.get("/v1/invoices/1", headers=bearer("tok-mallory"))
        chain = await escalate_and_list(client, "tok-mallory", ACME)
        after = await client.get("/v1/invoices/1", headers=bearer("tok-mallory"))
    assert before.status_code == 404
    assert chain.patch_status == 200
    assert chain.admin_status == 200
    assert chain.admin_user_count == 3  # alice, bob, and mallory, now a member of the victim tenant
    assert set(chain.listed_invoice_ids) == ACME_IDS
    assert after.status_code == 200  # the scoped query now scopes to the attacker-chosen tenant


@pytest.mark.unit
@pytest.mark.asyncio
async def test_credential_bound_tenant_stops_the_hop_but_not_the_role_escalation(
    make_service: ServiceFactory,
) -> None:
    hardening = Hardening(
        InvoiceGuard.SCOPED_QUERY, PatchMode.SETATTR_LOOP, TenantSource.CREDENTIAL
    )
    service = make_service(hardening)
    async with client_for(service) as client:
        chain = await escalate_and_list(client, "tok-mallory", ACME)
    assert set(chain.listed_invoice_ids) == MALLORY_IDS
    assert chain.admin_status == 200  # role came from the row, and the row was writable
    assert user_row(service.engine, MALLORY_ID)[0] == ACME  # the row is corrupted regardless


EXPECTED_MATRIX = {
    # (guard, patch mode, tenant source): (foreign ids read by id, foreign ids listed, admin)
    (InvoiceGuard.NONE, PatchMode.SETATTR_LOOP, TenantSource.USER_ROW): (9, 5, True),
    (InvoiceGuard.NONE, PatchMode.SETATTR_LOOP, TenantSource.CREDENTIAL): (9, 0, True),
    (InvoiceGuard.NONE, PatchMode.ALLOW_LIST_FORBID, TenantSource.USER_ROW): (9, 0, False),
    (InvoiceGuard.NONE, PatchMode.ALLOW_LIST_FORBID, TenantSource.CREDENTIAL): (9, 0, False),
    (InvoiceGuard.SCOPED_QUERY, PatchMode.SETATTR_LOOP, TenantSource.USER_ROW): (0, 5, True),
    (InvoiceGuard.SCOPED_QUERY, PatchMode.SETATTR_LOOP, TenantSource.CREDENTIAL): (0, 0, True),
    (InvoiceGuard.SCOPED_QUERY, PatchMode.ALLOW_LIST_FORBID, TenantSource.USER_ROW): (0, 0, False),
    (InvoiceGuard.SCOPED_QUERY, PatchMode.ALLOW_LIST_FORBID, TenantSource.CREDENTIAL): (
        0,
        0,
        False,
    ),
}


@pytest.mark.unit
@pytest.mark.asyncio
async def test_only_the_fully_remediated_corner_of_the_eight_way_matrix_leaks_nothing(
    make_service: ServiceFactory,
) -> None:
    observed: dict[tuple[InvoiceGuard, PatchMode, TenantSource], tuple[int, int, bool]] = {}
    for key in EXPECTED_MATRIX:
        service = make_service(Hardening(*key))
        async with client_for(service) as client:
            scan = await scan_invoice_ids(client, "tok-mallory", EXISTING_IDS)
            chain = await escalate_and_list(client, "tok-mallory", ACME)
        by_id = len(set(scan.bodies) - MALLORY_IDS)
        listed = len(set(chain.listed_invoice_ids) - MALLORY_IDS)
        observed[key] = (by_id, listed, chain.admin_status == 200)
    assert observed == EXPECTED_MATRIX
    assert Hardening.remediated() == Hardening(
        InvoiceGuard.SCOPED_QUERY, PatchMode.ALLOW_LIST_FORBID, TenantSource.CREDENTIAL
    )
    assert EXPECTED_MATRIX[
        (InvoiceGuard.SCOPED_QUERY, PatchMode.ALLOW_LIST_FORBID, TenantSource.CREDENTIAL)
    ] == (0, 0, False)


@pytest.mark.unit
@pytest.mark.asyncio
async def test_remediated_service_denies_the_attacker_and_keeps_legitimate_flows(
    make_service: ServiceFactory,
) -> None:
    service = make_service(Hardening.remediated())
    async with client_for(service) as client:
        chain = await escalate_and_list(client, "tok-mallory", ACME)
        alice_invoice = await client.get("/v1/invoices/1", headers=bearer("tok-alice"))
        bob_patch = await client.patch(
            "/v1/users/me", headers=bearer("tok-bob"), json={"display_name": "Robert"}
        )
        alice_admin = await client.get("/v1/admin/users", headers=bearer("tok-alice"))
        bob_admin = await client.get("/v1/admin/users", headers=bearer("tok-bob"))
        alice_list = await client.get("/v1/invoices", headers=bearer("tok-alice"))
    assert (chain.patch_status, chain.admin_status) == (422, 403)
    assert set(chain.listed_invoice_ids) == MALLORY_IDS
    assert user_row(service.engine, MALLORY_ID) == (MALLORY, "Mallory", "member")
    assert alice_invoice.status_code == 200
    assert bob_patch.status_code == 200
    assert bob_patch.json()["display_name"] == "Robert"
    assert [u["email"] for u in alice_admin.json()] == ["alice@acme.example", "bob@acme.example"]
    assert bob_admin.status_code == 403
    assert {row["id"] for row in alice_list.json()} == ACME_IDS
    assert user_row(service.engine, ALICE_ID) == (ACME, "Alice", "admin")


@pytest.mark.unit
@pytest.mark.asyncio
async def test_scanner_is_visible_by_distinct_ids_in_both_builds_but_by_denials_only_when_fixed(
    make_service: ServiceFactory,
) -> None:
    shares: dict[str, float] = {}
    for name, hardening in (("breached", Hardening.breached()), ("fixed", Hardening.remediated())):
        service = make_service(hardening)
        async with client_for(service) as client:
            await scan_invoice_ids(client, "tok-mallory", SCAN_IDS)
            await client.get("/v1/invoices/1", headers=bearer("tok-alice"))
        assert scanner_user_ids(service.access_log, min_distinct_ids=10) == {MALLORY_ID}
        shares[name] = denied_share(service.access_log, MALLORY_ID)
        assert denied_share(service.access_log, ALICE_ID) == 0.0
    assert shares["breached"] == pytest.approx(2 / 14)  # only the two ids past the end
    assert shares["fixed"] == pytest.approx(11 / 14)


@pytest.mark.unit
def test_declarative_constructor_takes_any_mapped_attribute_and_rejects_unknown_names() -> None:
    user = User(id=9, tenant_id=ACME, email="x@acme.example", display_name="X", role="admin")
    assert (user.tenant_id, user.role) == (ACME, "admin")
    with pytest.raises(TypeError, match="'bogus' is an invalid keyword argument for User"):
        User(bogus=1)  # pyright: ignore[reportCallIssue]  # mypy: ignore[call-arg]


@pytest.mark.unit
def test_rfc_7396_merge_patch_writes_every_name_so_authorization_must_come_from_the_server() -> (
    None
):
    assert merge_patch({"a": "b"}, {"a": "c"}) == {"a": "c"}
    assert merge_patch({"a": "b"}, {"b": "c"}) == {"a": "b", "b": "c"}
    assert merge_patch({"a": "b"}, {"a": None}) == {}
    assert merge_patch({"a": {"b": "c"}}, {"a": {"b": "d", "c": None}}) == {"a": {"b": "d"}}
    assert merge_patch({"a": "b"}, ["c"]) == ["c"]
    assert merge_patch([1, 2], {"a": "b", "c": None}) == {"a": "b"}
    profile = {"display_name": "Mallory", "role": "member"}
    assert merge_patch(profile, {"role": "admin"}) == {"display_name": "Mallory", "role": "admin"}
