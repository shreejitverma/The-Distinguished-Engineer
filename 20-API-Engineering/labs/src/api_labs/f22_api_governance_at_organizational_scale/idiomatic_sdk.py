"""
Reference Idiomatic SDK Client implementation for API Governance.

Demonstrates:
1. Auto-pagination with asynchronous cursor iterators (AsyncCursorPaginator).
2. Typed RFC 9457 Problem Details error hierarchy with status code dispatch.
3. Built-in resilient retries with idempotent transport safety, Full Jitter backoff,
   and deterministic Idempotency-Key preservation across retries.
"""

from __future__ import annotations

import asyncio
import random
import time
import uuid
from collections.abc import AsyncIterator, Callable, Coroutine
from email.utils import parsedate_to_datetime
from typing import Any

import httpx
from pydantic import BaseModel, ConfigDict, Field

# ============================================================================
# Domain Models and RFC 9457 Problem Details
# ============================================================================


class Order(BaseModel):
    """Domain model representing an e-commerce order."""

    model_config = ConfigDict(frozen=True)

    id: str
    customer_id: str
    amount_cents: int
    currency: str = "USD"
    status: str = "pending"


class PageResponse[T](BaseModel):
    """Generic envelope for cursor-paginated API responses."""

    model_config = ConfigDict(frozen=True)

    items: list[T]
    next_cursor: str | None = None
    has_more: bool = False
    total_count: int | None = None


class RFC9457Problem(BaseModel):
    """RFC 9457 Problem Details representation with extension members."""

    model_config = ConfigDict(extra="allow", frozen=True)

    type: str = "about:blank"
    title: str | None = None
    status: int | None = None
    detail: str | None = None
    instance: str | None = None
    error_code: str | None = None
    invalid_params: list[dict[str, Any]] | None = None


# ============================================================================
# Typed SDK Exception Hierarchy
# ============================================================================


class SDKError(Exception):
    """Base exception for all client library errors."""

    def __init__(
        self,
        message: str,
        *,
        request: httpx.Request | None = None,
        response: httpx.Response | None = None,
    ) -> None:
        super().__init__(message)
        self.message = message
        self.request = request
        self.response = response


class TransportError(SDKError):
    """Network, connection, or socket-level transmission failure."""


class APIConnectionError(TransportError):
    """Pre-wire transport failure: host unreachable, connection refused, or DNS error."""


class APITimeoutError(TransportError):
    """Socket connect, read, or write timeout."""


class PaginationLoopError(SDKError):
    """Raised when the server emits an identical pagination cursor in a loop."""


class APIStatusError(SDKError):
    """HTTP 4xx or 5xx status error accompanied by parsed problem details."""

    def __init__(
        self,
        message: str,
        *,
        status_code: int,
        request: httpx.Request | None = None,
        response: httpx.Response | None = None,
        problem: RFC9457Problem | None = None,
    ) -> None:
        super().__init__(message, request=request, response=response)
        self.status_code = status_code
        self.problem = problem


class BadRequestError(APIStatusError):
    """HTTP 400 Bad Request."""


class AuthenticationError(APIStatusError):
    """HTTP 401 Unauthorized."""


class PermissionDeniedError(APIStatusError):
    """HTTP 403 Forbidden."""


class NotFoundError(APIStatusError):
    """HTTP 404 Not Found."""


class ConflictError(APIStatusError):
    """HTTP 409 Conflict."""


class UnprocessableEntityError(APIStatusError):
    """HTTP 422 Unprocessable Entity."""


class RateLimitError(APIStatusError):
    """HTTP 429 Too Many Requests with parsed retry-after duration."""

    def __init__(
        self,
        message: str,
        *,
        status_code: int = 429,
        request: httpx.Request | None = None,
        response: httpx.Response | None = None,
        problem: RFC9457Problem | None = None,
        retry_after: float | None = None,
    ) -> None:
        super().__init__(
            message,
            status_code=status_code,
            request=request,
            response=response,
            problem=problem,
        )
        self.retry_after = retry_after


class InternalServerError(APIStatusError):
    """HTTP 500 Internal Server Error."""


class BadGatewayError(APIStatusError):
    """HTTP 502 Bad Gateway."""


class ServiceUnavailableError(APIStatusError):
    """HTTP 503 Service Unavailable."""


class GatewayTimeoutError(APIStatusError):
    """HTTP 504 Gateway Timeout."""


