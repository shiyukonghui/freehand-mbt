# 在 OpenShell 容器里端到端跑通 freehand-mbt

本文记录把 native 版 `freehand-mbt` 放进 OpenShell 沙箱、真实调用一次模型 API 的完整流程，
以及踩过的坑。命令以 WSL(Ubuntu) 侧执行为准，路径按本机布局给出。

## 0. 前置

- WSL 发行版（Ubuntu 26.04 实测），宿主 Windows 上跑 OpenShell 网关。
- MoonBit 工具链 + C 编译器（`clang` 或 `cc`）。
- OpenShell 0.1.12（`openshell_0.1.12-1_amd64.deb`）+ docker 驱动。
- 一个可用的模型 API key，**只通过环境变量传入**，不写入文件、日志或 argv。

## 1. Linux 工具链

Windows 侧产物是 PE，容器里跑不了，必须在 Linux 上重新构建。`~/.moon/lib/core` 用官方
`core-1.0.0-rc2+ca74ebe6d.tar.gz` 解包，不要把 Windows 的 `lib/`、`include/`、`core` 拷进来
（会报 `__imp_GetFullPathNameA`、`___chkstk_ms`、`moonbit_rt_schannel_*` 未定义）。

```sh
export HOME=/root
export PATH=/root/.moon/bin:$PATH
cd /mnt/f/moonbitProject/freehand-mbt
moon build --target native
```

产物：`_build/native/debug/build/freehand-mbt.exe`（ELF 64-bit x86-64 PIE）。

### 已踩的坑：core 的 http 包只有 .mbt.gz

症状是 Linux 构建一片 `The type @http.ClientConnection is undefined`，报错全部落在
`~/.moon/lib/core/async/websocket/*.mbt`，看起来像 websocket 的问题，实际是
`~/.moon/lib/core/async/http/` 下 24 个文件只有 `.mbt.gz` 没解开。解包即可：

```sh
cd /root/.moon/lib/core/async/http
for f in *.mbt.gz; do [ -f "${f%.gz}" ] || zcat "$f" > "${f%.gz}"; done
```

## 2. OpenShell 网关配置

配置文件 `_osw/gateway.toml`：

```toml
[openshell]
version = 2

[openshell.gateway]
bind_address = "0.0.0.0:17670"
log_level = "info"
compute_driver = "docker"
guest_tls_ca = "/tmp/osgw/certs/ca.crt"

[openshell.gateway.tls]
cert_path = "/tmp/osgw/certs/server/tls.crt"
key_path = "/tmp/osgw/certs/server/tls.key"

[openshell.gateway.gateway_jwt]
signing_key_path = "/tmp/osgw/certs/jwt/signing.pem"
public_key_path = "/tmp/osgw/certs/jwt/public.pem"
kid_path = "/tmp/osgw/certs/jwt/kid"
gateway_id = "openshell-local"

[openshell.gateway.auth]
allow_unauthenticated_users = true

[openshell.drivers.docker]
supervisor_network_mode = "bridge"
```

几个要点：

- `version = 2` 必须写，缺了网关直接拒绝启动。
- `bind_address` 是 socket 地址，不能只写端口。
- `guest_tls_ca` 要求先开 TLS；`disable_tls = true` 时网关会拒绝这个项。开了 TLS 之后，
  容器里会出现 `/run/openshell-supervisor-ca/material/ca-bundle.crt`，ELF 才信任出口代理的证书。
- `client_ca_path` 故意不配：这是单用户可信开发网关，CLI 用 `OPENSHELL_GATEWAY_INSECURE=true` 连接，
  不持有客户端证书。
- `gateway_jwt` 四件套是签名材料，缺一个就起不来。

启动：

```sh
cd /tmp/osgw
nohup setsid openshell-gateway --config /mnt/f/moonbitProject/freehand-mbt/_osw/gateway.toml \
  > /tmp/osgw/gw.log 2>&1 &
```

CLI 侧固定两个变量：

