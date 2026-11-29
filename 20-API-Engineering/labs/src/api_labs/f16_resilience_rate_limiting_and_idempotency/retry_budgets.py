"""Retry budget and multi-hop retry amplification models.

Implements Google SRE retry budgets, gRPC gRFC A6 retry throttling,
and multi-hop call chain simulations demonstrating K^N traffic amplification
and budget-enforced stabilization.
"""

from __future__ import annotations

import math
import time
from dataclasses import dataclass
from enum import StrEnum
from typing import TYPE_CHECKING

if TYPE_CHECKING:
    from collections.abc import Callable


class ErrorClass(StrEnum):
    """Classification of response errors for retry eligibility."""

    TRANSIENT_RETRYABLE = "transient_retryable"  # e.g., HTTP 503, 502, gRPC UNAVAILABLE
    NON_RETRYABLE = "non_retryable"  # e.g., HTTP 400, 401, 404, gRPC INVALID_ARGUMENT
    PUSHBACK_RETRY_AFTER = "pushback_retry_after"  # e.g., HTTP 429/503 with Retry-After


@dataclass
class Response:
    """Simulated RPC or HTTP response."""

    status_code: int
    error_class: ErrorClass | None = None
    retry_after_seconds: float | None = None

    @property
    def is_success(self) -> bool:
        """Return True if the status code indicates HTTP 2xx or gRPC OK."""
        return 200 <= self.status_code < 300 or self.status_code == 0


class RetryBudget:
    """Google SRE / Finagle style sliding-window retry token budget.

    Maintains a token reserve where successful requests deposit tokens at
    `token_ratio` rate, and retries consume `retry_cost` tokens.
    Retries are denied if tokens fall below `retry_cost`.
    """

    def __init__(
        self,
        max_tokens: float = 100.0,
        token_ratio: float = 0.10,
        retry_cost: float = 1.0,
        initial_tokens: float = 10.0,
        time_fn: Callable[[], float] | None = None,
    ) -> None:
        """Initialize the retry budget.

        Args:
            max_tokens: Maximum token capacity ceiling.
            token_ratio: Fraction of a token deposited per successful request (e.g. 0.10 for 10%).
            retry_cost: Tokens deducted per retry attempt.
            initial_tokens: Starting token reserve to prevent cold-start starvation.
            time_fn: Time provider for test determinism.
        """
        self.max_tokens = float(max_tokens)
        self.token_ratio = float(token_ratio)
        self.retry_cost = float(retry_cost)
        self._tokens = float(min(initial_tokens, max_tokens))
        self._time_fn = time_fn or time.monotonic
        self.total_successes = 0
        self.total_retries_allowed = 0
        self.total_retries_rejected = 0

    @property
    def available_tokens(self) -> float:
        """Current available tokens in the budget."""
        return self._tokens

    def record_success(self) -> None:
        """Record a successful response and deposit tokens into the budget."""
        self.total_successes += 1
        self._tokens = min(self.max_tokens, round(self._tokens + self.token_ratio, 6))

    def can_retry(self) -> bool:
        """Check if sufficient tokens exist to permit a retry attempt."""
        return self._tokens >= (self.retry_cost - 1e-9)

    def try_acquire_retry(self) -> bool:
        """Attempt to consume tokens for a retry.

        Returns True if granted, False if the budget is exhausted.
        """
        if self.can_retry():
            self._tokens = max(0.0, round(self._tokens - self.retry_cost, 6))
            self.total_retries_allowed += 1
            return True
        self.total_retries_rejected += 1
        return False


