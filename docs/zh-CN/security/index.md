# 框架威胁模型

**状态：** Go 参考实现 `2.27.x` 源码/模块线的工作安全基线 — Go 参考源码/模块发布：`2.27.0`（源码标签 `go/v2.27.0`，已发布模块/proxy `v2.27.0`）；根公共部分发布：`2.24.0`（GitHub Latest），2027-01-01 核对。这是威胁模型，不是独立安全签署或全部框架实现的重新验证。

契约 `0.5.0` 的关联、生命周期观测与受治理委派不产生认证边界。
关联标识是不可信元数据，不是凭据；遥测导出需要显式的数据/标识允许列表和调用方可信 transport。
子任务范围与共享预算不能隔离同进程恶意代码。KELIVELA 适配器只映射服务契约，
真实 provider 隔离与物理安全仍由外部负责。

## 资产

- 本地文件、进程和 shell 执行
- 提供商和适配器凭据
- 插件载荷和 Manifest
- 会话、记忆和检查点数据
- 策略决策和审计/事件事实

## 信任边界

1. **应用 -> Agent 循环。** 模型输出、工具名和工具参数是不可信输入。
2. **Agent -> 工具/策略。** 框架执行策略决策和工具允许列表；它不实现
   授权策略。
3. **框架 -> 插件宿主。** 核心宿主期望已经验证的载荷。签名、SBOM 和信任
   存储检查归产品所有。
4. **插件宿主 -> 操作系统。** 进程和 WASM 宿主应用约束、超时、取消和资源
   限制。
5. **框架 -> HTTP 适配器。** 共享客户端使用默认 TLS 校验，并发送调用方
   提供的凭据。
6. **框架 -> 沙箱。** `pkg/sandbox` 是接口；嵌入产品拥有具体隔离实现。

## 安全不变量

- 策略拒绝失败关闭；每个模型/工具操作都可以被授权。
- 允许的工具既会被公布，也会被强制执行。
- 插件宿主仅在 `ACTIVE` 状态接受调用；其他所有状态都拒绝。
- 进程令牌通过环境传递，绝不通过 argv。除非调用方提供，否则不继承子进程
  环境。
- 进程宿主在需要时应用平台限制，当平台无法强制执行时启动失败。
- WASM guest 受线性内存页和上下文取消限制。
- `policy.PathChecker` 解析符号链接，拒绝遍历和同级前缀逃逸，并默认拒绝。
- HTTP 客户端不会禁用 TLS 校验。调用方选择基础 URL 和凭据。
- 框架不存储提供商凭据、租户策略或信任根。

## 已知限制

- **治理默认值不等于部署安全。** 当前 Go 源码要求 Policy，除非显式设置
  `AllowNoPolicy`，并要求显式工具范围；`ToolScopeNone` 不暴露工具。
  `NewLegacy` 为迁移保留旧宽松行为，包括将空的旧式 `AllowedTools` 解释为不限制。
  旧发布包保留各自发行版的契约。受治理应用仍需可信强制装配入口与实际效果边界执行；
  框架本身不是授权服务。见[契约演进](../reference/contract-evolution.md)。
- **2.3.3 起的最终工具检查。** 原始策略拒绝仍提前拦截。准备阶段变更的工具名
  或 JSON 参数会在整个批次执行前重新检查；未变更调用仍仅请求一次工具授权。
  此修复不属于旧的 2.3.2 tag。启用策略时，回调参数必须保持
  JSON 可序列化；回调不得异步修改保留的参数引用。工具仍需负责自身副作用和
  资源级校验。
- **核心中没有签名/SBOM 验证。** 产品必须在启动宿主之前验证描述符、签名和
  SBOM。未签名本地开发是明确的产品信任配置决策。
- **PathChecker 是检查后使用（check-then-use）。** 符号链接可能在检查和
  文件操作之间变化。高风险调用方应将其与操作系统级约束或按句柄打开 API
  结合使用。
- **Linux 进程约束弱于 Windows。** `RequireLimits` 宿主在受信 POSIX shell 中
  于 exec 前设置 rlimit，使早期后代继承限制；缺少 POSIX shell 时启动失败。
  进程组仍是建议性的：调用 `setsid` 的后代可脱离，且 `RLIMIT_NPROC` 按 UID
  统计而非按进程树。它不提供 Windows Job Object 的硬性每树保证；参见
  `pkg/plugin/host/process/launcher_linux.go` 和 `limits_linux.go`。
- **没有 WASM CPU fuel。** CPU 密集型 guest 依赖上下文取消和强制终止，
  而不是确定性的 fuel 计量。
- **Julia Windows 环境运行时。** 插件宿主传入显式 token-only 环境，但 Julia 的
  Windows/libuv 仍会保留系统及用户变量，包括 `PATH`、`SYSTEMROOT`、
  `HOME`、`TEMP` 和 `USERPROFILE`。marker 隔离测试通过不能证明严格 token-only；
  严格清空 Windows 环境仍需要操作系统级边界或 launcher 修改。
- **HTTP 重定向。** `pkg/httpclient` 和内置 OpenAI 兼容适配器默认拒绝跨源及
  HTTPS 到 HTTP 的重定向，因此凭据与请求体不会被转发到其他 scheme、host 或
  端口。调用方自行设置 `CheckRedirect` 的 `*http.Client` 由其自行负责该策略。
  响应体默认有界（32 MiB），可通过 `Config.MaxBodyBytes` 覆盖；调用方仍应
  使用可信的基础 URL。
- **虚拟文件系统约束。** `pkg/vfs/localfs` 通过 `policy.PathChecker` 拒绝
  绝对路径、遍历、同级前缀和符号链接逃逸。与 PathChecker 本身一样，它是
  检查后使用；高风险调用方应增加操作系统级约束。
- **已卸载的工具结果。** `Offloader` 归调用方所有；存储的字节可能包含敏感
  数据。框架只替换提示词内容，不选择存储、加密或保留策略。
- **Go 标准库修复。** CI 和发布构建使用 Go `1.26.11`，以便包含 Go 1.26.9+
  中的 `net/http` 修复、GO-2026-6809 的 `crypto/x509` 修复，以及 GO-2026-6859
  的标准库修复。使用较旧工具链的使用方应在部署 HTTP 客户端之前升级。
- **提示词注入本身不是框架漏洞。** 执行边界是策略加工具允许列表，而不是
  模型文本。
- **当前插件宿主不支持插件到插件调用，也不支持动态能力升级。**

## 发布审查清单

以下历史发布审查证据不延伸到任意后续 revision，也不证明源码 `2.16.0` 已有对应的
GitHub Release 与资产。见[当前契约与分发状态](../project/status/contract-status.md)。

- [x] 导出 API 文档注释审计
- [x] 增加模糊测试：Manifest 解析器、工具调用解析器、JSON Schema、路径检查器
- [x] CI 中竞态测试通过
- [x] CI 矩阵已配置：Linux、Windows、macOS
- [x] 本地运行 `go vet`、`staticcheck` 和 `govulncheck`
- [x] SBOM/校验和工具已在本地验证
- [x] 已发布带 SBOM/校验和的版本（附注标签）
- [ ] 宿主约束和路径约束的独立审查
- [x] 已添加外部集成方示例；最小权限装配已通过失败关闭的 `RequirePolicy` 和
  `RequireToolScope` 选项演示

## 报告

后续验收标准见拟议的[边界加固设计](boundary-hardening.md)。该提案不改变当前
基线，也不表示审查事项已经关闭。

参见 [SECURITY.md](https://github.com/axisvela/praxo-core/blob/main/SECURITY.md)。
