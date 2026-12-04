# PasteLite Agent API（v1）

给 AI agent 用的本地接口：让 agent 把 PasteLite 当作「剪贴板 + 系统控制」的执行端。
设计目标是把软件已有的卡片语义原样暴露出去，**不做一套只有 agent 能用的影子模型**。

## 为什么是本地 HTTP，而不是 URL scheme / MCP

| 方案 | 判断 |
| --- | --- |
| URL scheme（已有 `pastelite://`） | 只能触发固定动作，拿不到返回值，agent 无法"读" |
| 本地 HTTP + JSON | 任何语言/agent 都能调，能读能写，`curl` 就能验证 |
| MCP | 需要额外宿主支持；等 HTTP 稳定后薄封装即可（见文末路线图） |

## 连接方式

- 地址：`http://127.0.0.1:<port>`，默认 `47820`，只监听回环，不对外网开放。
- 鉴权：`Authorization: Bearer <token>`。token 在应用首次启用时生成，存于
  `~/Library/Application Support/PasteLite/agent-token.txt`（权限 600）。
- 开关：设置 → 模块 → Agent 接口。关闭时端口不监听。
- 破坏性动作（清空废纸篓、退出磁盘等）必须显式带 `confirm: true`，否则返回 `needs_confirmation`。

## 统一响应

```json
{ "ok": true,  "data": { } }
{ "ok": false, "error": { "code": "not_found", "message": "没有这张卡片" } }
```

错误码：`unauthorized` `bad_request` `not_found` `needs_confirmation` `unsupported` `failed`。

## 接口

### 健康检查

```
GET /v1/health
→ { "ok": true, "data": { "app": "PasteLite", "version": "0.1.0",
      "accessibility": true, "clips": 42, "actions": 18 } }
```

### 卡片（剪贴板内容）

```
GET  /v1/clips?kind=text&limit=20&q=关键词&category=<分类ID>
POST /v1/clips                { "text": "…", "kind": "text|url|color", "copy": true }
GET  /v1/clips/{id}
POST /v1/clips/{id}/copy      写入系统剪贴板
POST /v1/clips/{id}/paste     粘贴到当前前台应用（需要辅助功能）
DELETE /v1/clips/{id}
```

卡片对象：

```json
{ "id": "6F2A…", "kind": "text", "preview": "Design pass check",
  "text": "Design pass check", "sourceApp": "Google Chrome",
  "createdAt": "2026-12-04T10:22:31Z", "pinned": false,
  "categories": ["work"], "charCount": 17 }
```

> `GET` 列表默认按"最新在前"排序，与面板一致；动作模板不会出现在这里。

### 动作卡片（系统调控 / 可粘贴的配置）

```
GET  /v1/actions                   列出模板 + 当前状态
GET  /v1/actions/{definitionID}    单个动作
POST /v1/actions/{definitionID}    { "value": 40, "confirm": false }
```

动作对象：`id / title / category / parameter（number|toggle|choice）/ destructive / currentValue`。

示例——调音量：

```bash
curl -s -X POST localhost:47820/v1/actions/system.volume \
  -H "Authorization: Bearer $TOKEN" -H 'Content-Type: application/json' \
  -d '{"value": 40}'
```

### 统计

```
GET /v1/stats
→ { "total": 128, "today": 12, "last7Days": 61, "pinned": 3, "actions": 9,
    "characters": 5210, "kinds": [{"name":"text","count":80}],
    "sources": [{"name":"Safari","count":40}], "categories": [], "topActions": [],
    "days": [{"date":"2026-12-04","count":12}], "hours": [0,0,…] }
```

### 分类

```
GET  /v1/categories
POST /v1/categories                 { "name": "本周素材" }
POST /v1/cards/{id}/categories      { "ids": ["work", "本周素材"] }
```

## Agent 调用约定（写给 agent 的提示）

1. 不确定有什么能力时，先 `GET /v1/health` 和 `GET /v1/actions`，不要猜 ID。
2. 用户说"把刚才复制的东西发给 X"→ 先 `GET /v1/clips?limit=1` 拿最新一条，再 `/paste` 或 `/copy`。
3. 用户说"音量调到 40"→ `POST /v1/actions/system.volume {"value":40}`，不要调 `osascript`。
4. 写操作返回 `needs_confirmation` 时，把 `message` 原样告诉用户，别自己加 `confirm: true`。
5. 不要用本接口读取与当前任务无关的历史内容。

## 路线图

- v1.1：`POST /v1/panel { action: "show" }`（让 agent 把面板弹给用户看）
- v1.2：`POST /v1/ai/ask`（把卡片内容交给已配置的模型，返回结果）
- v2：MCP server 薄封装（`tools/list` ↔ `/v1/actions`，`resources/read` ↔ `/v1/clips`）