class GrpcRetryThrottler:
    """gRPC gRFC A6 Retry Throttling token bucket implementation.

    Tracks server-wide retry health using:
    - maxTokens: maximum bucket capacity (0 < maxTokens <= 1000).
    - tokenRatio: token increment per successful RPC.
    - Decrement: exactly 1.0 token deducted on each failed retryable RPC.
    - Throttling threshold: retries disabled whenever tokens <= (maxTokens / 2).
    """

    def __init__(
        self,
        max_tokens: float = 10.0,
        token_ratio: float = 0.1,
    ) -> None:
        """Initialize the gRPC retry throttler."""
        if not (0 < max_tokens <= 1000):
            raise ValueError("max_tokens must be in range (0, 1000]")
        if token_ratio <= 0:
            raise ValueError("token_ratio must be positive")

        self.max_tokens = float(max_tokens)
        self.token_ratio = round(float(token_ratio), 3)
        self.tokens = float(max_tokens)
        self.threshold = float(max_tokens / 2.0)
        self.throttled_retries = 0

    @property
    def is_throttled(self) -> bool:
        """Return True if retries are currently blocked by token exhaustion."""
        return self.tokens <= self.threshold

    def record_rpc_result(self, is_success: bool, is_retryable_failure: bool = True) -> None:
        """Update token bucket state based on RPC outcome."""
        if is_success:
            self.tokens = min(self.max_tokens, self.tokens + self.token_ratio)
        elif is_retryable_failure:
            self.tokens = max(0.0, self.tokens - 1.0)

    def allow_retry(self) -> bool:
        """Evaluate if a retry can proceed under gRFC A6 rules."""
        if self.is_throttled:
            self.throttled_retries += 1
            return False
        return True


@dataclass
class CallChainHop:
    """A single microservice hop in an N-tier synchronous call graph."""

    name: str
    downstream: CallChainHop | None = None
    max_retries: int = 2  # Default: 2 retries (up to 3 attempts total: K=3)
    retry_budget: RetryBudget | None = None
    retry_only_outermost: bool = False
    is_outermost: bool = False

    # Execution metrics
    requests_received: int = 0
    retries_attempted: int = 0
    retries_blocked_budget: int = 0
    retries_blocked_policy: int = 0
    requests_sent_downstream: int = 0
    failures_returned: int = 0
    successes_returned: int = 0

    # Leaf simulation hooks
    leaf_failure_rate: float = 0.0  # 0.0 = 100% success, 1.0 = 100% failure
    leaf_error_class: ErrorClass = ErrorClass.TRANSIENT_RETRYABLE
    leaf_retry_after: float | None = None

    def handle_request(self, request_id: str, is_retry: bool = False) -> Response:
        """Handle incoming request, optionally delegating and retrying downstream."""
        self.requests_received += 1

        # Base case: this is the leaf node (e.g., database or storage service)
        if self.downstream is None:
            if self.leaf_failure_rate >= 1.0:
                self.failures_returned += 1
                return Response(
                    status_code=503,
                    error_class=self.leaf_error_class,
                    retry_after_seconds=self.leaf_retry_after,
                )
            self.successes_returned += 1
            return Response(status_code=200)

        # Intermediate or outermost hop: delegate downstream
        attempts = 0
        max_allowed_retries = self.max_retries

        # Policy enforcement: if retry_only_outermost is active, intermediate nodes cannot retry
        if self.retry_only_outermost and not self.is_outermost:
            max_allowed_retries = 0

        while True:
            attempts += 1
            self.requests_sent_downstream += 1
            response = self.downstream.handle_request(
                f"{request_id}-a{attempts}", is_retry=(attempts > 1)
            )

            if response.is_success:
                if self.retry_budget is not None:
                    self.retry_budget.record_success()
                self.successes_returned += 1
                return response

            # If failure is non-retryable, abort immediately without retrying
            if response.error_class == ErrorClass.NON_RETRYABLE:
                self.failures_returned += 1
                return response

            # If downstream sent a pushback / Retry-After, abort immediate in-band retries
            if response.error_class == ErrorClass.PUSHBACK_RETRY_AFTER:
                self.failures_returned += 1
                return response

            # Check if we have retry attempts remaining
            retries_made = attempts - 1
            if retries_made >= max_allowed_retries:
                if self.retry_only_outermost and not self.is_outermost and self.max_retries > 0:
                    self.retries_blocked_policy += 1
                self.failures_returned += 1
                return response

            # Check retry budget if configured
            if self.retry_budget is not None and not self.retry_budget.try_acquire_retry():
                self.retries_blocked_budget += 1
                self.failures_returned += 1
                return response

            self.retries_attempted += 1