def create_api_status_error(
    response: httpx.Response,
    request: httpx.Request | None = None,
) -> APIStatusError:
    """Parse HTTP response and instantiate the matching typed APIStatusError subclass."""
    problem: RFC9457Problem | None = None
    try:
        content_type = response.headers.get("content-type", "")
        if "application/problem+json" in content_type or "application/json" in content_type:
            payload = response.json()
            if isinstance(payload, dict):
                problem = RFC9457Problem.model_validate(payload)
    except Exception:
        problem = None

    detail = problem.detail if problem and problem.detail else response.text
    title = problem.title if problem and problem.title else response.reason_phrase
    msg = f"HTTP {response.status_code} {title}: {detail}".strip()

    status = response.status_code
    if status == 400:
        return BadRequestError(
            msg, status_code=status, request=request, response=response, problem=problem
        )
    if status == 401:
        return AuthenticationError(
            msg, status_code=status, request=request, response=response, problem=problem
        )
    if status == 403:
        return PermissionDeniedError(
            msg, status_code=status, request=request, response=response, problem=problem
        )
    if status == 404:
        return NotFoundError(
            msg, status_code=status, request=request, response=response, problem=problem
        )
    if status == 409:
        return ConflictError(
            msg, status_code=status, request=request, response=response, problem=problem
        )
    if status == 422:
        return UnprocessableEntityError(
            msg, status_code=status, request=request, response=response, problem=problem
        )
    if status == 429:
        retry_after = _parse_retry_after(response.headers.get("retry-after"))
        return RateLimitError(
            msg,
            status_code=status,
            request=request,
            response=response,
            problem=problem,
            retry_after=retry_after,
        )
    if status == 500:
        return InternalServerError(
            msg, status_code=status, request=request, response=response, problem=problem
        )
    if status == 502:
        return BadGatewayError(
            msg, status_code=status, request=request, response=response, problem=problem
        )
    if status == 503:
        return ServiceUnavailableError(
            msg, status_code=status, request=request, response=response, problem=problem
        )
    if status == 504:
        return GatewayTimeoutError(
            msg, status_code=status, request=request, response=response, problem=problem
        )

    return APIStatusError(
        msg, status_code=status, request=request, response=response, problem=problem
    )


def _parse_retry_after(header_val: str | None) -> float | None:
    """Parse Retry-After header as either seconds or IMF-fixdate (RFC 9110 Section 10.2.3)."""
    if not header_val:
        return None
    header_clean = header_val.strip()
    try:
        return max(0.0, float(header_clean))
    except ValueError:
        pass
    try:
        target_date = parsedate_to_datetime(header_clean)
        diff = target_date.timestamp() - time.time()
        return max(0.0, diff)
    except Exception:
        return None


# ============================================================================
# Resilience: Retry and Backoff Policy
# ============================================================================


class RetryPolicy(BaseModel):
    """Configurable exponential backoff policy with Full Jitter and idempotency gating."""

    model_config = ConfigDict(frozen=True)

    max_retries: int = Field(default=2, ge=0)
    initial_delay: float = Field(default=0.05, ge=0.0)
    max_delay: float = Field(default=2.0, ge=0.0)
    backoff_factor: float = Field(default=2.0, ge=1.0)
    jitter: bool = True

    def is_retryable(
        self,
        method: str,
        *,
        exc: Exception | None = None,
        response: httpx.Response | None = None,
        has_idempotency_key: bool = False,
    ) -> bool:
        """
        Determine whether a failed request is safe to retry.

        Safety boundaries:
        - Pre-wire socket errors are safe for ALL methods.
        - In-flight network errors require method idempotency or an Idempotency-Key.
        - Status codes 408, 429 are always retryable.
        - Status codes 500, 502, 503, 504 require method idempotency or an Idempotency-Key.
        - Client error codes (400, 401, 403, 404, 422) are terminal.
        """
        is_idempotent_method = method.upper() in {
            "GET",
            "HEAD",
            "PUT",
            "DELETE",
            "OPTIONS",
            "TRACE",
        }
        is_safe_mutation = is_idempotent_method or has_idempotency_key

        if exc is not None:
            if isinstance(exc, (httpx.ConnectError, httpx.ConnectTimeout, httpx.PoolTimeout)):
                return True
            if isinstance(exc, (httpx.ReadTimeout, httpx.WriteTimeout, httpx.RemoteProtocolError)):
                return is_safe_mutation
            return False

        if response is not None:
            status = response.status_code
            if status in {408, 429}:
                return True
            if status in {500, 502, 503, 504}:
                return is_safe_mutation
            return False

        return False

    def compute_delay(self, attempt: int, response: httpx.Response | None = None) -> float:
        """Compute backoff delay with Full Jitter, respecting Retry-After directives."""
        if response is not None:
            server_delay = _parse_retry_after(response.headers.get("retry-after"))
            if server_delay is not None:
                return min(self.max_delay, server_delay)

        calculated = min(self.max_delay, self.initial_delay * (self.backoff_factor**attempt))
        if self.jitter and calculated > 0.0:
            return random.uniform(0.0, calculated)  # noqa: S311
        return calculated


