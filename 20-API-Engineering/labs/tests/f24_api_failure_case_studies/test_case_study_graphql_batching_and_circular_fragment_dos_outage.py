"""Tests for GraphQL Gateway DoS mitigations: circular fragments, connections, and batches.

Every test runs in-process without network access, using in-memory schemas and httpx.ASGITransport.
"""

from __future__ import annotations

import sys
from typing import TYPE_CHECKING

import httpx
import pytest
from graphql import (
    GraphQLSyntaxError,
    execute_sync,  # pyright: ignore[reportUnknownVariableType]
    parse,
    validate,
)

from api_labs.f24_api_failure_case_studies.graphql_dos_mitigation import (
    GraphQLGateway,
    GraphQLSecurityConfig,
    ResolverCounter,
    build_lab_schema,
    calculate_query_complexity,
    calculate_query_depth,
    create_graphql_app,
    create_mock_root_value,
    safe_parse_and_validate,
)

if TYPE_CHECKING:
    from collections.abc import Callable
    from types import FrameType


@pytest.mark.unit
def test_lexer_token_flood_rejection() -> None:
    """Proves that a token bomb exceeding max_tokens is aborted by parser (CVE-2023-26144)."""
    schema = build_lab_schema()
    config = GraphQLSecurityConfig(max_tokens=50)

    # Construct a query with 80 field aliases designed to exhaust lexer tokens
    field_aliases = " ".join(f"f{i}: me {{ name }}" for i in range(80))
    query = f"query Attack {{ {field_aliases} }}"

    with pytest.raises(GraphQLSyntaxError) as exc_info:
        safe_parse_and_validate(query, schema, config)

    assert "contains more than 50 tokens" in exc_info.value.message


@pytest.mark.unit
def test_circular_fragment_cycle_detection() -> None:
    """Proves that direct and indirect circular fragments are rejected by spec validation."""
    schema = build_lab_schema()

    cyclic_query = """
    query CyclicAttack {
      me {
        ...FragA
      }
    }
    fragment FragA on User {
      friends {
        nodes {
          ...FragB
        }
      }
    }
    fragment FragB on User {
      friends {
        nodes {
          ...FragA
        }
      }
    }
    """
    doc = parse(cyclic_query)
    validation_errors = validate(schema, doc)
    assert len(validation_errors) > 0
    msg = validation_errors[0].message
    assert "Cannot spread fragment 'FragA' within itself via 'FragB'" in msg

    # Demonstrate that unvalidated execution on circular data causes infinite recursion
    counter = ResolverCounter()
    root = create_mock_root_value(counter)
    alice = root["me"]

    def circular_friends(_info: object = None, first: int = 10) -> dict[str, object]:
        return {
            "nodes": [alice],
            "edges": [{"cursor": "c0", "node": alice}],
            "totalCount": 1,
        }

    alice["friends"] = circular_friends

    result = execute_sync(schema, doc, root_value=root)
    assert result.errors is not None
    assert any("recursion depth exceeded" in str(err) for err in result.errors)


@pytest.mark.unit
def test_exponential_fragment_bomb_complexity_rejection() -> None:
    """Proves that an acyclic fragment bomb passes validation but is rejected by complexity."""
    schema = build_lab_schema()
    config = GraphQLSecurityConfig(max_complexity=200)

    # Build a directed acyclic graph (DAG) of fragments F1..F9: each of F1..F8 spreads the next
    # fragment twice, and F9 selects `name email` twice. F9 is expanded 2^8 = 256 times, so a
    # naive expansion yields 256 x 4 = 1,024 scalar field instances.
    fragment_depth = 10
    fragments: list[str] = []
    for i in range(1, fragment_depth):
        child = f"...F{i + 1}" if i < fragment_depth - 1 else "name email"
        fragments.append(f"fragment F{i} on User {{ {child} {child} }}")

    bomb_query = "query Bomb { me { ...F1 } }\n" + "\n".join(fragments)
    doc = parse(bomb_query)

    # All 32 rules in graphql-core's specified_rules pass because the fragment graph is acyclic
    spec_errors = validate(schema, doc)
    assert len(spec_errors) == 0

    # The spec executor expands each named fragment once per selection set (CollectFields
    # visitedFragments), so executing the bomb directly is cheap and merges to two fields.
    direct = execute_sync(schema, doc, root_value=create_mock_root_value(ResolverCounter()))
    assert direct.errors is None
    assert direct.data == {"me": {"name": "Alice", "email": "alice@example.com"}}

    # Complexity charges every expanded copy: `me` base 2 + 1,024 scalar instances x cost 1
    complexity = calculate_query_complexity(doc, config)
    assert complexity == 1026

    gateway = GraphQLGateway(schema, config)
    outcome = gateway.execute_single_query(bomb_query)
    assert "errors" in outcome
    assert "exceeds maximum allowed cost of 200" in outcome["errors"][0]["message"]
    assert gateway.counter.calls == 0