```sh
export OPENSHELL_GATEWAY_ENDPOINT=https://127.0.0.1:17670
export OPENSHELL_GATEWAY_INSECURE=true
```

### 容器回连：为什么必须是 bridge

驱动默认 `supervisor_network_mode = "host"`，此时日志是：

```
network_mode=Host endpoint=http://127.0.0.1:17670
```

Docker Desktop 的 host 网络属于 `docker-desktop` VM，那里的 `127.0.0.1` 永远到不了 WSL 上的网关，
所以容器起得来但回连不上。**socat 转发不需要**，改成 bridge 就好：

```
network_mode=Bridge endpoint=https://host.docker.internal:17670
```

网关不在 `host.docker.internal` 自动解析到的地址上时，用 `grpc_endpoint` 显式覆盖，
必要时再加 `host_gateway_ip`：

```toml
[openshell.drivers.docker]
supervisor_network_mode = "bridge"
host_gateway_ip = "172.26.228.98"
grpc_endpoint = "http://172.26.228.98:17670"
```

确认生效看驱动日志的 `Selected Docker supervisor networking` 那一行。

## 3. 沙箱策略

`_osw/policy.yaml`：默认策略拒绝一切出网，所以模型 API 要显式放行。
`allowed_ips` 必填——不给的话策略 DNS 会回一个合成的 `198.18/15` 地址，连接永远出不去。

```yaml
version: 1
filesystem_policy:
  include_workdir: true
  read_only: [/usr, /lib, /etc, /app, /var/log, /proc, /dev/urandom]
  read_write: [/tmp, /dev/null]
network_policies:
  model_api:
    endpoints:
      - host: api.tokenplus.cn
        port: 443
        allowed_ips: [106.14.107.143/32]
    binaries:
      - path: /sandbox/freehand-mbt.exe
```

### 策略可以热更新，但可执行文件不能换

策略本身支持在运行中的沙箱上改，并带修订号与加载状态：

```sh
openshell policy lint policy.yaml          # 离线校验，不需要网关
openshell policy update <sandbox> --rule-name model_api \
  --binary /usr/bin/curl --add-endpoint api.github.com:443:read-only:rest:enforce --wait
openshell policy list <sandbox>            # 每个 revision 的 hash 与是否 Loaded
openshell policy get <sandbox> --base      # 你写的策略；--full 含 provider 追加的规则
```

`filesystem_policy`、Landlock 与进程相关设置只在沙箱启动时生效，要改这些得重建；
`network_policies` 可以热更新。改 `policy.yaml` 文件本身不会影响已存在的沙箱，
要作用到运行中的沙箱得用 `openshell policy update`。

真正的硬约束是**可执行文件的黄金哈希**：OpenShell 在某个 binary 第一次发起连接时
算出它的 SHA256 并缓存，之后同一路径的文件指纹一变就拒绝该 binary 的后续连接
（`crates/openshell-supervisor-network/src/identity.rs` 的 `verify_or_cache`，
报 `Binary integrity violation: {path} executable changed`）。

所以**同一个沙箱里不能覆盖已放行路径上的可执行文件**。每换一个构建就新建一个沙箱，
或者让每个构建走不同的路径（新路径同样要先在策略里放行）。

容器里看到的表象是 `@socket.Tcp::connect_to_host(): Permission denied`,
很容易被误判成策略没放行——先用 `openshell policy list` 确认 revision 与 hash，
再想是不是换了二进制。

## 4. 建沙箱、上传、运行

```sh
# 建沙箱：--detach 才能保持 Ready，--env-from 只在创建时能注入密钥
openshell sandbox create --name fmb12 --from fmbprobe:latest \
  --policy /tmp/policy2.yaml --env-from TOKENPLUS_API_KEY --detach -- sleep infinity

# 上传 ELF：.gitignore 会过滤，必须加 --no-git-ignore
openshell sandbox upload fmb12 ./_build/native/debug/build/freehand-mbt.exe \
  /sandbox/freehand-mbt.exe --no-git-ignore

# 会话配置写 config.json 后运行
openshell sandbox exec fmb12 -- /sandbox/freehand-mbt.exe \
  --session /sandbox/dev10 --task "Reply with the single word READY and nothing else."
```

