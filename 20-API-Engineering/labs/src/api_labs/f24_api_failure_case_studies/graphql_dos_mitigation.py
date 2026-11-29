"""GraphQL Gateway DoS mitigations: depth, complexity, token limits, and batch budgeting.

This module provides in-process, deterministic defenses against GraphQL DoS vectors:
1. Lexical token bounding against parser exhaustion (CVE-2023-26144).
2. Fragment cycle detection (GraphQL Spec Section 5.5.2.2) and acyclic fragment bombs.
3. AST selection depth limiting against deeply nested connection traversals.
4. Field complexity analysis with pagination argument multipliers (e.g. `first`, `limit`).
5. HTTP batch array gating with maximum operation bounds and cumulative batch budgets.
"""

from __future__ import annotations

from dataclasses import dataclass, field
from typing import Any, cast

from fastapi import FastAPI, Request, Response
from fastapi.responses import JSONResponse
from graphql import (
    DocumentNode,
    FieldNode,
    FragmentDefinitionNode,
    FragmentSpreadNode,
    GraphQLError,
    GraphQLSchema,
    GraphQLSyntaxError,
    InlineFragmentNode,
    IntValueNode,
    OperationDefinitionNode,
    build_schema,
    execute_sync,  # pyright: ignore[reportUnknownVariableType]
    parse,
    validate,
)

LAB_SCHEMA_SDL = """
type Query {
  me: User!
  user(id: ID!): User
  users(first: Int = 10): UserConnection!
  expensiveCompute: String!
}

type User {
  id: ID!
  name: String!
  email: String!
  friends(first: Int = 10): UserConnection!
  posts(first: Int = 10): PostConnection!
}

type UserConnection {
  totalCount: Int!
  edges: [UserEdge!]!
  nodes: [User!]!
}

type UserEdge {
  cursor: String!
  node: User!
}

type Post {
  id: ID!
  title: String!
  author: User!
  comments(first: Int = 10): CommentConnection!
}

type PostConnection {
  edges: [PostEdge!]!
  nodes: [Post!]!
}

type PostEdge {
  cursor: String!
  node: Post!
}

type Comment {
  id: ID!
  text: String!
  author: User!
}

type CommentConnection {
  edges: [CommentEdge!]!
  nodes: [Comment!]!
}

type CommentEdge {
  cursor: String!
  node: Comment!
}
"""


@dataclass(slots=True)
class GraphQLSecurityConfig:
    """Security thresholds and cost parameters for GraphQL request inspection."""

    max_tokens: int = 1000
    max_depth: int = 5
    max_complexity: int = 250
    max_batch_size: int = 10
    max_batch_complexity: int = 500
    default_scalar_cost: int = 1
    default_object_cost: int = 2
    field_costs: dict[str, int] = field(
        default_factory=lambda: {
            "expensiveCompute": 50,
            "friends": 5,
            "posts": 5,
            "comments": 5,
            "users": 10,
        }
    )
    multiplier_arguments: tuple[str, ...] = ("first", "last", "limit")


@dataclass(slots=True)
class ResolverCounter:
    """Tracks field executions and database-like resolver invocations."""

    calls: int = 0
    resolved_fields: list[str] = field(default_factory=list[str])

    def record(self, field_name: str) -> None:
        self.calls += 1
        self.resolved_fields.append(field_name)

    def reset(self) -> None:
        self.calls = 0
        self.resolved_fields.clear()


def build_lab_schema() -> GraphQLSchema:
    """Build the test GraphQLSchema instance from the SDL specification."""
    return build_schema(LAB_SCHEMA_SDL)