# ============================================================================
# Idiomatic Auto-Pagination Async Iterator
# ============================================================================


class AsyncCursorPaginator[T](AsyncIterator[T]):
    """
    Two-tier auto-paging asynchronous iterator.

    Exposes individual items via __anext__ while fetching pages on-demand.
    Includes cursor cycle detection to prevent infinite request loops.
    """

    def __init__(
        self,
        page_fetcher: Callable[[str | None], Coroutine[Any, Any, PageResponse[T]]],
        *,
        initial_cursor: str | None = None,
        max_page_limit: int = 1000,
    ) -> None:
        self._page_fetcher = page_fetcher
        self._current_cursor = initial_cursor
        self._has_more: bool = True
        self._buffer: list[T] = []
        self._seen_cursors: set[str] = set()
        self._closed: bool = False
        self._page_count: int = 0
        self._max_page_limit = max_page_limit

    def __aiter__(self) -> AsyncCursorPaginator[T]:
        return self

    async def __anext__(self) -> T:
        if self._closed:
            raise StopAsyncIteration

        # Advance across empty intermediate pages until an item arrives or the stream ends.
        while not self._buffer:
            if not self._has_more:
                raise StopAsyncIteration

            if self._page_count >= self._max_page_limit:
                raise PaginationLoopError(
                    f"Safety limit reached: exceeded {self._max_page_limit} pages"
                )

            page = await self._page_fetcher(self._current_cursor)
            self._page_count += 1

            # Detect cursor cycle loops
            next_c = page.next_cursor
            if next_c is not None and next_c in self._seen_cursors:
                raise PaginationLoopError(f"Infinite cursor cycle detected for cursor: {next_c}")

            if next_c is not None:
                self._seen_cursors.add(next_c)

            self._current_cursor = next_c
            self._has_more = page.has_more and (next_c is not None)
            self._buffer.extend(page.items)

        return self._buffer.pop(0)

    async def to_list(self, *, max_items: int | None = None) -> list[T]:
        """Convenience method to consume the iterator up to max_items."""
        items: list[T] = []
        async for item in self:
            items.append(item)
            if max_items is not None and len(items) >= max_items:
                break
        return items

    async def aclose(self) -> None:
        """Close the iterator and release internal buffers."""
        self._closed = True
        self._buffer.clear()


# ============================================================================
# High-Level Reference SDK Client and Resource Namespaces
# ============================================================================


class OrdersResource:
    """Namespaced resource client for Order management."""

    def __init__(self, client: ReferenceSDKClient) -> None:
        self._client = client

    async def create(
        self,
        *,
        customer_id: str,
        amount_cents: int,
        currency: str = "USD",
        idempotency_key: str | None = None,
    ) -> Order:
        """Create an order with automatic or user-supplied idempotency key."""
        payload = {
            "customer_id": customer_id,
            "amount_cents": amount_cents,
            "currency": currency,
        }
        resp = await self._client.request(
            "POST",
            "/v1/orders",
            json=payload,
            idempotency_key=idempotency_key,
        )
        return Order.model_validate(resp.json())

    async def get(self, order_id: str) -> Order:
        """Retrieve an order by ID."""
        resp = await self._client.request("GET", f"/v1/orders/{order_id}")
        return Order.model_validate(resp.json())

    def list(
        self,
        *,
        limit: int = 20,
        cursor: str | None = None,
    ) -> AsyncCursorPaginator[Order]:
        """Return an auto-paginating asynchronous iterator over orders."""

        async def _fetch_page(c: str | None) -> PageResponse[Order]:
            params: dict[str, Any] = {"limit": limit}
            if c is not None:
                params["cursor"] = c
            resp = await self._client.request("GET", "/v1/orders", params=params)
            data = resp.json()
            return PageResponse[Order](
                items=[Order.model_validate(item) for item in data.get("items", [])],
                next_cursor=data.get("next_cursor"),
                has_more=data.get("has_more", False),
                total_count=data.get("total_count"),
            )

        return AsyncCursorPaginator(_fetch_page, initial_cursor=cursor)