会话 `config.json` 的字段（容器内实测可用）：`model`、`api_base`、`provider`
（`openai-responses` / `openai-chat` / `anthropic`）、`api_key_env`、`stream`、`reasoning_effort`、
`progress_updates`、`workdir`、`bash_timeout_s`、`tool_output_max_chars`、`max_turns`、
`max_output_tokens`、`request_max_retries`、`stream_max_retries`、`keep_reasoning_items`、
`prompt_cache_key`、`status_line`、`context_window`。

只写 `api_key_env` 的变量名，密钥本身由环境提供。

## 5. 验证

一次成功的最小任务：

```
10:06:28 start: model=teleai/xing4.1-preview:free effort=high
10:06:29 turn 1 | turns left 199 | context 722 tokens | total in 722 (cached 0) out 22 | 0.028 min elapsed
10:06:29 finished: done after 1 turns
```

`log/result.md` 为 `# done` + `READY`；`.state/meta.json` 里 `status: done`、`model_calls: 1`、
`input_tokens: 722`、`cached_tokens: 0`、`output_tokens: 22`、`last_context_tokens: 722`；
`<session>.trace/requests.jsonl` 的响应帧 `ok:true, status:200`，`body` 里能看到完整 `output`。
状态行、`meta.json`、trace、`result.md` 四处一致。

排查时最有用的两个文件是 `log/harness.log`（人读）和 `<session>.trace/requests.jsonl`（机读，
含请求帧、响应帧、usage 与截断后的响应体）。

## 6. 排查记录

三个真 bug，都已修：

1. **`prov_send` 把异常吞成 `Json::Null`**（`src/providers4.mbt`）。`send_inner` 抛出的
   `HttpError`/`StreamFailure` 被 `catch { _ => jnullv() }` 丢掉，`call_model` 又把这个 null
   当成成功回复记成 `status 200`，于是容器内的真实错误在第一步就被销毁。表现为「200 但空回复，
   重试三次后 error」，`usage` 全 0、`body` 为 `null`。修法是让它 `raise Error`，交给
   `call_model` 已有的 catch 分类重试或上报。
2. **可执行文件被换掉触发黄金哈希拒绝**。往已跑通的沙箱里覆盖同名路径的 ELF，之后该 binary
   的连接被拒。这是防篡改设计，不是策略问题，见第 3 节。
3. **状态行的数字与成本显示**（`src/agent3.mbt` 的 `status_line`）。计数直接输出 `meta` 原值；
   自 D-051 起状态行只展示 `turns left N|unlimited` 与 token/上下文/耗时，不再向模型或日志打印 cost；
   结束日志同样移除 cost，仅保留状态与 turn 数。

排查这类问题时，`log/harness.log` 与 `<session>.trace/requests.jsonl` 是唯一能看到真实原因的
地方；只靠退出码和 `result.md` 会一路误判。

被证伪的方向，别再试：

- socat / `network_mode=Host` 转发（host 网络属于 docker-desktop VM）。
- 从 `options(targets:)` 删 `schannel.mbt`（那是白名单，删掉等于对所有目标编译）。
- 复制 Windows 的 `lib/include/core` 到 Linux `~/.moon`。
- gzip / chunked 假设：显式 `Accept-Encoding: identity` 后问题依旧，chunked 响应也能正常解析。
- 「策略只在创建时生效」：策略支持热更新与修订，真正的约束是可执行文件的黄金哈希。

## 7. 构建陷阱：moon 可能报 no work to do

WSL 上连续两次 `moon build --target native` 都打印 `Finished. moon: no work to do`，
产物 md5 却变了。结果是同一次运行里 `harness.log` 来自旧二进制、`meta.json` 来自新代码，
出现 722 与 555050 两个数。改动 `src/` 之后如果构建说 no work to do，
先删 `_build/` 再重建，别相信增量判断。