def create_mock_root_value(counter: ResolverCounter) -> dict[str, Any]:
    """Create a mock root data graph wired to the resolver execution counter."""

    def resolve_friends(user_id: str, first: int) -> dict[str, Any]:
        counter.record(f"User({user_id}).friends(first={first})")
        count = min(first, 3)
        user_nodes = [make_user(f"{user_id}_{idx}", f"Friend_{idx}") for idx in range(count)]
        user_edges = [{"cursor": f"c_{idx}", "node": node} for idx, node in enumerate(user_nodes)]
        return {"totalCount": count, "nodes": user_nodes, "edges": user_edges}

    def resolve_comments(post_idx: int, first: int) -> dict[str, Any]:
        counter.record(f"Post({post_idx}).comments(first={first})")
        count = min(first, 2)
        comm_nodes = [
            {
                "id": f"comm_{post_idx}_{idx}",
                "text": f"Comment {idx}",
                "author": make_user(f"ca_{idx}", f"Commenter_{idx}"),
            }
            for idx in range(count)
        ]
        comm_edges = [{"cursor": f"cc_{idx}", "node": node} for idx, node in enumerate(comm_nodes)]
        return {"edges": comm_edges, "nodes": comm_nodes}

    def resolve_posts(user_id: str, first: int) -> dict[str, Any]:
        counter.record(f"User({user_id}).posts(first={first})")
        count = min(first, 2)
        post_nodes: list[dict[str, Any]] = []
        for idx in range(count):
            p_idx = idx

            def comments_resolver(
                _info: object = None, first: int = 10, pi: int = p_idx
            ) -> dict[str, Any]:
                return resolve_comments(pi, first)

            post_nodes.append(
                {
                    "id": f"p_{user_id}_{idx}",
                    "title": f"Post {idx}",
                    "author": make_user(user_id, f"Author_{user_id}"),
                    "comments": comments_resolver,
                }
            )
        post_edges = [{"cursor": f"pc_{idx}", "node": node} for idx, node in enumerate(post_nodes)]
        return {"edges": post_edges, "nodes": post_nodes}

    def make_user(uid: str, name: str) -> dict[str, Any]:
        u = uid

        def friends_resolver(
            _info: object = None, first: int = 10, user_id: str = u
        ) -> dict[str, Any]:
            return resolve_friends(user_id, first)

        def posts_resolver(
            _info: object = None, first: int = 10, user_id: str = u
        ) -> dict[str, Any]:
            return resolve_posts(user_id, first)

        return {
            "id": uid,
            "name": name,
            "email": f"{name.lower()}@example.com",
            "friends": friends_resolver,
            "posts": posts_resolver,
        }

    def resolve_expensive(_info: object = None) -> str:
        counter.record("expensiveCompute")
        return "computed_result"

    def user_resolver(_info: object = None, id: str = "1") -> dict[str, Any]:
        return make_user(id, f"User_{id}")

    def users_resolver(_info: object = None, first: int = 10) -> dict[str, Any]:
        return resolve_friends("root", first)

    alice = make_user("u1", "Alice")
    return {
        "me": alice,
        "user": user_resolver,
        "users": users_resolver,
        "expensiveCompute": resolve_expensive,
    }


def calculate_query_depth(document: DocumentNode) -> int:
    """Calculate the maximum selection depth of a parsed GraphQL document.

    Fragment spreads and inline fragments are inspected recursively with cycle protection.
    The depth below a named fragment does not depend on where it is spread, so it is
    computed once per fragment name; without this memo, a fragment that spreads its
    child twice at every level makes the walk itself exponential in the document size.
    """
    fragments: dict[str, FragmentDefinitionNode] = {
        defn.name.value: defn
        for defn in document.definitions
        if isinstance(defn, FragmentDefinitionNode)
    }
    fragment_depths: dict[str, int] = {}

    def _depth_below(node: Any, visiting: frozenset[str]) -> int:
        if not hasattr(node, "selection_set") or not node.selection_set:
            return 0

        max_depth = 0
        for sel in node.selection_set.selections:
            if isinstance(sel, FieldNode):
                d = 1 + _depth_below(sel, visiting)
            elif isinstance(sel, FragmentSpreadNode):
                name = sel.name.value
                if name in visiting or name not in fragments:
                    continue
                if name not in fragment_depths:
                    fragment_depths[name] = _depth_below(fragments[name], visiting | {name})
                d = fragment_depths[name]
            elif isinstance(sel, InlineFragmentNode):
                d = _depth_below(sel, visiting)
            else:
                continue
            max_depth = max(max_depth, d)
        return max_depth

    return max(
        (
            _depth_below(defn, frozenset())
            for defn in document.definitions
            if isinstance(defn, OperationDefinitionNode)
        ),
        default=0,
    )


