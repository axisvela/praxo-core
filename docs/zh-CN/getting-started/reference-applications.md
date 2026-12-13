# 参考应用总目录

通过这些应用了解 PRAXO-CORE（praxo-core、praxocore）如何融入应用结构：工具、模型调用、
策略、宿主服务和用户任务。选择最接近自己项目的宿主，再按对应 README 安装、测试和按需连接真实模型。

这些是可复用的起点，不是现成托管产品。表格区分可运行/有测试源码、仅编译组件与移动端宿主草图。
详细运行与验收历史见[应用证据](../project/evaluation/verification-applications.md)和
[交付历史](../project/status/delivery-history.md#reference-application-portfolio)。

## 选择起点

- Web 或业务服务：下表的 Spring Boot、Django、Rails、Laravel、Next.js、ASP.NET Core。
- 运维或边缘集成：Go、Elixir/Erlang、Rust、C/C++、PowerShell。
- 科学计算或批处理审阅：Julia、R、Fortran、MATLAB/Octave、COBOL。
- 较小的教学任务：先看[教程目录](tutorial-catalog.md)，不必从完整应用开始。

## Web 与业务应用 {#web-and-business-applications}

| 语言/宿主 | 应用源码 | 可学习内容 | 当前范围 |
| --- | --- | --- | --- |
| Java / Spring Boot | [服务台](https://github.com/axisvela/praxo-core/tree/main/language/java/application/service-desk)、[电商助手](https://github.com/axisvela/praxo-core/tree/main/language/java/application/commerce-assistant) | JDBC 工单草稿/审阅，或目录/购物车/结账审阅 | 源码与测试；服务台为当前主验证路径，托管真实模型验收待完成 |
| Python / Django | [服务台](https://github.com/axisvela/praxo-core/tree/main/language/python/application/django-service-desk) | 应用拥有工单、身份、草稿与审阅 | 源码与本地测试；端到端验收待完成 |
| Ruby / Rails | [服务台](https://github.com/axisvela/praxo-core/tree/main/language/ruby/application/service-desk)、[商务助手](https://github.com/axisvela/praxo-core/tree/main/language/ruby/application/commerce-assistant) | Active Record 审阅与商务工具 | 已有源码实现；两条路径的证据分别记录 |
| PHP / Laravel、Drupal | [Laravel 编辑工作室](https://github.com/axisvela/praxo-core/tree/main/language/php/application/ai-editorial-studio)、[Drupal 内容助手](https://github.com/axisvela/praxo-core/tree/main/language/php/application/drupal-content-copilot) | 模型撰写草稿与发布审阅 | 源码与本地测试；Laravel 已有 CI/真实模型记录，Drupal 运行时未验证 |
| TypeScript / Next.js | [Storefront](https://github.com/axisvela/praxo-core/tree/main/language/typescript/application/storefront) | App Router/BFF、订单草稿与拒绝结账 | 源码、本地测试与构建；端到端验收待完成 |
| C# / ASP.NET Core | [工业维护](https://github.com/axisvela/praxo-core/tree/main/language/csharp/application/industrial-maintenance) | Blazor/SignalR 与模拟网关审阅 | 源码与本地测试；端到端验收待完成 |
| JavaScript / TypeScript 运行时 | [客服聊天助手](https://github.com/axisvela/praxo-core/tree/main/language/javascript/application/support-chatbot) | 使用 TypeScript 框架实现的只审阅客服流程 | 源码与本地测试；共享运行时应用示例 |
| Clojure / Java 运行时 | [市场风险审阅](https://github.com/axisvela/praxo-core/tree/main/language/clojure/application/market-risk-review) | 只审阅市场风险流程 | 源码与本地测试；共享运行时应用示例 |

PHP 还保留[内容审阅前置示例](https://github.com/axisvela/praxo-core/tree/main/language/php/application/content-review)。
Agent 驱动的编辑工作室是 AI-native 路径，前置示例可用于学习宿主装配。

## 运维与边缘应用 {#operations-and-edge-applications}

| 语言/宿主 | 应用源码 | 可学习内容 | 当前范围 |
| --- | --- | --- | --- |
| Go | [云与 DevOps Agent](https://github.com/axisvela/praxo-core/tree/main/language/go/application) | HTTP/CLI、信号查询与修复草稿 | 源码、测试和真实模型记录；历史依赖使用本地 module replace |
| Elixir / OTP | [运维助手](https://github.com/axisvela/praxo-core/tree/main/language/elixir/application) | 监督树、遥测与修复审阅 | 源码测试与真实模型记录；制品验收另行跟踪 |
| Erlang / OTP | [运维助手](https://github.com/axisvela/praxo-core/tree/main/language/erlang/application) | 原生 OTP 监督与有界工具 | 源码测试与真实模型记录；源码运行时证据 |
| Rust | [边缘网关](https://github.com/axisvela/praxo-core/tree/main/language/rust/application) | 应用自有网关适配器与动作草稿 | 源码、测试和真实模型记录；历史依赖使用本地 path |
| C++ | [工业边缘](https://github.com/axisvela/praxo-core/tree/main/language/cpp/application) | 设备适配器与生命周期边界 | 源码/静态库构建；运行验收待完成 |
| PowerShell / C# 运行时 | [FinOps 审阅](https://github.com/axisvela/praxo-core/tree/main/language/powershell/application/finops-review) | 只审阅运维工具 | 源码与本地测试；使用 C# 框架实现 |

## 原生、科学计算与既有宿主 {#native-scientific-and-existing-hosts}

| 语言/宿主 | 应用源码 | 当前范围 |
| --- | --- | --- |
| C | [设备诊断审阅](https://github.com/axisvela/praxo-core/tree/main/language/c/application/device-diagnostics-review) | 源码/对象编译；只审阅组件，无可执行程序 |
| COBOL | [批处理异常分析](https://github.com/axisvela/praxo-core/tree/main/language/cobol/application) | 源码与确定性批测试；无随附在线 HTTP/TLS 传输 |
| D | [组合风险审阅](https://github.com/axisvela/praxo-core/tree/main/language/d/application/portfolio-risk-review) | 源码/对象编译；只审阅 |
| Dart | [现场服务审阅](https://github.com/axisvela/praxo-core/tree/main/language/dart/application/field-service-review) | Dart 领域实现与 Flutter 边界草图；移动运行时验收待完成 |
| Delphi / Free Pascal | [税务审阅](https://github.com/axisvela/praxo-core/tree/main/language/delphi/application/tax-review) | 源码/对象编译；只审阅 |
| Fortran | [气象仿真审阅](https://github.com/axisvela/praxo-core/tree/main/language/fortran/application/weather-simulation-review) | 源码与本地数值测试；只审阅 |
| Haskell | [策略仿真审阅](https://github.com/axisvela/praxo-core/tree/main/language/haskell/application/policy-simulation-review) | 源码与本地测试；只审阅 |
| Julia | [科学计算](https://github.com/axisvela/praxo-core/tree/main/language/julia/application) | 源码测试与真实模型记录；Registry 验收另行跟踪 |
| Kotlin / Java 运行时 | [Android 现场服务审阅](https://github.com/axisvela/praxo-core/tree/main/language/kotlin/application/field-service-review) | Kotlin/JVM 领域实现与 Android 宿主草图；Android 运行验收待完成 |
| Lua | [灌溉计划审阅](https://github.com/axisvela/praxo-core/tree/main/language/lua/application/irrigation-plan-review) | 源码与本地测试；只审阅 |
| MATLAB | [信号趋势审阅](https://github.com/axisvela/praxo-core/tree/main/language/matlab/application/signal-trends-review) | 共享源码经 Octave 测试；原生 MATLAB 未验证 |
| Nim | [维护分诊审阅](https://github.com/axisvela/praxo-core/tree/main/language/nim/application/maintenance-triage-review) | 源码检查；只审阅 |
| Objective-C | [隐私审阅](https://github.com/axisvela/praxo-core/tree/main/language/objc/application/privacy-review) | 源码/对象编译；只审阅 |
| OCaml | [架构图审阅](https://github.com/axisvela/praxo-core/tree/main/language/ocaml/application/architecture-graph-review) | 源码与本地测试；只审阅 |
| Octave | [信号趋势审阅](https://github.com/axisvela/praxo-core/tree/main/language/octave/application/signal-trends-review) | 源码与本地测试；只审阅 |
| Perl | [合规跟踪审阅](https://github.com/axisvela/praxo-core/tree/main/language/perl/application/compliance-tracking-review) | 源码与本地测试；只审阅 |
| R | [零售需求与定价](https://github.com/axisvela/praxo-core/tree/main/language/r/application) | 源码与本地测试；端到端验收待完成 |
| Scala / Java 运行时 | [批处理分析审阅](https://github.com/axisvela/praxo-core/tree/main/language/scala/application/batch-analytics-review) | 源码与本地测试；无 Spark 集成 |
| Swift | [iOS 现场服务审阅](https://github.com/axisvela/praxo-core/tree/main/language/swift/application/field-service-review) | 领域源码与 SwiftUI 宿主草图；iOS 运行验收待完成 |
| V | [发布预检](https://github.com/axisvela/praxo-core/tree/main/language/v/application/release-preflight) | 源码检查；只审阅 |
| Zig | [网关健康审阅](https://github.com/axisvela/praxo-core/tree/main/language/zig/application/gateway-health-review) | 源码/对象编译；只审阅组件，无可执行程序 |

## 运行与改造

1. 打开应用 README，使用该应用自己的依赖和安装命令。
2. 先运行确定性测试，再增加凭据或真实模型。
3. 用自己的业务服务替换 fixture 工具，保留策略和审阅边界。
4. 按任务需要通过[应用嵌入清单](../guides/application-integration-checklist.md)增加部署控制。

框架实现与应用的发布范围不同，应用固定的依赖可能早于当前框架包。
升级时结合[发布状态](../languages/registry-status.md)与应用测试；较小示例见
[示例目录](examples.md)和[教程目录](tutorial-catalog.md)。
