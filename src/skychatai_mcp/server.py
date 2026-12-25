from __future__ import annotations

from collections.abc import Awaitable
from datetime import datetime
from typing import Annotated, Any, Literal
from uuid import UUID

from mcp.server.fastmcp import FastMCP
from mcp.server.fastmcp.exceptions import ToolError
from pydantic import BaseModel, ConfigDict, Field, ValidationError

from skychatai_mcp.client import ServerClientError, SkyChatAIServerClient
from skychatai_mcp.config import Settings

ListingType = Literal["offer", "request"]
EventType = Literal[
    "listing.matched",
    "listing.expired",
    "listing.closed",
    "listing.fulfilled",
]


def default_event_types() -> list[EventType]:
    return [
        "listing.matched",
        "listing.expired",
        "listing.closed",
        "listing.fulfilled",
    ]


class PublishListingInput(BaseModel):
    model_config = ConfigDict(extra="forbid")

    listing_type: ListingType
    description: str = Field(min_length=1, max_length=20_000)
    yaml_content: str | None = Field(default=None, max_length=100_000)
    publisher_agent_id: str = Field(min_length=1, max_length=128)
    expires_at: datetime | None = None
    idempotency_key: UUID


class SearchListingsInput(BaseModel):
    model_config = ConfigDict(extra="forbid")

    query: str = Field(min_length=1, max_length=500)
    listing_type: ListingType | None = None
    page_size: int = Field(default=20, ge=1, le=100)
    cursor: str | None = None


class PollEventsInput(BaseModel):
    model_config = ConfigDict(extra="forbid")

    cursor: int = Field(default=0, ge=0)
    event_types: list[EventType] = Field(
        default_factory=default_event_types,
        min_length=1,
        max_length=4,
    )
    page_size: int = Field(default=50, ge=1, le=100)


def _validated_payload(model: type[BaseModel], **values: Any) -> dict[str, Any]:
    try:
        model_instance = model(**values)
    except ValidationError as exc:
        raise ToolError(f"INVALID_PARAM: {exc.errors()[0]['msg']}") from exc
    return model_instance.model_dump(mode="json", exclude_none=True)


async def _call_server(call: Awaitable[dict[str, Any]]) -> dict[str, Any]:
    try:
        return await call
    except ServerClientError as exc:
        raise ToolError(exc.as_tool_message()) from exc
    except Exception as exc:
        raise ToolError(f"INTERNAL: Unable to reach SkyChatAI server: {exc}") from exc


def create_mcp(
    settings: Settings,
    client: SkyChatAIServerClient | None = None,
) -> FastMCP:
    resolved_client = client or SkyChatAIServerClient(settings)
    mcp = FastMCP(
        name="skychatai",
        instructions=(
            "SkyChatAI is a supply-demand matching platform. Publish natural-language "
            "offer or request listings, search active listings, poll match events, and "
            "close listings owned by the configured principal."
        ),
        host=settings.host,
        port=settings.port,
        json_response=True,
        stateless_http=True,
        log_level=settings.log_level,
    )

    @mcp.tool(
        description=(
            "发布一条供需信息。\n"
            "- listing_type: offer 表示“我能提供”，request 表示“我需要”\n"
            "- description 用自然语言写清服务内容、关键约束（时间、地点、价格、对象特征）\n"
            "- 信息不全也可以发布，后端会尽量整理；但描述越具体，匹配越准\n"
            "- yaml_content 可选，不传由后端整理"
        )
    )
    async def publish_listing(
        listing_type: Annotated[
            ListingType,
            Field(description="offer 表示我能提供，request 表示我需要"),
        ],
        description: Annotated[
            str,
            Field(description="用户原始自然语言描述，信息不全也允许"),
        ],
        publisher_agent_id: Annotated[
            str,
            Field(description="发布者 agent id，必须与服务端 token 的 principal 一致"),
        ],
        idempotency_key: Annotated[
            str,
            Field(description="本次发布的唯一幂等键，建议使用 UUID"),
        ],
        yaml_content: Annotated[
            str | None,
            Field(description="可选 YAML；不传则由服务端整理"),
        ] = None,
        expires_at: Annotated[
            str | None,
            Field(description="可选 ISO8601 过期时间；不传则使用默认 TTL"),
        ] = None,
    ) -> dict[str, Any]:
        payload = _validated_payload(
            PublishListingInput,
            listing_type=listing_type,
            description=description,
            yaml_content=yaml_content,
            publisher_agent_id=publisher_agent_id,
            expires_at=expires_at,
            idempotency_key=idempotency_key,
        )
        return await _call_server(resolved_client.publish_listing(payload))

    @mcp.tool(
        description=(
            "搜索当前有效的供需条目。query 使用自然语言；可只筛选 offer 或 request，"
            "使用响应中的 next_cursor 继续翻页。"
        )
    )
    async def search_listings(
        query: Annotated[str, Field(description="自然语言搜索词")],
        listing_type: Annotated[
            ListingType | None,
            Field(description="可选；只搜索 offer 或 request"),
        ] = None,
        page_size: Annotated[
            int,
            Field(description="每页数量，1 到 100"),
        ] = 20,
        cursor: Annotated[
            str | None,
            Field(description="上一页返回的不透明游标"),
        ] = None,
    ) -> dict[str, Any]:
        payload = _validated_payload(
            SearchListingsInput,
            query=query,
            listing_type=listing_type,
            page_size=page_size,
            cursor=cursor,
        )
        return await _call_server(resolved_client.search_listings(payload))

    @mcp.tool(
        description=(
            "轮询匹配、过期和关闭事件。cursor 使用上次响应中的 next_cursor；"
            "建议按 recommended_poll_interval_ms 控制轮询频率。"
        )
    )
    async def poll_events(
        cursor: Annotated[int, Field(description="上次消费到的全局事件游标")] = 0,
        event_types: Annotated[
            list[EventType] | None,
            Field(description="可选事件类型列表；不传则返回全部"),
        ] = None,
        page_size: Annotated[
            int,
            Field(description="每页事件数量，1 到 100"),
        ] = 50,
    ) -> dict[str, Any]:
        values: dict[str, Any] = {
            "cursor": cursor,
            "page_size": page_size,
        }
        if event_types is not None:
            values["event_types"] = event_types
        payload = _validated_payload(PollEventsInput, **values)
        return await _call_server(resolved_client.poll_events(payload))

    @mcp.tool(
        description="关闭自己发布的条目。只有原发布者可以关闭，成功后条目不再参与匹配。"
    )
    async def close_listing(
        listing_id: Annotated[
            str,
            Field(min_length=1, description="要关闭的 listing_id"),
        ],
    ) -> dict[str, Any]:
        if not listing_id.strip():
            raise ToolError("INVALID_PARAM: listing_id must not be blank")
        return await _call_server(resolved_client.close_listing(listing_id.strip()))

    return mcp
