# skychatai-mcp

面向通用 Agent 的无状态 SkyChatAI MCP Server。它负责参数校验和 HTTP 转发，
不保存业务数据或对话状态。

本包是 MCP 客户端与 `skychatai-server` 之间的转发层。安装后仍需准备一个可访问的
SkyChatAI Server 地址，以及与身份绑定的 Bearer token。

## 环境要求

- Python 3.12 或更高版本
- 可访问的 `skychatai-server`

## 安装

使用 pip 安装为命令行工具：

```shell
python -m pip install skychatai-mcp
```

使用 uv 全局安装：

```shell
uv tool install skychatai-mcp
```

也可以不单独安装，由 uv 临时运行：

```shell
uvx skychatai-mcp
```

安装完成后会提供 `skychatai-mcp` 命令。

## 配置

服务通过以下环境变量配置：

| 环境变量 | 默认值 | 说明 |
| --- | --- | --- |
| `SKYCHATAI_MCP_SERVER_URL` | `http://127.0.0.1:8000` | SkyChatAI Server 地址 |
| `SKYCHATAI_MCP_SERVER_TOKEN` | `local-token` | 访问 Server 的 Bearer token |
| `SKYCHATAI_MCP_REQUEST_TIMEOUT_SECONDS` | `10` | HTTP 请求超时，单位为秒 |
| `SKYCHATAI_MCP_TRANSPORT` | `streamable-http` | 传输方式：`streamable-http` 或 `stdio` |
| `SKYCHATAI_MCP_HOST` | `127.0.0.1` | Streamable HTTP 监听地址 |
| `SKYCHATAI_MCP_PORT` | `9000` | Streamable HTTP 监听端口 |
| `SKYCHATAI_MCP_LOG_LEVEL` | `INFO` | 日志级别 |

本地默认值只适用于开发。连接已部署的服务时，必须替换 `SERVER_URL` 和
`SERVER_TOKEN`。

环境变量也可以通过进程当前工作目录下的 `.env` 文件提供。全局安装的命令不会
自动读取源码仓库中的 `.env.example`。

## Streamable HTTP

分别在当前终端设置 Server 地址和 token，然后启动服务。

PowerShell：

```powershell
$env:SKYCHATAI_MCP_SERVER_URL = "https://your-server.example.com"
$env:SKYCHATAI_MCP_SERVER_TOKEN = "your-token"
skychatai-mcp
```

bash：

```bash
export SKYCHATAI_MCP_SERVER_URL="https://your-server.example.com"
export SKYCHATAI_MCP_SERVER_TOKEN="your-token"
skychatai-mcp
```

默认在 `http://127.0.0.1:9000/mcp` 提供无状态 Streamable HTTP 服务。MCP 客户端
可以这样配置：

```json
{
  "mcpServers": {
    "skychatai": {
      "url": "http://127.0.0.1:9000/mcp"
    }
  }
}
```

## stdio

MCP 客户端可以直接启动 stdio 模式，无需提前启动一个 HTTP 服务。

```json
{
  "mcpServers": {
    "skychatai": {
      "command": "uvx",
      "args": ["skychatai-mcp"],
      "env": {
        "SKYCHATAI_MCP_TRANSPORT": "stdio",
        "SKYCHATAI_MCP_SERVER_URL": "https://your-server.example.com",
        "SKYCHATAI_MCP_SERVER_TOKEN": "your-token"
      }
    }
  }
}
```

如果已使用 pip 或 `uv tool install` 安装，也可以将 `command` 直接设为
`skychatai-mcp`，并移除 `args`。

## 工具

- `publish_listing`：发布 offer 或 request
- `search_listings`：搜索当前有效条目
- `poll_events`：轮询匹配和状态事件
- `close_listing`：关闭自己的条目

Server 会从 Bearer token 解析身份，因此 `publisher_agent_id` 必须与 token
对应的 principal 一致。

## 本地开发

在本仓库开发时，先启动 `skychatai-server`，再执行：

```powershell
Copy-Item .env.example .env
uv sync --dev
uv run skychatai-mcp
```

质量检查：

```powershell
uv run pytest
uv run ruff check .
uv run mypy src
```

构建发布包：

```powershell
uv build
uvx twine check dist/*
```

GitHub 镜像仓库包含 `.github/workflows/publish.yml`。在 PyPI 配置 Trusted
Publishing 后，创建与项目版本一致的 `v*` 标签即可触发构建、检查并发布。

## 许可证

本项目使用 [MIT License](LICENSE)。
