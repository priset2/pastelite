# PasteLite Agent API（v1）

给 AI agent 用的本地接口：让 agent 把 PasteLite 当作「剪贴板 + 系统控制」的执行端。
设计目标是把软件已有的卡片语义原样暴露出去，**不做一套只有 agent 能用的影子模型**。

## 为什么是本地 HTTP，而不是 URL scheme / MCP

| 方案 | 判断 |
| --- | --- |
| URL scheme（已有 `pastelite://`） | 只能触发固定动作，拿不到返回值，agent 无法"读" |
| 本地 HTTP + JSON | 任何语言/agent 都能调，能读能写，`curl` 就能验证 |
| MCP | 需要额外宿主支持；HTTP 稳定后薄封装即可（已提供，见 `docs/MCP.md`） |

## 连接方式

- 地址：`http://127.0.0.1:<port>`，默认 `47820`，只监听回环，不对外网开放。
- 鉴权：`Authorization: Bearer <token>`。token 在应用首次启用时生成，存于
  `~/Library/Application Support/PasteLite/agent-token.txt`（权限 600）。
- 开关：设置 → 模块 → Agent 接口。关闭时端口不监听。
- 破坏性动作（清空废纸篓、推出磁盘等）必须显式带 `confirm: true`，否则返回 `needs_confirmation`。

## 两条硬规则

**Secret 卡片对接口不存在。** 面板里使用 Secret 卡片需要 Touch ID，而任何拿到 token 的本机进程都能调这个接口，
所以它不能成为绕过验证的后门。标记为 Secret 的卡片不会出现在列表、搜索、详情里，按 id 读取、复制、粘贴、删除、归类
一律返回 `404 not_found`——和「查无此卡」完全一样，不暴露它是否在历史里。`health` 与 `stats` 的计数也不含 Secret。

**记录开关不持久化。** 通过接口暂停记录后，重启应用总是恢复记录，免得 agent 暂停之后忘了恢复。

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
→ { "ok": true, "data": { "app": "PasteLite", "version": "0.3.0",
      "accessibility": true, "clips": 42, "actions": 18, "recordingPaused": false } }
```

`clips` 不含 Secret 卡片；`recordingPaused` 为 true 表示暂停记录中。

### 卡片（剪贴板内容）

```
GET    /v1/clips?kind=text&limit=20&q=关键词&category=<分类ID>
POST   /v1/clips                { "text": "…", "kind": "text|link|richText|color", "copy": true }
GET    /v1/clips/{id}
GET    /v1/clips/{id}/copy      写入系统剪贴板
GET    /v1/clips/{id}/paste     粘贴到当前前台应用（需要辅助功能）
DELETE /v1/clips/{id}
```

> `copy` 和 `paste` 是 **GET**（沿用「读一个动作」的写法，带 id 的子路径）。列表接口 `GET /v1/clips` 后面不能再跟别的路径段。

卡片对象：

```json
{ "id": "6F2A…", "kind": "text", "preview": "Design pass check",
  "text": "Design pass check", "sourceApp": "Google Chrome",
  "createdAt": "2026-12-04T10:22:31Z", "pinned": false,
  "categories": ["work"], "charCount": 17 }
```

- 列表默认按"最新在前"排序，与面板一致；`limit` 默认 20、最大 200；`kind` 取值同卡片对象的 `kind`。
- `q` 与面板搜索是同一套语法：空白分开的多个词都要命中（`发票 2026` 能搜到「2026年发票」），图片上 OCR 出的文字也参与。
- `POST /v1/clips` 的 `kind` 只接受 `text` / `link` / `richText` / `color`，传别的值或省略则按内容自动识别；`copy` 默认 true。
- 内容与已有卡片相同时不会产生新卡片，而是沿用那张卡片的 Secret / 置顶 / 板块标记。

### 动作卡片（系统调控 / 可粘贴的配置）

```
GET  /v1/actions                   列出模板
GET  /v1/actions?state=1           列出模板，并带上系统当前状态
GET  /v1/actions/{definitionID}    单个动作
POST /v1/actions/{definitionID}    { "value": 40, "confirm": false }
```

动作对象：`id / title / category / parameterKind / unit / min / max / destructive / currentValue`。

- 不带 `state=1` 时 `currentValue` 为空，调用不用等任何系统命令。
- 带 `state=1` 时读取会触发系统授权弹窗的动作（如蓝牙）不读，避免 agent 一调接口就弹窗；这些动作的 `currentValue` 留空。

示例——调音量：

```bash
curl -s -X POST localhost:47820/v1/actions/system.volume \
  -H "Authorization: Bearer $TOKEN" -H 'Content-Type: application/json' \
  -d '{"value": 40}'
```

### 剪贴板记录开关

```
GET  /v1/recording                 → { "paused": false }
POST /v1/recording { "paused": true }   暂停：这期间复制的内容不进入历史
POST /v1/recording { "paused": false }  恢复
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
6. 用户让你处理密码、密钥这类内容时，建议他先把卡片标成 Secret——标了之后这个接口就再也读不到它。

## 路线图

- v1.1：`POST /v1/panel { action: "show" }`（让 agent 把面板弹给用户看）
- v1.2：`POST /v1/ai/ask`（把卡片内容交给已配置的模型，返回结果）
- v2：MCP server（已提供，见 `docs/MCP.md`）