@dataclass
class ChainTopologyResult:
    """Summary of traffic and amplification metrics from an N-hop simulation."""

    initial_requests: int
    leaf_requests_received: int
    amplification_factor: float
    client_success_rate: float
    total_retries_blocked_budget: int
    total_retries_blocked_policy: int
    theoretical_k_pow_n: int


def build_n_tier_chain(
    tier_names: list[str],
    retries_per_hop: int = 2,
    enable_retry_budget: bool = False,
    budget_max_tokens: float = 100.0,
    budget_token_ratio: float = 0.10,
    budget_initial_tokens: float = 0.0,
    retry_only_outermost: bool = False,
    leaf_failure_rate: float = 1.0,
    leaf_error_class: ErrorClass = ErrorClass.TRANSIENT_RETRYABLE,
    leaf_retry_after: float | None = None,
) -> tuple[CallChainHop, CallChainHop]:
    """Build an N-hop synchronous service chain.

    Returns:
        tuple[CallChainHop, CallChainHop]: (outermost_node, leaf_node)
    """
    if len(tier_names) < 2:
        raise ValueError("Must have at least 2 tiers (outermost caller + leaf)")

    leaf = CallChainHop(
        name=tier_names[-1],
        downstream=None,
        leaf_failure_rate=leaf_failure_rate,
        leaf_error_class=leaf_error_class,
        leaf_retry_after=leaf_retry_after,
    )

    current = leaf
    for i in range(len(tier_names) - 2, -1, -1):
        name = tier_names[i]
        is_outer = i == 0
        budget = None
        if enable_retry_budget:
            budget = RetryBudget(
                max_tokens=budget_max_tokens,
                token_ratio=budget_token_ratio,
                initial_tokens=budget_initial_tokens,
            )

        current = CallChainHop(
            name=name,
            downstream=current,
            max_retries=retries_per_hop,
            retry_budget=budget,
            retry_only_outermost=retry_only_outermost,
            is_outermost=is_outer,
        )

    return current, leaf


def run_chain_simulation(
    outermost: CallChainHop,
    leaf: CallChainHop,
    num_requests: int,
    warmup_requests: int = 0,
) -> ChainTopologyResult:
    """Execute a simulation run over the service chain."""
    # Warmup phase (if requested, with leaf healthy)
    if warmup_requests > 0:
        saved_rate = leaf.leaf_failure_rate
        leaf.leaf_failure_rate = 0.0
        for i in range(warmup_requests):
            outermost.handle_request(f"warmup-{i}")
        leaf.leaf_failure_rate = saved_rate

    # Reset metrics for the measurement phase
    node: CallChainHop | None = outermost
    all_nodes: list[CallChainHop] = []
    while node is not None:
        node.requests_received = 0
        node.retries_attempted = 0
        node.retries_blocked_budget = 0
        node.retries_blocked_policy = 0
        node.requests_sent_downstream = 0
        node.failures_returned = 0
        node.successes_returned = 0
        all_nodes.append(node)
        node = node.downstream

    successes = 0
    for i in range(num_requests):
        resp = outermost.handle_request(f"req-{i}")
        if resp.is_success:
            successes += 1

    total_leaf = leaf.requests_received
    amp_factor = total_leaf / float(num_requests) if num_requests > 0 else 0.0
    success_rate = successes / float(num_requests) if num_requests > 0 else 0.0

    hops_count = len(all_nodes) - 1
    # Each hop has (max_retries + 1) attempts
    k_per_hop = outermost.max_retries + 1
    theoretical_k_n = int(math.pow(k_per_hop, hops_count))

    total_blocked_budget = sum(n.retries_blocked_budget for n in all_nodes)
    total_blocked_policy = sum(n.retries_blocked_policy for n in all_nodes)

    return ChainTopologyResult(
        initial_requests=num_requests,
        leaf_requests_received=total_leaf,
        amplification_factor=amp_factor,
        client_success_rate=success_rate,
        total_retries_blocked_budget=total_blocked_budget,
        total_retries_blocked_policy=total_blocked_policy,
        theoretical_k_pow_n=theoretical_k_n,
    )
