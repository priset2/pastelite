# MCP server（给 AI 客户端用的剪贴板接口）

`pastelite-mcp` 是一个标准 **stdio MCP server**：Claude Desktop、Cursor、Codex 等支持 MCP 的客户端都可以把它挂成工具，让模型直接读写你的剪贴板、执行系统动作。

它自己不做业务逻辑，只把 MCP 调用转成本机 HTTP 接口（`docs/AGENT-API.md`），所以规则只有一份：**同一套权限、同一套 token、同一套改完立刻反映到面板的行为**。

## 构建

```bash
swift build -c release --product pastelite-mcp
# 产物：.build/release/pastelite-mcp
```

运行前提：PasteLite 正在运行，且 设置 → 模块 → Agent 接口 已开启（默认 `127.0.0.1:47820`，token 在 `~/Library/Application Support/PasteLite/agent-token.txt`）。

## 接入客户端

Claude Desktop（`~/Library/Application Support/Claude/claude_desktop_config.json`）：

```json
{
  "mcpServers": {
    "pastelite": {
      "command": "/Users/you/pastelite/.build/release/pastelite-mcp",
      "env": {
        "PASTELITE_PORT": "47820"
      }
    }
  }
}
```

token 默认从文件读，也可以显式给：

```json
"env": { "PASTELITE_PORT": "47820", "PASTELITE_TOKEN": "……" }
```

Cursor 的 `mcp.json`、其他客户端同理，都是 `command` + `env` 两个字段。

## 协议

- JSON-RPC 2.0，一行一条消息，stdout 只走协议，日志全部走 stderr
- `protocolVersion`: `2025-06-18`
- 方法：`initialize`、`ping`、`tools/list`、`tools/call`、`resources/list`、`resources/read`
- 通知（没有 `id`）不回包

## 工具

| 工具 | 作用 | 关键参数 |
| --- | --- | --- |
| `paste_list` | 列卡片，最新在前 | `limit`（默认 20）、`kind`、`q` |
| `paste_get` | 读一张卡片全文 | `id` |
| `paste_create` | 新建卡片 | `text`、`copy`（默认 true） |
| `paste_copy` | 写入剪贴板 | `id` |
| `paste_paste` | 粘贴到前台应用 | `id`（需辅助功能权限） |
| `paste_delete` | 删除卡片 | `id` |
| `actions_list` | 列所有系统动作与参数 | — |
| `action_run` | 执行动作 | `id`、`value`、`confirm` |
| `categories_list` | 列分类 | — |
| `category_create` | 新建分类 | `name` |
| `stats` | 使用统计 | — |
| `recording_get` | 查询是否暂停记录 | — |
| `recording_set` | 暂停 / 恢复记录 | `paused`（true 暂停，false 恢复） |

共 13 个工具。

几条约定：

- `paste_list` 的 `q` 和面板搜索是同一套语法：空白分开的多个词都要命中，图片上 OCR 出的文字也参与。参数值会按 RFC 3986 做 URL 转义，`&`、`#`、空格、中文都安全。
- **标记为 Secret 的卡片在这里完全不存在**：不会出现在 `paste_list` 的结果里，`paste_get` / `paste_copy` / `paste_paste` / `paste_delete` 按 id 调用返回 `isError`，原因为 `not_found`。这是刻意的设计——面板里使用 Secret 需要 Touch ID，不能让 MCP 成为绕过验证的后门。
- `recording_set` 暂停后，重启 PasteLite 总会恢复记录。

`value` 的形态跟着动作走：`system.volume` 收 `40`，`system.darkMode` 收 `true`，选择型动作收选项 id 字符串。

破坏性动作（如 `system.emptyTrash`）必须带 `confirm: true`，否则返回 `isError` 且原因为 `needs_confirmation`——这层拦截在 HTTP 接口里，MCP 不会绕过它。

## 资源

| URI | 内容 |
| --- | --- |
| `pastelite://stats` | 统计数据 JSON |
| `pastelite://clip/<id>` | 单张卡片 JSON（`resources/list` 里给最近 10 张） |

## 手工验证

```bash
printf '%s\n' \
  '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}' \
  '{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"paste_list","arguments":{"limit":3}}}' \
  | .build/release/pastelite-mcp
```

## 设计取舍

- **薄。** 不在 MCP 层缓存、不在 MCP 层改数据，避免两套状态打架；面板看到的和模型看到的是同一份。
- **只走 stdio。** 不自带端口，不额外开监听面；认证仍由本地 HTTP 的 Bearer token 负责。
- **可测。** `MCPServer.handle(line:)` 是纯函数式的「一行进、一行出」，`Tests/PasteMCPKitTests` 用假传输层覆盖协议、映射、错误与资源，不需要真起 App。
