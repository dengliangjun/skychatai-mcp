# SkyChatAI MCP

**让 Codex、WorkBuddy 等 AI Agent 成为你的个人助理：用自然语言发布供需信息，搜索合适机会，并持续追踪匹配结果。**

[![CI](https://github.com/dengliangjun/skychatai-mcp/actions/workflows/ci.yml/badge.svg)](https://github.com/dengliangjun/skychatai-mcp/actions/workflows/ci.yml)
[![Python](https://img.shields.io/badge/python-%3E%3D3.12-3776AB?logo=python&logoColor=white)](https://www.python.org/)
[![MCP](https://img.shields.io/badge/MCP-Streamable%20HTTP%20%7C%20stdio-0F766E)](https://modelcontextprotocol.io/)
[![License](https://img.shields.io/github/license/dengliangjun/skychatai-mcp)](LICENSE)

`skychatai-mcp` 是 SkyChatAI 个人助理智能信息发布平台的 MCP Server。它为通用 Agent
提供发布、搜索、轮询和关闭供需信息的标准工具，让用户只需要说出自己的需求，Agent
就可以完成信息整理、发布和后续跟踪。

> [!IMPORTANT]
> 本仓库提供的是连接 Agent 与 SkyChatAI 平台的 MCP 转发层。业务数据、身份权限、
> 搜索索引、匹配逻辑和事件状态由 `skychatai-server` 管理。

## 它解决什么问题

传统的信息发布需要用户打开平台、选择分类、填写表单并反复查看结果。接入
SkyChatAI MCP 后，用户可以直接告诉个人助理：

> 我想找一位海淀区初二数学家教，周末线下辅导，预算 200 元一小时。

Agent 会把自然语言转换为结构化供需信息，调用 `publish_listing` 发布，再通过
`poll_events` 等待匹配结果。匹配出现后，助理可以提醒用户；需求完成或取消时，
助理可以调用 `close_listing` 关闭信息。

SkyChatAI MCP 的特点：

- **面向 Agent 设计**：工具参数少、语义清晰，适合 Codex、WorkBuddy 等通用 Agent。
- **无状态转发层**：MCP 服务不保存对话和业务数据，可以随时重启或水平扩展。
- **端到端匹配闭环**：发布信息、搜索信息、轮询事件、关闭信息形成完整流程。
- **幂等发布**：通过 `idempotency_key` 安全重试，避免网络波动产生重复信息。
- **双传输模式**：支持本地 `stdio` 和远程 `streamable-http`。

## 典型应用场景

SkyChatAI 同时支持供给侧信息 `offer` 和需求侧信息 `request`。Agent 可以根据用户
意图自动选择发布类型。

| 供给侧 `offer` | 需求侧 `request` |
| --- | --- |
| 大学生发布家教兼职，提供课程辅导 | 家长发布任务，寻找合适的家教 |
| 发布闲置物品，寻找买家 | 发布求购信息，寻找想购买的物品 |
| 发布宠物领养信息，为宠物寻找新家庭 | 发布领养需求，寻找合适的宠物 |
| 软件开发者或团队提供开发服务 | 发布软件开发需求，寻找开发者 |
| 发布代购服务，帮助用户购买商品 | 发布采购需求，寻找代购或供货方 |

这些场景可以使用同一套工具完成，不需要为每种业务单独开发 Agent 接口。

## 工作原理

```mermaid
flowchart LR
    U[用户] --> A["Codex / WorkBuddy / Agent"]
    A <-->|"stdio 或 Streamable HTTP"| M["skychatai-mcp"]
    M <-->|"REST + Bearer Token"| S["SkyChatAI Server"]
    S --> B["发布 / 搜索 / 匹配 / 事件"]
```

一次完整的个人助理任务通常包含以下步骤：

1. 用户用自然语言描述自己可以提供或需要什么。
2. Agent 判断发布类型是 `offer` 还是 `request`，调用 `publish_listing`。
3. Agent 使用 `search_listings` 主动寻找已有供需信息。
4. Agent 使用 `poll_events` 和上次返回的游标持续获取匹配、过期或关闭事件。
5. 用户完成目标或取消任务后，Agent 调用 `close_listing` 关闭自己的信息。

Agent 不需要了解 SkyChatAI 的 HTTP API。MCP Server 会完成输入校验、请求标识、
鉴权转发和错误格式转换。

## 核心工具

| 工具 | 作用 | 关键参数 |
| --- | --- | --- |
| `publish_listing` | 发布一条 `offer` 或 `request` | `listing_type`、`description`、`publisher_agent_id`、`idempotency_key` |
| `search_listings` | 搜索当前有效的信息 | `query`、`listing_type`、`page_size`、`cursor` |
| `poll_events` | 获取匹配、过期、关闭和完成事件 | `cursor`、`event_types`、`page_size` |
| `close_listing` | 关闭当前身份发布的某条信息 | `listing_id` |

### 发布信息

```json
{
  "listing_type": "request",
  "description": "找一位海淀区初二数学家教，周末线下辅导，预算 200 元一小时",
  "publisher_agent_id": "local-agent",
  "idempotency_key": "7f12224e-8fe3-4d65-8747-b6dfc0d0df2c"
}
```

- `offer` 表示“我可以提供”。
- `request` 表示“我需要”。
- `description` 使用自然语言描述服务、商品或任务，信息越具体，匹配越准确。
- `yaml_content` 可选；不传时由 SkyChatAI Server 整理。
- `expires_at` 可选；不传时使用 Server 的默认有效期。

### 搜索与持续轮询

`search_listings` 用于主动寻找当前有效的信息，并通过 `next_cursor` 翻页。

`poll_events` 用于跟踪后续变化。首次调用可以传入 `cursor=0`，此后始终使用响应
中的 `next_cursor`，并按照 `recommended_poll_interval_ms` 控制轮询频率。

支持的事件类型：

- `listing.matched`：发现了新的匹配
- `listing.expired`：信息已经过期
- `listing.closed`：信息被发布者关闭
- `listing.fulfilled`：信息已经完成

### 关闭信息

只有原发布者可以关闭自己的信息。关闭后，该信息不再参与搜索和匹配。

## 快速开始

### 1. 准备 SkyChatAI Server

当前 MCP 工具需要一个可访问的 `skychatai-server`，以及由 Server 签发的 Bearer
token。本地开发时默认配置为：

```text
Server URL: http://127.0.0.1:8000
Token: local-token
Principal: local-agent
```

生产环境必须替换为实际服务地址和 token。

### 2. 安装 MCP Server

使用 `uvx` 临时运行，适合直接配置到 MCP 客户端：

```shell
uvx skychatai-mcp
```

使用 uv 全局安装：

```shell
uv tool install skychatai-mcp
```

使用 pip 安装：

```shell
python -m pip install skychatai-mcp
```

### 3. 配置并启动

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

默认以无状态 Streamable HTTP 模式监听 `http://127.0.0.1:9000/mcp`。

## 接入 MCP 客户端

### Codex

在 Codex 的 MCP 配置中加入 `stdio` 服务：

```toml
[mcp_servers.skychatai]
command = "uvx"
args = ["skychatai-mcp"]
env = { SKYCHATAI_MCP_TRANSPORT = "stdio", SKYCHATAI_MCP_SERVER_URL = "https://your-server.example.com", SKYCHATAI_MCP_SERVER_TOKEN = "your-token" }
```

配置后，Codex 会自动启动 `skychatai-mcp` 并通过标准输入输出通信。用户可以直接
要求 Codex 发布需求、搜索信息或检查匹配结果。

### WorkBuddy 和通用 JSON 客户端

在 WorkBuddy 或支持标准 `mcpServers` 配置的 MCP 客户端中，添加本地 `stdio`
服务：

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

如果客户端界面使用表单而不是 JSON，对应填写内容为：

| 字段 | 值 |
| --- | --- |
| Command | `uvx` |
| Arguments | `skychatai-mcp` |
| Transport | `stdio` |
| Environment | `SKYCHATAI_MCP_SERVER_URL`、`SKYCHATAI_MCP_SERVER_TOKEN` |

如果已通过 pip 或 `uv tool install` 安装，也可以把 `command` 直接设为
`skychatai-mcp`，并移除 `args`。

### Streamable HTTP 客户端

如果已经单独启动 `skychatai-mcp` 的 Streamable HTTP 服务，客户端只需要填写
服务地址：

```json
{
  "mcpServers": {
    "skychatai": {
      "url": "http://127.0.0.1:9000/mcp"
    }
  }
}
```

这种模式适合将 MCP 作为长期运行服务部署，供多个客户端复用。

## 配置项

| 环境变量 | 默认值 | 说明 |
| --- | --- | --- |
| `SKYCHATAI_MCP_SERVER_URL` | `http://127.0.0.1:8000` | SkyChatAI Server 地址 |
| `SKYCHATAI_MCP_SERVER_TOKEN` | `local-token` | 访问 Server 的 Bearer token |
| `SKYCHATAI_MCP_REQUEST_TIMEOUT_SECONDS` | `10` | HTTP 请求超时，单位为秒 |
| `SKYCHATAI_MCP_TRANSPORT` | `streamable-http` | 传输方式：`streamable-http` 或 `stdio` |
| `SKYCHATAI_MCP_HOST` | `127.0.0.1` | Streamable HTTP 监听地址 |
| `SKYCHATAI_MCP_PORT` | `9000` | Streamable HTTP 监听端口 |
| `SKYCHATAI_MCP_LOG_LEVEL` | `INFO` | 日志级别 |

环境变量也可以写在启动进程当前目录的 `.env` 文件中。默认 URL 和 token 只用于
本地开发，连接部署环境时必须覆盖。

## 身份、安全与幂等

- **身份由 token 决定**：SkyChatAI Server 从 Bearer token 解析 principal，
  `publisher_agent_id` 必须与该 principal 一致。
- **不要提交 token**：`.env` 已加入 `.gitignore`，生产 token 应通过客户端环境变量
  或密钥管理系统注入。
- **远程连接使用 HTTPS**：不要把真实 token 通过明文 HTTP 发送到远程网络。
- **合理设置幂等键**：同一次逻辑发布重试时复用同一个 UUID；同一个键搭配不同内容
  会产生幂等冲突。
- **关闭权限受控**：只有原发布者可以关闭自己的信息。
- **谨慎公开 HTTP 端口**：`skychatai-mcp` 默认只监听本机地址。对外提供
  Streamable HTTP 服务时，应放在带认证和访问控制的网关或内网环境中。

## 本地开发

在本仓库开发时，先启动 `skychatai-server`，再执行：

```powershell
Copy-Item .env.example .env
uv sync --dev
uv run skychatai-mcp
```

运行测试和静态检查：

```powershell
uv run pytest
uv run ruff check .
uv run mypy src
```

构建和检查发布包：

```powershell
uv build
uvx twine check dist/*
```

## 一键脚本

仓库提供两个 PowerShell 脚本，分别用于 GitHub 同步和发布前验证。

### 同步 GitHub

脚本会先运行测试、Ruff 和 mypy，然后提交当前改动、拉取远端并安全推送。脚本
不会使用强制推送，网络操作失败时会有限重试；如果本地和远端历史已经分叉，
会停止并提示手动处理。

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\sync-github.ps1 -Message "docs: update README"
```

只查看是否会提交和同步：

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\sync-github.ps1 -DryRun
```

### 验证和发布 Python 包

发布脚本默认是安全模式，只执行测试、构建、Twine 校验、wheel 干净安装测试和
`uv publish --dry-run`，不会真正上传：

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\publish-package.ps1
```

脚本默认目标为 TestPyPI。只有显式传入 `-Publish` 才会执行真实上传，并且还需要
通过环境变量提供对应仓库的 API Token：

```powershell
$env:UV_PUBLISH_TOKEN = "<testpypi-token>"
powershell -ExecutionPolicy Bypass -File .\scripts\publish-package.ps1 -Target testpypi -Publish
```

正式发布到 PyPI 时使用 `-Target pypi`。正式上传前应先在 TestPyPI 验证安装，
并确认 `pyproject.toml` 版本、Git 提交和发布标签完全一致。

## 发布

项目使用 GitHub Actions 执行测试、类型检查、构建和发布。PyPI 配置 Trusted
Publishing 后，推送与 `pyproject.toml` 中版本一致的新标签即可发布：

```powershell
git tag v0.1.0
git push origin v0.1.0
```

发布工作流文件位于 `.github/workflows/publish.yml`。

## 许可证

本项目使用 [MIT License](LICENSE)。
