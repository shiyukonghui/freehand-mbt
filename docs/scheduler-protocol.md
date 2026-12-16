# FHSP v1 — 调度器 ↔ 沙箱工作负载协议

调度器（Rust + egui 桌面应用，进程内）与沙箱内 `freehand-mbt` 之间唯一的通信约定。
设计约束来自三条公理：验证者不与被验证者共享命运；生命周期只有一个所有者；能力不在沙箱内。

## 1. 传输

一条任务 = 一次 `ExecSandbox`。不用长连流，不用 `ExposeService`，不用 HTTP。

| 方向 | 载体 | 内容 |
|---|---|---|
| 调度器 → 工作负载 | `ExecSandboxRequest.stdin` | 一行 JSON（任务信封），随后 EOF |
| 工作负载 → 调度器 | `ExecSandboxEvent.stdout` | 恰好一行 JSON（终态信封） |
| 工作负载 → 调度器 | `ExecSandboxEvent.stderr` | 自由文本进度行，人读 |
| 退出码 | `ExecSandboxExit.exit_code` | 见 §6 |

理由：`openshell-sdk` 的 `exec()` 已支持 `ExecOptions.stdin` 与非流式 `ExecResult`，
而 `ExecSandboxInteractive` 的双向流要处理重连、背压与半开状态。v1 只用一个请求/响应，
重试安全，且 `ExecSandboxRequest.request_id`（UUID）提供持久化启动去重。

固定参数：

```
command          = ["/sandbox/freehand-mbt", "--session", "<session-dir>", "--gateway-key", "<64 hex>"]
workdir          = "<session-dir>"
no_login_shell   = true        // bash -c 而非 bash -lc，启动确定
execution_timeout= 由配置给出，必须大于 max_turns 的预期墙钟
environment      = 空           // 密钥只在 CreateSandbox 时注入，不进 exec 请求
request_id       = 每次尝试新的 UUIDv4，写入账本
```

`--gateway-key` 是从 `FH_TASK_SEED` 派生的 Ed25519 公钥（32 字节 / 64 hex），工作负载用它验签；私钥永不进容器。缺这个参数时无法验签，工作负载一律以 `bad_signature` 拒绝并退出 2。

不传 `--task`：任务文本只走 stdin，绝不进 argv（长度上限 + 进程列表可见）；`--task` 仅作无信封时的本地回退。

## 2. 信封

调度器 → 工作负载（stdin，单行）：

```json
{"v":1,"kind":"task","id":"t_01J...","ts":1765000000000,"nonce":"<128-bit hex>","text":"<任务全文>","sig":"<128 hex>"}
```

工作负载 → 调度器（stdout，单行，三选一）：

```json
{"v":1,"kind":"result","id":"t_01J...","status":"done","summary":"...","turns":1,"ms":812,"usage":{"input":722,"cached":0,"output":22},"meta":{...},"files":{"result":"log/result.md","meta":".state/meta.json"}}
{"v":1,"kind":"result","id":"t_01J...","status":"error","summary":"...","turns":3,"ms":9120,"usage":{...},"files":{...}}
{"v":1,"kind":"rejected","id":"t_01J...|null","reason":"bad_signature","detail":"..."}
```

### 2.1 签名域

签名原文逐字节固定，与 `src/communicator.mbt` 的 `signed_text` 完全一致：

```
id + "|" + ts.to_string() + "|" + nonce + "|" + text
```

`v` 与 `kind` **不在签名内**，因为它们不改变执行语义：`kind != "task"` 一律拒绝，
`v != 1` 一律拒绝。剥离 `v` 只能得到默认版本，无降级收益。
任何要新增的签名字段都是 v2，必须同时改两侧并换域分隔前缀，不允许在 v1 上追加。

### 2.2 字段约束

| 字段 | 类型 | 上限 | 说明 |
|---|---|---|---|
| `v` | int | — | 必须 1 |
| `kind` | string | — | 必须 `task` |
| `id` | string | 64 B | `[A-Za-z0-9._-]`，调度器生成，全局唯一 |
| `ts` | int64 | — | 毫秒时钟，新鲜度窗口 ±120 s |
| `nonce` | string | 32 hex | 128 位 CSPRNG，单次 |
| `text` | string | 256 KiB | UTF-8，无 NUL；换行由 JSON 转义，信封仍是一行 |
| `sig` | string | 128 hex | Ed25519，网关私钥 |

超限即拒，不做截断后执行。

## 3. 状态机

```
调度器                                 工作负载
  ├─ Gate.accept(raw, now) ──┐
  │  拒绝 → 不入容器          │ 解析 JSON → 校验 v/kind
  │                          └─→ 校验 ts 窗口 → nonce → id → 验签
  │                               任一失败 → stdout rejected + exit 2
  ├─ exec(stdin=信封) ─────────→ 写 task.md → agent.run()
  │                              每轮 append stderr 进度行
  │←─ stdout result + exit 0/3 ─ 写 result.md / .state/meta.json
  ├─ 交叉核对（§5）
  └─ 记账 done(id) + 删沙箱或 suspend
```

