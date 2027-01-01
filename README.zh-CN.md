# PRAXO-CORE

[English](README.md) | [简体中文](README.zh-CN.md)

[![CI](https://github.com/axisvela/praxo-core/actions/workflows/ci.yml/badge.svg)](https://github.com/axisvela/praxo-core/actions/workflows/ci.yml)
[![Docs](https://img.shields.io/badge/docs-axisvela.github.io-blue)](https://axisvela.github.io/praxo-core/zh-CN/)
[![Go Reference](https://pkg.go.dev/badge/github.com/axisvela/praxo-core-go/v2.svg)](https://pkg.go.dev/github.com/axisvela/praxo-core-go/v2)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

**可嵌入产品的 MIT 许可 Agent 框架，提供显式策略控制、检查点与事件追踪。**

PRAXO-CORE（也写作 praxocore）无需重复实现 Agent 循环、模型抽象、工具契约和执行边界。可以使用自己的模型
提供商与集成，不要求使用 AxisVela 产品。

[中文文档](https://axisvela.github.io/praxo-core/zh-CN/) |
[快速开始](docs/zh-CN/getting-started/quickstart.md) |
[语言实现](docs/zh-CN/languages/index.md) |
[示例](language/go/examples)

**PRAXO-CORE 是多语言框架。** Go 是参考实现；Python、TypeScript、Java、Rust、C#、R、
Ruby、PHP、Elixir、Lua 等语言都有独立发布包。它不是 Go 专用框架。

## 两条路径

先走较小的可运行路径，再扩展应用级治理验收；这不关闭所选版本的治理默认值。

1. **确定性嵌入：** 安装发布包、使用 fixture 模型、注册一个工具，运行一次 allow/deny
   检查。工具链已安装后五分钟完成是目标，不是实测结果。从
   [Go 独立消费者](docs/zh-CN/getting-started/consumer-go.md)、
   [Python 独立消费者](docs/zh-CN/getting-started/consumer-python.md) 或
   [TypeScript 独立消费者](docs/zh-CN/getting-started/consumer-typescript.md) 开始。
2. **治理验收：** 增加最终工具重新授权、HITL、负向测试和零效果拒绝检查。阅读
   [应用嵌入清单](docs/zh-CN/guides/application-integration-checklist.md)和
   [受治理参考示例](https://github.com/axisvela/praxo-core/tree/main/language/go/examples/governed-workspace)。

第一次运行前不需要理解完整语言矩阵、证据分类或所有适配器。

## 选择语言

| 语言 | 包 | 已记录注册表版本 | 开始 |
| --- | --- | --- | --- |
| Go（参考实现） | `github.com/axisvela/praxo-core-go/v2` | `v2.26.0` | [Go 独立消费者](docs/zh-CN/getting-started/consumer-go.md) |
| Python | `praxo-core` | `0.28.0` | [Python 独立消费者](docs/zh-CN/getting-started/consumer-python.md) |
| TypeScript | `@axisvela/praxo-core` | `0.28.0` | [TypeScript 独立消费者](docs/zh-CN/getting-started/consumer-typescript.md) |
| Java | `com.axisvela:praxo-core` | `0.20.0` | [Java 独立消费者](docs/zh-CN/getting-started/consumer-java.md) |
| Rust | `praxo-core` | `0.27.0` | [Rust 实现](docs/zh-CN/languages/rust/index.md) |
| C# | `Praxo.Core` | `0.25.0` | [C# 实现](docs/zh-CN/languages/csharp/index.md) |
| R | `praxocore` | `0.27.0` | [R 实现](docs/zh-CN/languages/r/index.md) |
| Ruby | `praxo-core` | `0.26.0` | [Ruby 独立消费者](docs/zh-CN/getting-started/consumer-ruby.md) |
| PHP | `axisvela/praxo-core` | `0.27.0` | [PHP 独立消费者](docs/zh-CN/getting-started/consumer-php.md) |
| Elixir | `praxo_core` | `0.26.0` | [Elixir 独立消费者](docs/zh-CN/getting-started/consumer-elixir.md) |
| Lua | `praxo-core` | `0.23.0-1` | [Lua 独立消费者](docs/zh-CN/getting-started/consumer-lua.md) |

完整列表见[语言实现目录](docs/zh-CN/languages/index.md)与
[独立仓库索引](docs/zh-CN/languages/repositories.md)。

表中“已记录注册表版本”取自 `language/registry-metadata.json` 的
`published_version`，可能落后于工作区源码版本；详见[注册表发布状态](docs/zh-CN/languages/registry-status.md)。
Java Maven Central 的 `0.20.0` 早于契约 `0.4.0`；已构建的契约 `0.4.0`
JAR 见 GitHub Release `java/v0.28.0`，Maven Central 发布仍为 `0.20.0`。PowerShell（PowerShell Gallery 的 `praxo-core-ps`）是 C# Core
的共享运行时封装，并非独立运行时循环。

## Go 参考实现快速开始

Go 是参考实现；其他运行时请使用上表。

```bash
go get github.com/axisvela/praxo-core-go/v2
```

先通过[Go 独立消费者](docs/zh-CN/getting-started/consumer-go.md)在自己的应用安装发布包，
运行确定性的允许/拒绝测试，无需检出源码、API Key 或模型服务。

然后从源码仓库运行 Ollama 端点示例：

```bash
export PRAXO_BASE_URL=http://localhost:11434/v1
export PRAXO_MODEL=llama3.2
cd language/go
GOWORK=off go run ./examples/quickstart
```

连接其他 OpenAI 兼容端点时，设置 `PRAXO_BASE_URL`、`PRAXO_API_KEY` 和
`PRAXO_MODEL`。PowerShell 使用 `$env:PRAXO_BASE_URL = "..."` 等写法。
CI 与发布使用 Go 1.26.11。示例展示工具调用、流式文本、事件与策略，前置条件见
[快速开始](docs/zh-CN/getting-started/quickstart.md)。

## 核心价值

- **明确治理边界：** 策略钩子、工具授权、人工审批与决策。
- **可恢复执行：** 检查点与会话契约支持恢复任务。
- **可观察行为：** 结构化事件与可选 OpenTelemetry 集成。
- **提供商无关：** 模型、记忆、工具、检索、沙箱接口可自行适配。
- **MIT 边界：** 可选集成与框架核心分离。

### 实现、证据与消费者责任

**Governed, Embeddable Agent Execution Kernel** 描述嵌入边界，不代表开箱即用的企业安全体系。
Go 是参考实现；各语言实现分别声明范围与证据。

| 领域 | Core 实现什么 | 测试验证什么 | 消费者必须提供什么 |
| --- | --- | --- | --- |
| Governed | Policy 钩子、工具授权与 HITL 集成 | 配置后的允许、拒绝与审批路径 | 身份认证、策略配置与强制执行；当前 Go 源码要求 Policy，除非显式退出，并要求显式工具范围；旧默认值仅供迁移 |
| Sandbox Support | 执行契约与适配器 | 契约行为与选定适配器边界 | 真实隔离运行时和部署加固；接口不等于操作系统隔离 |
| Recoverable | Session/Checkpoint 契约与恢复集成 | 序列化与限定范围的恢复夹具 | 持久存储、效果验证和幂等；Checkpoint 不保证外部事务或 exactly-once |
| Multilingual | 共享规范与独立语言实现 | 各语言声明的向量和行为覆盖 | 按语言限制选型，不假设完整 Go 功能对齐 |
| Multi-Agent | 全部 31 个 Core 实现提供受治理 `contract04` 委派（Go 中为 `pkg/agent/governeddelegation`）；旧版非受治理命名 `SubagentManager` 已于 2026-12-30 从 Go 及暴露它的 14 个实现移除；其余 16 个实现保留同步 helper seam；共享 `Subagent*` DTO 保留 | 受治理 launch、wait、cancel 与有界 close；声明绑定的 DELEG4 策略继承、范围收窄、共享预算与深度检查 | 受治理调用方获得父子策略/工具范围收窄、共享预算、深度限制与生命周期约束；同步 helper seam 不是受治理委派；分布式协调与持久编排仍由消费者负责 |

证据层次见[测试分类](docs/zh-CN/project/evaluation/test-and-evidence-taxonomy.md)，发布包验证见
[消费者 Starter](docs/zh-CN/getting-started/coding-agents.md)。

一个 Kernel 支持三个[集成层次](docs/zh-CN/reference/execution-profiles.md)：
**Standard Embedding**（现有行为）、**Governed Execution Profile**（验收提案，已有部分证据）、
**Embodied Integration Profile**（设计提案；AKROVELA 已有 P1/F5 与 E1-E8 确定性/本地组件证据，尚无已接受的 P2/P3 试点运行记录）。它们不是独立包或运行时开关。
必需治理由可信产品入口和实际效果边界执行，不能靠 Profile 名称产生。

它不是托管 Agent 服务、向量数据库、模型提供商或开箱即用的聊天产品。采用前请阅读
[采用指南](docs/zh-CN/getting-started/adoption.md)、[安全模型](docs/zh-CN/security/index.md)
和[框架对比](docs/zh-CN/project/evaluation/comparison.md)。

## 选择语言

Go 是参考实现，各语言 Framework Implementation（框架实现）遵循 [`spec/`](spec/README.md) 中版本化的规范契约，
按发行版准确绑定，提供符合各语言习惯的 API，并分别声明支持范围与限制。

| 运行时 | 使用入口 |
| --- | --- |
| Go | [安装与快速开始](docs/languages/go/index.md) |
| Python | [Python SDK](https://axisvela.github.io/praxo-core/zh-CN/languages/python/) |
| TypeScript / JavaScript | [TypeScript SDK](https://axisvela.github.io/praxo-core/zh-CN/languages/typescript/)、[JavaScript 示例](https://axisvela.github.io/praxo-core/zh-CN/languages/javascript/) |
| Java / Kotlin / Scala | [Java Framework](https://axisvela.github.io/praxo-core/zh-CN/languages/java/)、[Kotlin](https://axisvela.github.io/praxo-core/zh-CN/languages/kotlin/)、[Scala](https://axisvela.github.io/praxo-core/zh-CN/languages/scala/) |
| .NET | [C# SDK](https://axisvela.github.io/praxo-core/zh-CN/languages/csharp/)、[Visual Basic 示例](docs/languages/visual-basic/index.md) |
| 其他语言 | [完整语言实现目录](docs/zh-CN/languages/index.md) |

源码发布、包管理器发布、一致性测试和生产验证是不同状态。请按各语言页面安装，
并阅读[支持政策](docs/zh-CN/languages/support.md)，不能从源码标签推断完整功能一致或包仓库可用。

行为证据与契约交付形式分开跟踪，不设能力等级。[行为实验](docs/zh-CN/languages/behavior-lab.md)
记录已接入语言的场景级或原生套件证据；不支持项仍须明确记录。

## 可运行示例

| 目标 | 示例 |
| --- | --- |
| 用发布包连接真实模型 | [真实模型](language/go/examples/live-model) |
| 生成受校验 JSON | [Python](language/python/examples/structured-output)、[TypeScript](language/typescript/examples/structured-output)、[Java](language/java/examples/structured-output)、[C#](language/csharp/examples/structured-output) |
| 构建只读 Workspace Agent | [Workspace agent](language/go/examples/workspace-agent) |
| 将 Core 嵌入 HTTP 服务 | [Embedded service](language/go/examples/embedded-service) |
| 使用本地 MCP 客户端 | [Python](language/python/examples/mcp)、[TypeScript](language/typescript/examples/mcp)、[C#](language/csharp/examples/mcp) |
| 模型、工具与流式输出 | [Quickstart](language/go/examples/quickstart) |
| 审批与拒绝边界 | [Governed workspace](language/go/examples/governed-workspace) |
| 检查点恢复 | [Checkpoint](language/go/examples/checkpoint) |
| 策略控制命令执行 | [Sandbox](language/go/examples/sandbox) |
| 委派任务 | [Multi-agent](language/go/examples/multiagent) |
| 使用自己的适配器嵌入 | [Integrator](language/go/examples/integrator) |

按任务和语言组织的完整目录：
[文档示例页](docs/zh-CN/getting-started/examples.md)和
[language/go/examples/README.md](language/go/examples/README.md)。

## 场景教程与参考应用

场景教程是有界的教学切片；参考应用是组合级集成，源码实现已存在，端到端验收仍按应用分别进行。
下表顺序记录历史组合选择，不是当前扩展排期。

### 场景教程

| 场景 | 语言 | 教程 |
| --- | --- | --- |
| SE-01 全栈开发 | Go | [fullstack-workspace](language/go/Tutorial/fullstack-workspace) |
| SE-02 缺陷诊断与修复 | Python | [bug-repair](language/python/Tutorial/bug-repair) |
| SE-03 遗留系统重构与迁移 | Java | [legacy-migration](language/java/Tutorial/legacy-migration) |
| SE-04 测试生成 | C# | [test-generation](language/csharp/Tutorial/test-generation) |
| SE-05 代码审查与安全审计 | Go | [evidence-vault](language/go/Tutorial/evidence-vault)、[soc-alert-triage](language/go/Tutorial/soc-alert-triage) |
| SE-06 AIOps 根因分析与修复 | Erlang | [aiops-rca](language/erlang/Tutorial/aiops-rca)、[otp-recovery](language/erlang/Tutorial/otp-recovery) |
| SE-07 云与 FinOps 治理 | Ruby | [finops-review](language/ruby/Tutorial/finops-review) |
| SE-08 API 编排 | PHP | [api-orchestration](language/php/Tutorial/api-orchestration) |
| OP-01 服务台 | C# | [internal-service-desk](language/csharp/Tutorial/internal-service-desk) |
| OP-03 知识维护 | Python | [office-qa](language/python/Tutorial/office-qa) |
| OP-04 跨系统 RPA | Java | [rpa-reconciliation](language/java/Tutorial/rpa-reconciliation) |
| OP-05 招聘匹配 | Ruby | [recruiting-match](language/ruby/Tutorial/recruiting-match) |
| OP-06 员工入职 | Dart | [onboarding-plan](language/dart/Tutorial/onboarding-plan) |
| OP-07 高管经营简报 | R | [executive-brief](language/r/Tutorial/executive-brief) |

完整列表见[100 个候选 Agent 场景](docs/zh-CN/getting-started/agent-scenarios.md)与
[统一教程目录](docs/zh-CN/getting-started/tutorial-catalog.md)。

### 参考应用

| 历史顺序 | 语言 | 应用 | 状态 |
| --- | --- | --- | --- |
| 1 | PHP | [Drupal/Laravel 内容门户](language/php/application) | 源码实现；端到端验收待完成 |
| 2 | Java | [Spring Boot 服务台](language/java/application/service-desk) | 新增 JDBC 持久化与审阅路径；保留[电商助手](language/java/application/commerce-assistant) |
| 3 | Elixir / Erlang | [OTP 实时运维](language/elixir/application)、[Erlang](language/erlang/application) | 源码实现；端到端验收待完成 |
| 4 | Go | [云与 DevOps](language/go/application) | 源码实现；端到端验收待完成 |
| 5 | C++ / Rust | [工业/嵌入式](language/cpp/application)、[系统/边缘](language/rust/application) | 源码实现；端到端验收待完成 |
| 6 | COBOL | [批处理异常分析](language/cobol/application) | 源码实现；端到端验收待完成 |
| 7 | Julia | [科学计算](language/julia/application) | 源码实现；General 注册已撤回、未收录；端到端验收待完成 |
| 8 | Ruby | [Rails 服务台](language/ruby/application/service-desk) | 新增 Active Record 持久化与审阅路径；保留[商务助手](language/ruby/application/commerce-assistant) |

Python 另有一条宿主集成路线：[Django 服务台](language/python/application/django-service-desk)，
不构成 LangChain 集成声明。新场景已有本地确定性测试，其验收仍与历史电商证据分开。

按宿主和语言浏览[参考应用总目录](docs/zh-CN/getting-started/reference-applications.md)，
验收标准与当前限制见[参考应用组合](docs/zh-CN/project/status/delivery-history.md#reference-application-portfolio)。

## 仓库导览

| 位置 | 职责 |
| --- | --- |
| [`language/go/pkg/`](language/go/pkg) | Go 公开 API |
| [`language/go/adapters/`](language/go/adapters) | 可选模型、协议、遥测与运行时集成 |
| [`language/`](language/README.md) | 框架实现源码、构建、测试与 API 参考 |
| [`bindings/`](bindings/README.md) | Shell 与 PowerShell 运行时桥接 |
| [`spec/`](spec) | 规范契约、共享向量与 parity 清单 |
| [`language/go/examples/`](language/go/examples) | 可运行示例 |
| [`docs/`](docs) | 按用户任务分类的公开文档 |

Go 导入路径保持不变，语言源码已归入 `language/`、`bindings/` 和 `language/go/examples/`，
使用方请查看[源码迁移说明](docs/zh-CN/project/status/repository-layout.md)。

## 框架与生态

GitHub Latest Release 仅代表根 praxo-core 公共部分（`vX.Y.Z`）。Go 源码发布使用
`go/vX.Y.Z`，Go 模块发布由 `axisvela/praxo-core-go` 单独维护。语言与适配器独立
版本化，通过[语言发布索引](docs/zh-CN/languages/registry-status.md)发现，不占用
根 Latest 入口。

PRAXO-CORE 是独立的 MIT 框架。

可使用自己的适配器，或接入[可选 AxisVela 生态](docs/zh-CN/integrations/ecosystem.md)。
具体模块范围和限制见[适配器目录](docs/zh-CN/integrations/index.md)。

## 版本与贡献

契约 `SPEC_VERSION` `0.4.0` 于 2026-12-24 随 `2.24.0`（当时的根公共部分与 `go/v2.24.0`）
激活，包含默认治理、稳定执行分类和按发行版绑定。当前 Go 参考源码/模块版本为 `2.26.0`
（monorepo 标签 `go/v2.26.0`），根公共部分保持 `2.24.0`（根标签 `v2.24.0`，GitHub Latest）。
安装已发布版本使用 `go get github.com/axisvela/praxo-core-go/v2`。Go 模块路径为
`github.com/axisvela/praxo-core-go/v2`。`go/v2.26.0` 源码标签、`axisvela/praxo-core-go`
GitHub Release `v2.26.0` 与 Go 模块代理 `v2.26.0` 均已完成发布与下载包消费者核验；其他
Registry 或发布资产仍按各自发布记录处理。可选适配器发布与根发布分开处理。

[路线图](docs/zh-CN/project/planning/roadmap.md)确立维护导向，不表示弃用或全面禁止新增。
独立 0.x 框架实现按各自的[就绪门禁](docs/zh-CN/project/status/compatibility-policy.md#sdk-1-0-readiness)
向 1.0 推进，Go 保持 v2。

- [2.24.0 发布说明](docs/zh-CN/releases/2.24.0.md)
- [2.26.0 源码发布说明](docs/zh-CN/releases/2.26.0.md) 与 [2.27.0 预备源码说明](docs/zh-CN/releases/2.27.0.md)
- [2.17.0 发布说明](docs/zh-CN/releases/2.17.0.md)
- [版本历史](docs/zh-CN/releases/index.md)
- [兼容政策](docs/zh-CN/project/status/compatibility-policy.md)
- [v2 迁移](docs/zh-CN/project/release/migration-v2.md)
- [公开路线图](ROADMAP.md)
- [贡献指南](CONTRIBUTING.md)
- [安全问题报告](SECURITY.md)

## 交流与社区

- X：<https://x.com/axisvela>
- 微博：<https://weibo.com/u/1936025761>
- LinkedIn：<https://www.linkedin.com/company/axisvela/>
- Facebook：<https://www.facebook.com/profile.php?id=61596905732406>
- YouTube：<https://www.youtube.com/@axisvela>
- Discord：<https://discord.com/channels/1575163993767809064/1575164343148875977>
- GitHub Discussions：<https://github.com/axisvela/praxo-core/discussions>
- GitHub Issues：<https://github.com/axisvela/praxo-core/issues>
- 文档：<https://axisvela.github.io/praxo-core/>
- Architect：<https://axisvela.architect.pub>

## 许可证

MIT。参见 [LICENSE](LICENSE) 与[来源说明](docs/zh-CN/project/status/provenance.md)。
