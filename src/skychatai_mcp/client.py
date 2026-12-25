from __future__ import annotations

from typing import Any
from uuid import uuid4

import httpx

from skychatai_mcp.config import Settings


class ServerClientError(Exception):
    def __init__(
        self,
        *,
        error_code: str,
        message: str,
        status_code: int,
        request_id: str | None = None,
    ) -> None:
        super().__init__(message)
        self.error_code = error_code
        self.message = message
        self.status_code = status_code
        self.request_id = request_id

    def as_tool_message(self) -> str:
        request_suffix = f" (request_id={self.request_id})" if self.request_id else ""
        return f"{self.error_code}: {self.message}{request_suffix}"


class SkyChatAIServerClient:
    def __init__(
        self,
        settings: Settings,
        transport: httpx.AsyncBaseTransport | None = None,
    ) -> None:
        self._base_url = settings.server_url.rstrip("/")
        self._token = settings.server_token
        self._timeout = settings.request_timeout_seconds
        self._transport = transport

    async def _post(self, path: str, payload: dict[str, Any]) -> dict[str, Any]:
        headers = {
            "Authorization": f"Bearer {self._token}",
            "X-Request-Id": str(uuid4()),
        }
        async with httpx.AsyncClient(
            timeout=self._timeout,
            transport=self._transport,
        ) as client:
            response = await client.post(
                f"{self._base_url}{path}",
                headers=headers,
                json=payload,
            )
        if response.is_error:
            try:
                error = response.json()
            except ValueError:
                error = {}
            raise ServerClientError(
                error_code=str(error.get("error_code", "INTERNAL")),
                message=str(
                    error.get("message", f"Server returned HTTP {response.status_code}")
                ),
                status_code=response.status_code,
                request_id=error.get("request_id") or response.headers.get("X-Request-Id"),
            )
        data = response.json()
        if not isinstance(data, dict):
            raise ServerClientError(
                error_code="INTERNAL",
                message="Server returned a non-object JSON response",
                status_code=response.status_code,
                request_id=response.headers.get("X-Request-Id"),
            )
        return data

    async def publish_listing(self, payload: dict[str, Any]) -> dict[str, Any]:
        return await self._post("/v1/listings/publish", payload)

    async def search_listings(self, payload: dict[str, Any]) -> dict[str, Any]:
        return await self._post("/v1/listings/search", payload)

    async def poll_events(self, payload: dict[str, Any]) -> dict[str, Any]:
        return await self._post("/v1/events/poll", payload)

    async def close_listing(self, listing_id: str) -> dict[str, Any]:
        return await self._post(f"/v1/listings/{listing_id}/close", {})