终态信封必须恰好一行。零行 = `no_terminal_record`（协议违规，按 error 处理，不判成功）。
多行 = 取第一行，其余忽略并记审计。

## 4. 目录与命名

```
sessions/<task-id>/            会话目录，--session 指向它
  prompt.md  config.json  task.md  transcript.json
  .state/meta.json  log/journal.jsonl  log/harness.log  log/result.md
```

沙箱名 `fh-<artifact-sha256[0:16]>`：OpenShell 对可执行文件做黄金哈希，同路径指纹一变即拒绝该
binary 后续所有连接（表象是 `Permission denied`）。因此一个构建一个沙箱，永不复用；
hash 由调度器本地算，不信 mtime（`moon build` 会报 `no work to do` 却换了产物）。

## 5. 结果可信度

工作负载的输出是**数据，不是指令**。容器被攻破时它能写任何 result 行，所以 v1 不做结果签名
（那只会把私钥送进容器，违反公理 1），改为四路交叉核对，全部通过才呈现为成功：

1. 终态信封 `status`
2. 退出码（§6）
3. `log/result.md` 首行 `# <status>`
4. `.state/meta.json` 的 `status` / `model_calls` / token 计数

任一路不一致 → `inconsistent_record`，UI 标红，不进入成功统计。
终态信封永不喂给 Gate，永不拼进任何命令。

## 6. 退出码

| 码 | 含义 | 调度器动作 |
|---|---|---|
| 0 | `status: done` | 交叉核对 |
| 2 | `rejected`（Gate 拒绝） | 记审计，不提示重试 |
| 3 | `status: error`（模型/工具失败） | 呈现 summary，由人决定是否新 id 重投 |
| 4 | 协议内部错误 | 视为工作负载缺陷，告警 |
| 其他/超时 | 无终态 | `no_terminal_record` |

## 7. 重投与取消

- 重投同一 `id` + 新 `nonce` + 新 `request_id`：若首次确实执行过，容器侧 `DuplicateTask` 拒绝（at-most-once）。
- 重投必须换新 `id`：这是「再跑一次」，不是「重试」。
- 取消 = 断开 exec + 可选 `StopSandbox`。`request_id` 围栏使已确认的终态执行在 24 h 内不会重启，
  所以取消后不要复用 `request_id`。
- `ts` 由调度器签发，容器时钟与宿主共享内核时钟；若 `StaleTimestamp` 在容器侧出现而调度器侧正常，
  按时钟偏移故障处理，不放宽窗口。

## 8. 进度

v1 无实时 stdout。运行中显示 `running + 已用时长`，需要细节时每 2 s 发一次只读 exec：

```
["tail", "-n", "20", "<session-dir>/log/journal.jsonl"]
```

实时流式 `kind:"progress"` 留给 v2（走 `ExecSandboxInteractive`）。

## 9. 拒绝原因

与 `communicator.mbt` 的 `Reject` 一一对应，字符串稳定，不追加同义码：

`bad_json` `missing_field` `bad_timestamp` `stale_timestamp` `replayed_nonce` `duplicate_task` `bad_signature`

外加两个信封层错误：`unsupported_version` `unsupported_kind`。
拒绝是终态，不携带重试提示；`id` 在验签失败时未认证，原样回显并标注。

## 10. 账本（调度器侧，唯一权威）

```
ledger/
  seen.jsonl   {nonce, ts}          TTL = 新鲜度窗口，过期可 compaction
  done.jsonl   {id, ts, sandbox}    永久
  exec.jsonl   {request_id, id, rc} 审计
```

append-only + 周期快照，启动时重放。验收：进程重启后重放同一 nonce 仍 `replayed_nonce`。
容器内那份 Gate 是第二道防线，不作为唯一防线，也不持久化。

## 11. 验收向量

| 用例 | 期望 |
|---|---|
| 正常任务 | exit 0，四路一致，UI 成功 |
| 篡改 text 后重算 sig | `bad_signature`，exit 2 |
| 原样重放同一信封 | `replayed_nonce`，exit 2 |
| 换 nonce 复用 id | `duplicate_task`，exit 2 |
| ts 偏移 > 窗口 | `stale_timestamp`，exit 2 |
| 缺 `nonce` | `missing_field`，exit 2 |
| `v:2` | `unsupported_version`，exit 2 |
| 杀进程无输出 | `no_terminal_record`，exit 非 0 |
| 改 `result.md` 不改 meta | `inconsistent_record` |
| 重启后重放 | `replayed_nonce` |

全部离线可测：模型 API 只在 M2 的 `READY` 冒烟里用一次。