class ReferenceSDKClient:
    """
    Reference HTTP client library demonstrating distinguished-level engineering:
    - Automatic Idempotency-Key generation and reuse across retries.
    - Full Jitter exponential backoff.
    - Typed RFC 9457 Problem Details error translation.
    - Zero-leak resource scoping and async context management.
    """

    def __init__(
        self,
        base_url: str = "https://api.example.com",
        *,
        api_key: str = "test-api-key",
        transport: httpx.AsyncBaseTransport | None = None,
        retry_policy: RetryPolicy | None = None,
        timeout: float = 5.0,
    ) -> None:
        self.base_url = base_url.rstrip("/")
        self.api_key = api_key
        self.retry_policy = retry_policy or RetryPolicy()
        self._transport = transport
        self._http_client = httpx.AsyncClient(
            base_url=self.base_url,
            transport=self._transport,
            timeout=timeout,
        )
        self.orders = OrdersResource(self)

    async def request(
        self,
        method: str,
        path: str,
        *,
        params: dict[str, Any] | None = None,
        json: dict[str, Any] | None = None,
        headers: dict[str, str] | None = None,
        idempotency_key: str | None = None,
    ) -> httpx.Response:
        """
        Execute an HTTP request with built-in retries, idempotency key preservation,
        and typed error mapping.
        """
        req_headers = {
            "Authorization": f"Bearer {self.api_key}",
            "User-Agent": "IdiomaticSDK/1.0.0 (Python 3.14)",
            "Accept": "application/json, application/problem+json",
        }
        if headers:
            req_headers.update(headers)

        # Non-idempotent mutations get an Idempotency-Key
        method_upper = method.upper()
        has_idempotency_key = False
        if method_upper in {"POST", "PATCH"}:
            if not idempotency_key:
                idempotency_key = str(uuid.uuid4())
            req_headers["Idempotency-Key"] = idempotency_key
            has_idempotency_key = True
        elif idempotency_key:
            req_headers["Idempotency-Key"] = idempotency_key
            has_idempotency_key = True

        attempt = 0
        while True:
            attempt += 1
            httpx_req = self._http_client.build_request(
                method=method_upper,
                url=path,
                params=params,
                json=json,
                headers=req_headers,
            )

            response: httpx.Response | None = None
            captured_exc: Exception | None = None

            try:
                response = await self._http_client.send(httpx_req)
            except httpx.ConnectError as exc:
                captured_exc = exc
            except httpx.ConnectTimeout as exc:
                captured_exc = exc
            except httpx.ReadTimeout as exc:
                captured_exc = exc
            except httpx.WriteTimeout as exc:
                captured_exc = exc
            except httpx.PoolTimeout as exc:
                captured_exc = exc
            except httpx.RemoteProtocolError as exc:
                captured_exc = exc
            except httpx.TransportError as exc:
                captured_exc = exc

            # Evaluate retry eligibility
            should_retry = False
            if attempt <= self.retry_policy.max_retries:
                should_retry = self.retry_policy.is_retryable(
                    method_upper,
                    exc=captured_exc,
                    response=response,
                    has_idempotency_key=has_idempotency_key,
                )

            if should_retry:
                delay = self.retry_policy.compute_delay(attempt, response=response)
                await asyncio.sleep(delay)
                continue

            # Terminal exception handling
            if captured_exc is not None:
                if isinstance(captured_exc, (httpx.ConnectError, httpx.PoolTimeout)):
                    raise APIConnectionError(
                        f"Failed to connect to host: {captured_exc}",
                        request=httpx_req,
                    ) from captured_exc
                if isinstance(
                    captured_exc, (httpx.ConnectTimeout, httpx.ReadTimeout, httpx.WriteTimeout)
                ):
                    raise APITimeoutError(
                        f"Request timed out during transport: {captured_exc}",
                        request=httpx_req,
                    ) from captured_exc
                raise TransportError(
                    f"Underlying transport failed: {captured_exc}",
                    request=httpx_req,
                ) from captured_exc

            if response is None:
                raise RuntimeError("Response is unexpectedly None after send attempt.")

            if response.is_error:
                raise create_api_status_error(response, request=httpx_req)

            return response

    async def aclose(self) -> None:
        """Close the underlying HTTP client transport pool."""
        await self._http_client.aclose()

    async def __aenter__(self) -> ReferenceSDKClient:
        return self

    async def __aexit__(self, *args: Any) -> None:
        await self.aclose()