def _count_calls(code_name: str, func: Callable[[], int]) -> tuple[int, int]:
    """Run func and count Python-level calls of functions named code_name."""
    calls = 0

    def tracer(frame: FrameType, event: str, _arg: object) -> None:
        nonlocal calls
        if event == "call" and frame.f_code.co_name == code_name:
            calls += 1

    previous = sys.getprofile()
    sys.setprofile(tracer)
    try:
        result = func()
    finally:
        sys.setprofile(previous)
    return result, calls


@pytest.mark.unit
def test_fragment_bomb_analysis_stays_linear() -> None:
    """Proves the depth and cost walkers memoize fragments instead of expanding them."""
    levels = 12
    fragments = [f"fragment F{i} on User {{ ...F{i + 1} ...F{i + 1} }}" for i in range(1, levels)]
    fragments.append(f"fragment F{levels} on User {{ id name email }}")
    doc = parse("query Bomb { me { ...F1 } }\n" + "\n".join(fragments))
    config = GraphQLSecurityConfig()

    depth, depth_calls = _count_calls("_depth_below", lambda: calculate_query_depth(doc))
    cost, cost_calls = _count_calls("_walk_node", lambda: calculate_query_complexity(doc, config))

    # F12 is expanded 2^11 times with 3 scalars each, plus the base cost 2 of `me`
    assert depth == 2
    assert cost == 3 * 2**11 + 2
    # One walk per operation, field, and fragment definition: 1 + 1 + 12 + 3 = 17 calls.
    # Expanding every spread instead would take more than 2^12 calls.
    assert depth_calls == 17
    assert cost_calls == 17


@pytest.mark.unit
def test_deeply_nested_connection_depth_rejection() -> None:
    """Proves that nested connections traversing beyond max_depth are rejected before execution."""
    schema = build_lab_schema()
    config = GraphQLSecurityConfig(max_depth=4)

    # Nesting depth: me(1)->friends(2)->edges(3)->node(4)->friends(5)->edges(6)->node(7)->name(8)
    nested_query = """
    query Nested {
      me {
        friends {
          edges {
            node {
              friends {
                edges {
                  node {
                    name
                  }
                }
              }
            }
          }
        }
      }
    }
    """
    doc = parse(nested_query)
    depth = calculate_query_depth(doc)
    assert depth == 8

    gateway = GraphQLGateway(schema, config)
    outcome = gateway.execute_single_query(nested_query)
    assert "errors" in outcome
    assert "Query depth of 8 exceeds maximum allowed depth of 4" in outcome["errors"][0]["message"]
    assert gateway.counter.calls == 0


@pytest.mark.unit
def test_nested_connection_complexity_multiplier_rejection() -> None:
    """Proves that connection queries with pagination multipliers blow past complexity budgets."""
    schema = build_lab_schema()
    config = GraphQLSecurityConfig(max_depth=10, max_complexity=250)

    # Multiplier: friends(first: 20) -> posts(first: 10) -> comments(first: 10)
    heavy_query = """
    query HeavyPagination {
      me {
        friends(first: 20) {
          nodes {
            posts(first: 10) {
              nodes {
                comments(first: 10) {
                  nodes {
                    text
                  }
                }
              }
            }
          }
        }
      }
    }
    """
    doc = parse(heavy_query)
    cost = calculate_query_complexity(doc, config)
    assert cost > 2000

    gateway = GraphQLGateway(schema, config)
    outcome = gateway.execute_single_query(heavy_query)
    assert "errors" in outcome
    assert "exceeds maximum allowed cost of 250" in outcome["errors"][0]["message"]
    assert gateway.counter.calls == 0


