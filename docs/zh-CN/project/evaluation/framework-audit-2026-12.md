# 框架审计 2026-12

针对 Go 参考实现与跨语言契约面的时点性工程审计。本页记录观察到的行为与一份
按优先级排序的修复计划。它不是生产就绪认证、不是安全保证，也不替代 `spec/`
中的规范契约。

- 审计日期：2026-12-10
- 源码基线：`VERSION` `2.15.0`、`SPEC_VERSION` `0.3.0`
- 范围：`pkg/`、`adapters/`、`cmd/praxo-bridge`、`pkg/plugin`、`internal/spec`，
  以及 CI/发布/文档元数据
- 方法：源码审查 + 本地验证（`go build`、`go vet`、`go test ./pkg/...
  ./internal/...` 全部通过），并与 `spec/` 和 `spec/parity/` 对照

逐语言深入分析见 [SDK 深入分析 2026-12](sdk-deep-dive-2026-12.md)。

## 复核更正

当前源码形式与迁移边界见[治理 API 指南](../../guides/governance-api.md)。
`New`/`NewGoverned` 已检查缺失 policy；`AllowNoPolicy` 与 `NewLegacy` 有意允许
缺失。底层 nil-policy 分支不等于受治构造器的普遍漏洞。应检查路径可达性及有意
退出，而不是将所有 nil 都视为遗漏防护。历史 parity 的 `planned` 行不能证明实现
不存在；应保留清单并核实实际源码能力。

