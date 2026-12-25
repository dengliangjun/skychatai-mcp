from __future__ import annotations

from skychatai_mcp.config import Settings
from skychatai_mcp.server import create_mcp


async def test_mcp_exposes_four_stateless_tools() -> None:
    settings = Settings(
        server_url="http://server.test",
        server_token="secret-token",
    )
    mcp = create_mcp(settings)
    tools = await mcp.list_tools()
    assert {tool.name for tool in tools} == {
        "publish_listing",
        "search_listings",
        "poll_events",
        "close_listing",
    }