@pytest.mark.unit
def test_batch_size_limit_rejection() -> None:
    """Proves that a 1,000-operation batch array is rejected immediately with HTTP 413."""
    schema = build_lab_schema()
    config = GraphQLSecurityConfig(max_batch_size=10)
    gateway = GraphQLGateway(schema, config)

    # 1,000-operation array
    operations = [{"query": "query { me { name } }"}] * 1000
    status, payload = gateway.execute_batch(operations)

    assert status == 413
    assert "exceeds maximum allowed batch size of 10" in payload["errors"][0]["message"]
    assert gateway.counter.calls == 0


@pytest.mark.unit
def test_batch_cumulative_complexity_budget_rejection() -> None:
    """Proves that a batch within size limits but exceeding cumulative complexity is rejected."""
    schema = build_lab_schema()
    config = GraphQLSecurityConfig(
        max_batch_size=5,
        max_complexity=100,
        max_batch_complexity=200,
    )
    gateway = GraphQLGateway(schema, config)

    # expensiveCompute costs 50; query complexity is 50.
    # 5 queries x 50 = 250 cumulative complexity, exceeding max_batch_complexity 200.
    single_op = {"query": "query { expensiveCompute }"}
    batch = [single_op] * 5

    status, payload = gateway.execute_batch(batch)
    assert status == 400
    msg = payload["errors"][0]["message"]
    assert "Cumulative batch complexity of 250 exceeds maximum allowed budget of 200" in msg
    assert gateway.counter.calls == 0


@pytest.mark.unit
@pytest.mark.asyncio
async def test_end_to_end_asgi_gateway_execution() -> None:
    """Proves end-to-end HTTP POST execution through ASGI transport for queries and attacks."""
    schema = build_lab_schema()
    counter = ResolverCounter()
    config = GraphQLSecurityConfig(
        max_batch_size=3,
        max_depth=5,
        max_complexity=100,
        max_batch_complexity=150,
    )
    gateway = GraphQLGateway(schema, config, counter)
    app = create_graphql_app(gateway)

    transport = httpx.ASGITransport(app=app)
    async with httpx.AsyncClient(transport=transport, base_url="http://test") as client:
        # 1. Valid single query succeeds with 200
        res_valid = await client.post("/graphql", json={"query": "query { me { name email } }"})
        assert res_valid.status_code == 200
        data = res_valid.json()["data"]
        assert data["me"]["name"] == "Alice"
        assert data["me"]["email"] == "alice@example.com"

        # 2. Valid batch of 2 operations succeeds
        res_batch = await client.post(
            "/graphql",
            json=[
                {"query": "query { me { name } }"},
                {"query": "query { me { email } }"},
            ],
        )
        assert res_batch.status_code == 200
        batch_data = res_batch.json()
        assert len(batch_data) == 2
        assert batch_data[0]["data"]["me"]["name"] == "Alice"
        assert batch_data[1]["data"]["me"]["email"] == "alice@example.com"

        # 3. Batch exceeding max_batch_size rejected with 413
        res_overflow = await client.post(
            "/graphql",
            json=[{"query": "query { me { name } }"}] * 5,
        )
        assert res_overflow.status_code == 413
        assert (
            "exceeds maximum allowed batch size of 3" in res_overflow.json()["errors"][0]["message"]
        )

        # 4. Deep query rejected with 400
        deep_query = (
            "query { me { friends { edges { node { friends { edges { node { name } } } } } } } }"
        )
        res_deep = await client.post("/graphql", json={"query": deep_query})
        assert res_deep.status_code == 400
        assert "exceeds maximum allowed depth" in res_deep.json()["errors"][0]["message"]

        # 5. Invalid JSON payload rejected with 400
        res_invalid = await client.post(
            "/graphql",
            content=b"not-json-data",
            headers={"Content-Type": "application/json"},
        )
        assert res_invalid.status_code == 400
        assert "Invalid JSON" in res_invalid.json()["errors"][0]["message"]
