from __future__ import annotations

import json
from typing import Any

import httpx
import pytest

from skychatai_mcp.client import ServerClientError, SkyChatAIServerClient
from skychatai_mcp.config import Settings


def make_client(handler: Any) -> SkyChatAIServerClient:
    settings = Settings(
        server_url="http://server.test",
        server_token="secret-token",
    )
    return SkyChatAIServerClient(
        settings,
        transport=httpx.MockTransport(handler),
    )


async def test_client_forwards_auth_request_id_and_payload() -> None:
    captured: dict[str, Any] = {}

    def handler(request: httpx.Request) -> httpx.Response:
        captured["url"] = str(request.url)
        captured["authorization"] = request.headers["Authorization"]
        captured["request_id"] = request.headers["X-Request-Id"]
        captured["payload"] = json.loads(request.content)
        return httpx.Response(
            200,
            json={"listing_id": "lst_1", "status": "accepted"},
        )

    client = make_client(handler)
    result = await client.publish_listing({"description": "找家教"})

    assert result["listing_id"] == "lst_1"
    assert captured["url"] == "http://server.test/v1/listings/publish"
    assert captured["authorization"] == "Bearer secret-token"
    assert captured["request_id"]
    assert captured["payload"] == {"description": "找家教"}


async def test_client_surfaces_server_error() -> None:
    def handler(request: httpx.Request) -> httpx.Response:
        return httpx.Response(
            409,
            headers={"X-Request-Id": "req-1"},
            json={
                "error_code": "IDEMPOTENCY_CONFLICT",
                "message": "Idempotency key conflict",
                "request_id": "req-1",
            },
        )

    client = make_client(handler)
    with pytest.raises(ServerClientError) as error:
        await client.publish_listing({})

    assert error.value.error_code == "IDEMPOTENCY_CONFLICT"
    assert error.value.status_code == 409
    assert "req-1" in error.value.as_tool_message()