def calculate_query_complexity(
    document: DocumentNode,
    config: GraphQLSecurityConfig,
) -> int:
    """Calculate static and multiplier-weighted field complexity.

    Charges every expanded copy of a fragment spread and applies arguments like
    `first`/`limit` as multipliers. The cost of a named fragment does not depend on where
    it is spread, so it is computed once per fragment name: the returned cost still grows
    exponentially for a fragment bomb, but the walk stays linear in the document size.
    """
    fragments: dict[str, FragmentDefinitionNode] = {
        defn.name.value: defn
        for defn in document.definitions
        if isinstance(defn, FragmentDefinitionNode)
    }
    fragment_costs: dict[str, int] = {}

    def _extract_multiplier(field_node: FieldNode) -> int:
        if not field_node.arguments:
            return 1
        for arg in field_node.arguments:
            if arg.name.value in config.multiplier_arguments and isinstance(
                arg.value, IntValueNode
            ):
                return max(1, int(arg.value.value))
        return 1

    def _walk_node(node: Any, visiting: frozenset[str]) -> int:
        if not hasattr(node, "selection_set") or not node.selection_set:
            return 0

        total_cost = 0
        for sel in node.selection_set.selections:
            if isinstance(sel, FieldNode):
                base_cost = config.field_costs.get(
                    sel.name.value,
                    config.default_object_cost if sel.selection_set else config.default_scalar_cost,
                )
                multiplier = _extract_multiplier(sel)
                child_cost = _walk_node(sel, visiting)
                total_cost += base_cost + (multiplier * child_cost)
            elif isinstance(sel, FragmentSpreadNode):
                name = sel.name.value
                if name in visiting or name not in fragments:
                    continue
                if name not in fragment_costs:
                    fragment_costs[name] = _walk_node(fragments[name], visiting | {name})
                total_cost += fragment_costs[name]
            elif isinstance(sel, InlineFragmentNode):
                total_cost += _walk_node(sel, visiting)
        return total_cost

    return sum(
        _walk_node(defn, frozenset())
        for defn in document.definitions
        if isinstance(defn, OperationDefinitionNode)
    )


def safe_parse_and_validate(
    source: str,
    schema: GraphQLSchema,
    config: GraphQLSecurityConfig,
) -> tuple[DocumentNode, int, int]:
    """Parse with token limits, run spec validation, and enforce depth and complexity bounds.

    Returns a tuple of (DocumentNode, calculated_depth, calculated_complexity).
    Raises GraphQLSyntaxError or GraphQLError if any check fails.
    """
    # 1. Lexer token limitation (parser protection against CVE-2023-26144)
    document = parse(source, max_tokens=config.max_tokens)

    # 2. Spec validation rules (including NoFragmentCyclesRule)
    validation_errors = validate(schema, document)
    if validation_errors:
        raise validation_errors[0]

    # 3. Query depth calculation
    depth = calculate_query_depth(document)
    if depth > config.max_depth:
        raise GraphQLError(
            f"Query depth of {depth} exceeds maximum allowed depth of {config.max_depth}."
        )

    # 4. Complexity calculation
    complexity = calculate_query_complexity(document, config)
    if complexity > config.max_complexity:
        raise GraphQLError(
            f"Query complexity of {complexity} exceeds maximum allowed cost of "
            f"{config.max_complexity}."
        )

    return document, depth, complexity


