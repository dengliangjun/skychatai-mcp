from __future__ import annotations

from skychatai_mcp.config import get_settings
from skychatai_mcp.server import create_mcp


def main() -> None:
    settings = get_settings()
    mcp = create_mcp(settings)
    mcp.run(transport=settings.transport)


if __name__ == "__main__":
    main()
