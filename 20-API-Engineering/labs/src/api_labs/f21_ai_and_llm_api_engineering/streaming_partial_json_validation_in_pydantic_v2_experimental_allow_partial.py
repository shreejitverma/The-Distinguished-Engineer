"""Streaming partial JSON validation engine using pydantic-core allow_partial.

Implements incremental validation of truncated and in-flight JSON streams
produced by LLMs and streaming inference endpoints using pydantic-core
(2.50.4) experimental_allow_partial flags.
"""

from collections.abc import Iterable, Iterator
from typing import Any, Literal

from pydantic import TypeAdapter, ValidationError

PartialMode = Literal["off", "on", "trailing-strings"]


class StreamingJSONBuffer[T]:
    """Incremental buffer that parses and validates streaming JSON chunks on the fly.

    Wraps pydantic.TypeAdapter to validate incomplete JSON text or bytes
    against a target schema using experimental_allow_partial modes.
    """

    def __init__(
        self,
        schema: type[T] | Any,
        *,
        partial_mode: PartialMode = "trailing-strings",
    ) -> None:
        self.schema: type[T] | Any = schema
        self.partial_mode: PartialMode = partial_mode
        self.adapter: TypeAdapter[T] = TypeAdapter(schema)
        self._buffer: bytearray = bytearray()
        self._last_valid: T | None = None

    @property
    def raw_buffer(self) -> bytes:
        """Return the current accumulated raw buffer bytes."""
        return bytes(self._buffer)

    @property
    def last_valid(self) -> T | None:
        """Return the most recent successfully validated object, or None."""
        return self._last_valid

    def feed(self, chunk: str | bytes | bytearray) -> T | None:
        """Feed a new chunk into the buffer and validate the cumulative payload.

        Returns the validated instance if the buffer is currently valid under
        the configured partial mode. If the chunk ends at an unparseable state
        (e.g., incomplete required non-terminal token or structural boundary),
        returns the prior valid snapshot or None.
        """
        if isinstance(chunk, str):
            self._buffer.extend(chunk.encode("utf-8"))
        else:
            self._buffer.extend(chunk)

        if not self._buffer:
            return None

        allow_partial_arg: bool | Literal["off", "on", "trailing-strings"]
        allow_partial_arg = False if self.partial_mode == "off" else self.partial_mode

        try:
            validated = self.adapter.validate_json(
                self._buffer,
                experimental_allow_partial=allow_partial_arg,
            )
            self._last_valid = validated
            return validated
        except ValidationError:
            # If partial validation fails due to intermediate incomplete token
            # (e.g. required field in non-last element or mid-keyword), retain last valid.
            return self._last_valid

    def is_complete(self) -> bool:
        """Check whether the accumulated buffer forms a fully complete, valid JSON payload."""
        if not self._buffer:
            return False
        try:
            self.adapter.validate_json(self._buffer, experimental_allow_partial=False)
            return True
        except ValidationError:
            return False

    def finish(self) -> T:
        """Finalize validation without partial tolerance.

        Raises ValidationError if the final stream is incomplete or invalid.
        """
        return self.adapter.validate_json(self._buffer, experimental_allow_partial=False)


def stream_partial_json[T](
    chunks: Iterable[str | bytes],
    schema: type[T] | Any,
    *,
    partial_mode: PartialMode = "trailing-strings",
    yield_unchanged: bool = False,
) -> Iterator[T]:
    """Stream chunks of JSON, yielding updated validated partial states.

    By default, only yields when the validated state changes.
    """
    buffer = StreamingJSONBuffer(schema, partial_mode=partial_mode)
    previous: T | None = None

    for chunk in chunks:
        current = buffer.feed(chunk)
        if current is not None and (yield_unchanged or current != previous):
            yield current
            previous = current