class GraphQLGateway:
    """Production-grade gateway processor enforcing single-operation and batch security limits."""

    def __init__(
        self,
        schema: GraphQLSchema,
        config: GraphQLSecurityConfig | None = None,
        counter: ResolverCounter | None = None,
    ) -> None:
        self.schema = schema
        self.config = config or GraphQLSecurityConfig()
        self.counter = counter or ResolverCounter()
        self.root_value = create_mock_root_value(self.counter)

    def execute_single_query(
        self, query: str, variables: dict[str, Any] | None = None
    ) -> dict[str, Any]:
        """Execute a single query through parse, validation, depth, complexity, and execution."""
        try:
            doc, _, _ = safe_parse_and_validate(query, self.schema, self.config)
        except (GraphQLSyntaxError, GraphQLError) as exc:
            return {"errors": [{"message": exc.message}]}

        result = execute_sync(
            self.schema,
            doc,
            root_value=self.root_value,
            variable_values=variables,
        )

        out: dict[str, Any] = {}
        if result.data is not None:
            out["data"] = result.data
        if result.errors:
            out["errors"] = [{"message": err.message} for err in result.errors]
        return out

    def execute_batch(self, operations: list[dict[str, Any]]) -> tuple[int, Any]:
        """Process an array of GraphQL operations with batch bounds and cumulative budgeting."""
        if len(operations) == 0:
            return 400, {"errors": [{"message": "Batch array cannot be empty."}]}

        if len(operations) > self.config.max_batch_size:
            return 413, {
                "errors": [
                    {
                        "message": (
                            f"Batch size of {len(operations)} exceeds maximum allowed batch "
                            f"size of {self.config.max_batch_size}."
                        )
                    }
                ]
            }

        validated_operations: list[DocumentNode] = []
        cumulative_complexity = 0

        for op_idx, op in enumerate(operations):
            query = op.get("query")
            if not isinstance(query, str):
                return 400, {
                    "errors": [{"message": f"Operation at index {op_idx} missing 'query' string."}]
                }
            try:
                doc, _, comp = safe_parse_and_validate(query, self.schema, self.config)
            except (GraphQLSyntaxError, GraphQLError) as exc:
                return 400, {
                    "errors": [{"message": f"Operation at index {op_idx} rejected: {exc.message}"}]
                }
            cumulative_complexity += comp
            validated_operations.append(doc)

        if cumulative_complexity > self.config.max_batch_complexity:
            return 400, {
                "errors": [
                    {
                        "message": (
                            f"Cumulative batch complexity of {cumulative_complexity} exceeds "
                            f"maximum allowed budget of {self.config.max_batch_complexity}."
                        )
                    }
                ]
            }

        results: list[dict[str, Any]] = []
        for doc in validated_operations:
            res = execute_sync(self.schema, doc, root_value=self.root_value)
            item: dict[str, Any] = {}
            if res.data is not None:
                item["data"] = res.data
            if res.errors:
                item["errors"] = [{"message": err.message} for err in res.errors]
            results.append(item)

        return 200, results


def create_graphql_app(gateway: GraphQLGateway) -> FastAPI:
    """Build a FastAPI/ASGI application routing POST /graphql through the hardened gateway."""
    app = FastAPI(title="Hardened GraphQL Gateway")

    @app.post("/graphql")
    async def graphql_endpoint(request: Request) -> Response:
        try:
            payload: Any = await request.json()
        except Exception:
            return JSONResponse(
                status_code=400,
                content={"errors": [{"message": "Invalid JSON request body."}]},
            )

        if isinstance(payload, list):
            raw_list = cast("list[object]", payload)
            operations: list[dict[str, Any]] = [
                cast("dict[str, Any]", item) for item in raw_list if isinstance(item, dict)
            ]
            if len(operations) != len(raw_list):
                return JSONResponse(
                    status_code=400,
                    content={"errors": [{"message": "All batch items must be JSON objects."}]},
                )
            status_code, content = gateway.execute_batch(operations)
            return JSONResponse(status_code=status_code, content=content)

        if isinstance(payload, dict):
            payload_dict = cast("dict[str, Any]", payload)
            query = payload_dict.get("query")
            if not isinstance(query, str):
                return JSONResponse(
                    status_code=400,
                    content={"errors": [{"message": "Missing 'query' string in request body."}]},
                )
            variables = payload_dict.get("variables")
            var_dict = cast(
                "dict[str, Any] | None", variables if isinstance(variables, dict) else None
            )
            result = gateway.execute_single_query(query, var_dict)
            status = 200 if "data" in result else 400
            return JSONResponse(status_code=status, content=result)

        return JSONResponse(
            status_code=400,
            content={"errors": [{"message": "Payload must be a JSON object or array."}]},
        )

    return app