下方验证表记录审计基线。`internal/spec` 计数可能包含缓存结果，不是后续工作树
修改的新鲜保证。Java 最终治理测试（包括 response-schema 隔离）、conformance/parity
和 API 检查已通过；初始启动超时通过现有启动器方案解决。Swift 后续证据仅为模块编译，不是 XCTest 执行或运行时
conformance。[SDK 复核更正](sdk-deep-dive-2026-12.md#review-corrections)也修正 offload
覆盖、区分 Julia 正确的权威绑定与过时文字，并记录 Java MCP 文档已经更正。

## 概述

框架最强的资产是**契约纪律**：规范的 `spec/`、可复现的 Go 参考运行器、冻结的
wire 命名、按发布绑定的契约，以及机器校验的 parity。治理默认值是刻意安全优先
的，工具参数篡改在多个环节都有防护。

主要风险不在架构层，而集中在三处：

1. **可选组件的安全默认值**：有意退出/legacy 路径的 nil `Policy` 跳过 policy
   检查；基线本地文件系统默认无上限；进程插件宿主不强制执行 manifest 权限也不隔离环境；manifest 签名只
   校验存在性。
2. **已发布版本与源码漂移**：多数 SDK 的注册表版本落后于源码 tag，若干文档页
   仍在使用旧版本号。
3. **契约与能力的混淆**：所有主要 SDK 都对其*声明范围*为“complete”，但许多 Go
   特性（插件宿主、VFS、调度器、flow、retriever）在原 SDK 的 parity 清单中仍是
   `planned`。

## 本次审计已验证项

| 检查 | 结果 |
| --- | --- |
| `go build ./pkg/... ./cmd/...` | 通过 |
| `go vet ./pkg/... ./cmd/...` | 通过 |
| `go test ./pkg/... ./internal/...` | 通过，包含 11 组向量套件 |
| `spec/vectors` 向量组 | 11 组、63 条向量，均由 `internal/spec` 执行 |
| wire/parity/privacy 检查器 | 存在并接入 CI |

注意：若本地存在被 git 忽略的 `build/` 目录且其中包含 Objective-C 探测文件，
在仓库根执行裸 `go build ./...` 可能失败，因为 Go 会把该目录当作包。请使用
上述包级构建命令。

## 领域一：Agent 运行时（`pkg/agent`）

优点：

- 工具授权与审批在前后各做一次参数快照，并拒绝中途原地篡改
  （`pkg/agent/agent.go:392`），这是刻意的 TOCTOU 防护，并有专门测试。
- 终态事件在取消等场景下恰好是 `run.completed` 或 `run.failed` 之一。
- `New` 委托 `NewGoverned`，要求 `Policy` 与显式工具范围，除非显式退出
  （`pkg/agent/governance.go:44`）。

发现：

| 严重度 | 问题 | 位置 |
| --- | --- | --- |
| 中 | 辅助模型调用（摘要器、工具选择器、fallback、结构化修复）绕过 `Policy`、`Retry`、`ModelMiddleware` 和 streaming | `context/compactor.go:92`、`middleware/toolselect_model.go:45`、`middleware/fallback.go:24` |
| 中 | 结构化输出的 tool 策略在 `toolAllowed`/policy 之前被接受，即使其 spec 已被 governed scope 过滤仍可使用 | `agent.go:289-304`、`execution.go:222-243` |
| 中 | `afterRun` 把某个中间件的错误传入后续回调，导致较早的 `AfterRun` 失败会抑制后续 rubric | `middleware.go:107-114`、`evaluation/rubric.go:49` |
| 中 | PII 脱敏把 `json.RawMessage`/`[]byte` 转成 `string`，导致工具结果二次编码 | `middleware/pii.go:112-115`、`agent.go:473` |
| 中 | 单个工具错误会中止该步并丢弃同批成功结果 | `agent.go:464-503` |
| 中 | 每步工具调用数无上限，模型可发起无界并行工具工作 | `agent.go:305`、`execution.go:50-68` |
| 中 | 上下文压缩可能无标记丢弃消息、单个大工具结果触发 `ErrContextBudget`、丢弃非首个系统消息 | `context/compact.go:50-85` |
| 低 | `RunID` 由 `time.Now().UnixNano()` 生成，可能碰撞 | `agent.go:111` |
| 低 | `NewLegacy` 忽略 `Options.Scope`；legacy `AllowedTools` 直接别名调用方切片 | `options.go:142-215` |

## 领域二：支撑包

| 严重度 | 问题 | 位置 |
| --- | --- | --- |
| 边界复核 | 显式退出/legacy 路径的 nil `Policy` 跳过 policy 检查；`NewGoverned` 已拒绝非有意遗漏，不是受治构造器的普遍漏洞 | `governance.go`、`execution.go`、`policy/path.go` |
| 高 | `vfs/localfs` 默认对读/grep/list 无上限；未设限制时 `Read` 不拒绝非普通文件 | `vfs/localfs/localfs.go:30-32`、`limits.go:24-49` |
| 中 | `ShouldRetry` 为 nil 时 `tool.Retry` 重试所有错误，非幂等工具可能重复副作用 | `tool/retry.go:62` |
| 中 | 工具调用解析器只恢复一个调用并丢弃 provider call ID | `toolcall/toolcall.go:29-64` |
| 中 | `event.MultiSink` 遇首个错误即短路，饿死后续 sink | `event/sinks.go:14-16` |
| 中 | 内存 `MemoryStore` 无界增长且共享 `Metadata` map | `memory/store.go:43-66` |
| 中 | 调度器不 recover dispatch panic；回调内同步自我禁用会死锁 | `scheduler/scheduler.go:119-130`、`:176-190` |
| 中 | Checkpoint 契约无具体 store、恢复、持久化或 exactly-once；空 tenant 不过滤 | `checkpoint/checkpoint.go:69-86` |
| 中 | HTTP 客户端 `RequestHeaders` 可能与实际发送头不一致；无 429/`Retry-After` 处理 | `httpclient/client.go:85-95`、`:147-155` |
| 低 | JSON Schema 子集拒绝原生整数、无法表达 `minimum: 0`、反射 schema 浅且有损 | `tool/jsonschema/jsonschema.go:9`、`:126-161`、`:192-230` |
| 低 | Formatter“watch”并不监听；外部命令无超时 | `formatter/formatter.go:119-153` |

正面：`vfs/localfs` 结合真实路径/符号链接解析与 `os.Root` 系统调用级限制，以及
Windows 设备名/ADS 检查；剩余弱点是资源上限，而非逃逸。

## 领域三：插件运行时平面

`pkg/plugin/PROVENANCE.md` 声明 materialization、签名、信任库与绑定保留在
PRAXOVELA（消费方产品）。因此下列发现要么是本仓缺口、需嵌入产品补偿，要么是
应显式记录的装配责任。

| 严重度 | 问题 | 位置 |
| --- | --- | --- |
| 高 | manifest `Permissions` 被校验但本仓任何宿主都不强制执行 | `plugin/manifest.go:45-63` |
| 高 | `Config.Env` 为 nil 时子进程继承完整宿主环境 | `plugin/host/process/host.go:305-312` |
| 高 | manifest `Signature` 仅校验存在性；无密码学校验、无入口摘要钉扎 | `plugin/manifest.go:170-186` |
| 高 | 入口 `Command/Module/Image/Dir/Args` 未做路径校验 | `plugin/manifest.go:197-215` |
| 中 | 声明的 `TimeoutMs`/`MaxInflight` 被丢弃；进程宿主无 max-inflight 上限 | `plugin/manifest.go:188-195` |
| 中 | Linux 进程组隔离仅为建议性；非 required 的 Windows 限制在 spawn 后才赋值 | `plugin/host/process/limits_linux.go` |
| 中 | 进程默认 `InvokeTimeout`（30s）短于模型契约（2m），且超时会终止整个插件 | `host/process/host.go:72`、`plugin/contracts.go:63` |
| 中 | WASM 宿主无 CPU fuel 计量、无模块大小上限；默认内存上限 trap 被误分类 | `host/wasm/host.go:203`、`:541-549` |
| 中 | terminal 遥测使用 `context.Background()`，阻塞 sink 会挂住 reap/`Stop` | `host/process/host.go:1012` |

未发现启动器命令注入路径（argv 执行、整数校验、`"$@"` 转发）。bridge CLI 是本地
进程，不是网络服务。

Bridge 契约偏差：

- 二进制报告 `specVersion "0.2.0"`，而仓库 `SPEC_VERSION` 为 `0.3.0`
  （`cmd/praxo-bridge/internal/bridge/bridge.go:21`）。
- `BRIDGE_CONFIG` 与 `BRIDGE_RUN` 未在 `spec/bridge.md` 文档化。
- 流式中途出错会在事件行之后输出错误 envelope，且缺少最终 result 行。
- `run`/`event` 使用 `context.Background()`，无截止时间。

## 领域四：规范与一致性（最强层）

- 单一规范源；冻结 wire 大小写；错误按 code 比较。
- `contract-versions.json` 加 `implementation-bindings.json` 把每个已发布 tag 钉到
  精确 `SPEC_VERSION`，fail-closed，无全局回退。
- `internal/spec` 用真实 Go 包执行全部向量，并校验 wire 引用、大小写、parity 符号
  存在性与隐私。

缺口在元数据/覆盖，而非机制：

- `spec/languages.md` 的 prose“source tag”脚注与 CI Coverage 表未被校验，若干语言
  已过时。
- `docs/languages/registry-pages.md` 只校验 pilot 行。
- `docs/index.md` 仍称较旧的 current release。
- bridge `specVersion` 未与 `SPEC_VERSION` 校验一致。

## 领域五：CI、发布与文档

- CI 按职责拆分并按语言路径过滤；单语言变更会正确跳过无关矩阵。
- 风险：任何 `spec/**` 或未列出的 `scripts/**` 变更会置 `full=true` 并扇出整个
  portfolio。
- `portfolio.yml` 是大型、手维护的 nightly 矩阵，位于路由再生成器之外，可能漂移。
- 发布门禁仅要求 `ci/changes` 与 `docs/build`；各语言 conformance 不是统一发布
  要求。
- `ci-optional.yml`、`ci-optional2.yml`、`ci-native.yml` 不符合
  `<layer>-<subject>` 命名。

## 领域六：已发布与源码漂移

代表性漂移（完整列表见注册表状态页）：

| 语言 | 源码 | 已发布 |
| --- | --- | --- |
| Go | 2.15.0 | 2.14.0 |
| Python | 0.16.0 | 0.14.0 |
| Java | 0.16.1 | 0.16.0 |
| C# | 0.15.1 | 0.14.0 |
| Ruby | 0.15.0 | 0.14.0 |
| PHP | 0.16.0 | 0.15.0 |
| C | 0.18.0 | 0.16.0 |
| C++ | 0.14.0 | 0.12.0 |
| Swift | 0.13.0 | 0.11.0 |

TypeScript、Rust、Lua、Dart、PowerShell、Haskell、Delphi 目前一致。若干语言
（Julia、Nim、OCaml、Fortran、COBOL、Zig、Objective-C）尚未发布到注册表。

## 按优先级排序的修复计划

### P0——安全与正确性

1. 保持 `NewGoverned` 已有的缺失 policy 防护，记录显式 `AllowNoPolicy` 与 legacy
   例外；测试其可达性，而不是报告普遍缺失构造器防护。
2. 为 `vfs/localfs` 设定默认上限，并在所有模式下让 `Read` 拒绝非普通文件。
3. 进程插件宿主默认不继承宿主环境，并强制执行（或显式记录为不强制）manifest
   权限。
4. 启动前加入密码学签名验证与入口摘要钉扎，或在每个调用点显式声明信任边界。

### P1——健壮性与契约

5. 让辅助模型调用经过 policy、retry、model middleware 与 streaming。
6. 非幂等工具的重试改为 opt-in；增加幂等键。
7. 解析全部工具调用并保留 provider call ID。
8. 让 `MultiSink` 改为 best-effort 并聚合错误，或显式记录严格顺序与失败语义。
9. 为 `MemoryStore` 设上限、深拷贝 `Metadata`、定义 `limit <= 0`。
10. recover 调度器 panic；检测自死锁；让 `Stop` 可取消。
11. 修复 PII 类型保持脱敏与上下文压缩边界。
12. 协调进程 `InvokeTimeout` 与契约超时，并将单次调用失败与整个插件隔离。
13. 让 bridge `specVersion`、错误码与流式错误帧对齐全 `spec/bridge.md`。

### P2——发布与文档一致性

14. 缩小注册表版本滞后，并把各语言 conformance 纳入发布门禁。
15. 在 CI 中校验 `docs/index.md`、`spec/languages.md` prose、全部
    `registry-pages.md` 行、zh-CN 镜像与 README 安装 pin。
16. 重命名模糊 CI workflow，并按仓库约定对齐 job 命名。
17. 将 `portfolio.yml` 纳入生成器，或记录其为有意手维护。

## 修复进展

已在 Go 参考实现落地并带回归测试（不改变 wire 或契约）：

- 调度器 recover 抛出 panic 的 dispatch 回调，避免进程崩溃，同时仍释放
  in-flight 记录。
- 内存 memory store 在 `Put` 与 `Search` 时复制 `Metadata`，调用方无法篡改已存记录。
- `httpclient.RequestHeaders` 现在与实际发送头一致（配置头覆盖 API key，与 `Do`
  一致）。
- `vfs/localfs` 在所有模式下 `Read` 都拒绝非普通文件，而非仅在设限时，避免 FIFO/
  设备阻塞。
- PII 脱敏保持 `[]byte` 与 `json.RawMessage` 类型，不再转成 `string`，避免工具结果
  二次编码。
- `event.MultiSink` 改为 best-effort 投递到全部 sink 并返回聚合错误，而非遇首个错误
  即停止。
- `vfs/localfs.New` 采用保守的读取/grep/结果默认上限；无界访问需改用零值
  `NewWithOptions`。

上述计划中仍未完成：插件环境/权限强制、manifest 签名验证、辅助调用
治理、重试幂等、工具调用解析完整性，以及发布/文档漂移项。改变行为或影响契约的修复需按兼容性政策评审。

## 非目标

本审计不认证生产安全、不评估真实 provider 或托管注册表，也不改变规范契约。任何
行为变更遵循[兼容性政策](../status/compatibility-policy.md)。
