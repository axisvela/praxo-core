# SDK 边界审计发现

**状态：** 审计发现与修复计划，记录于 2026-11-30，对应源码修订 `6661ab9e`
（Go 参考实现 `v2.12.0`）。这是内部工程评审，不是渗透测试或独立安全签署。
独立 containment 评审仍在 issue #8 跟踪。

判断下方历史发现是否仍未解决前，先阅读[源码标签与注册表后续记录](#current-source-tag-and-registry-status-2026-12-01)。
更晚的分发记录见[支持政策](../../languages/support.md)。源码包含修复或本次审计本身均不构成制品验收。

## 方法与证据级别

- 对 Go、Python、TypeScript、R、Fortran、Zig、Dart、PowerShell、OCaml、C# 实现
  做静态审查，重点为授权绑定、路径 containment、解析边界、流完成条件与发布门禁。
- 对全部其余已声明实现做 `model.generate` 与 `tool.invoke` 调用点表面扫描；
  覆盖表说明该扫描能支持与不能支持的结论。
- 对 Python、TypeScript、R、Dart、Zig 做本地运行探针。每项已确认发现均记录
  观察到的行为。
- PowerShell（pwsh 7）运行原生测试，OCaml 运行 API 快照；OCaml 字节码套件被
  本机 DkML 环境阻断，依赖托管 CI。
- 检查托管 CI 中应用组合与原生语言 conformance 的实际 job 结果；被跳过的 job
  不记为通过。
- Fortran 仅做静态审查；本机限制本地可执行文件验证，未为其生成任何二进制。

## 发现

### P0：Zig 审批参数别名绕过重授权

`language/zig/src/agent.zig:263`。`Interrupt` 按值复制 `ToolCall` 结构，但共享
底层参数表；审批处理器原地修改参数会同时改动原始快照，随后 `json.equals`
比较判定“未变化”，跳过第二次策略检查。探针记录到一次授权、一次副作用，
且被拒绝的目标在原地编辑后被执行。Interrupt 必须携带深拷贝，或由处理器返回
与原始快照比较的新参数。

### P0：Zig provider 数值转换导致 panic

`language/zig/src/json.zig:46`。对超出范围的浮点数（如 provider usage 值
`1e100`）执行 `@intFromFloat` 会使宿主进程 panic，而不是返回受控错误。
畸形或恶意的 provider 响应可终止嵌入应用。转换必须失败为
`ProviderError.ProviderJson` 或等价的类型化错误。

### P0：R agent 循环从不授权 `model.generate`

`language/r/R/core.R`（`agent_run`）。策略钩子只对 `tool.invoke` 生效，
不检查 `model.generate`，与 Go、Python、TypeScript、Fortran 循环不一致。
使用全拒绝策略的探针记录到一次模型调用、零次策略调用：意在管控全部模型
调用的策略被静默放行。

### P0：R JSON 解析与判等接受错误或畸形值

`language/r/R/json.R`。`json_parse` 对截断字面量（`truX`、`falsX`、`nulX`）、
未闭合字符串、非法转义与前导零数字均不报错。`json_equals` 对未命名列表只比较
名称和长度，导致 `list(1)` 与 `list(2)` 判等为真。必须实现并测试字面量/字符串
严格校验与数组逐元素比较。

### P1：TypeScript 发布包 smoke 未覆盖工具授权链

`language/typescript/tests/installed-smoke.js:7`、
`.github/workflows/release-typescript.yml:57`。smoke 注册了工具，但静态模型
直接返回、未发起工具调用，也未配置 policy 或验证拒绝路径。包安装、导入和普通
模型调用通过，不能证明发布 tarball 中的工具执行与授权路径可用。源码树测试不能
替代制品验证；PHP 0.10.1 拆包遗漏是前车之鉴。最终 `.tgz` 的消费者必须运行
一次允许调用产生预期效果、一次拒绝调用零效果，并断言加载路径位于消费者目录。

### P1：Zig 相对路径授权丢失开头的 `..`

`language/zig/src/runtime.zig:205`。归一化仅在组件栈非空时弹出父级，因此
`../allowed/secret` 被归一化为 `allowed/secret` 并在相对 `allowed` 授权下被放行。
探针确认契约预期的拒绝未发生。开头的 `..` 段必须保留并判为越权。

### P1：R 路径 containment 在所有平台上大小写不敏感

`language/r/R/core.R:157`（`path_within`）。两侧均被转小写，在大小写敏感
文件系统上，`/tmp/allowed` 的授权会放行 `/tmp/ALLOWED/secret`。探针已确认。
大小写折叠必须仅限于大小写不敏感的文件系统。同文件的 `openai_compatible`
存储了 `timeout` 字段但从未传给 curl（`R/openaicompat.R:121-126`），请求可能
无限挂起；该选项必须接到 curl 的时间限制上。

### P1：Elixir 与 Erlang 从不授权 `model.generate`

`language/elixir/lib/praxo/agent.ex` 与
`language/erlang/src/praxo_agent.erl`。两者循环只对 `tool.invoke` 调用
`authorize`，不存在 `model.generate` 调用点。意在管控推理、成本或 provider
选择的策略不会被查询，与上述 R 缺陷同类。`language/elixir/application` 的
应用级策略自行处理 `model.generate`，恰好掩盖了该消费方的 Core 缺口。

### P2：Dart 数值表示变化不会触发重授权

`language/dart/lib/src/json.dart:48`。`Json.equals` 用 `==` 比较数值，而 Dart
认为 `1` 与 `1.0` 相等，`jsonDecode` 却保留 `int`/`double` 区别。中间件把 `1`
改成 `1.0` 后，“未变化”判定成立，跳过重授权。探针已确认判等折叠。应按解码后的
数值表示比较，或明确记录该限制。OCaml 与 JavaScript 在解析阶段完全无法区分两种
表示，属于固有局限，记为限制而非缺陷。

### P2：Python 根目录授权错误拒绝合法子路径

`language/python/praxo/policy.py:103`。`_within` 向授权根追加 `os.sep`，当
根目录本身以分隔符结尾时会形成重复分隔符。已复现：授权根 `D:\` 拒绝了
`D:\profile\code\axis-vela\praxo-core\language\python`。这是错误拒绝而非越权，
但说明向量套件与原生测试未覆盖基础路径根。包含关系应按路径组件判断，并补充
盘符根、POSIX 根、UNC 根及 sibling-prefix 回归。对应的 TypeScript 探针在本环境
两次超时，不记为已确认的 TypeScript 缺陷。

### P2：TypeScript 测试清单持续漏跑

`language/typescript/package.json:57`、
`.github/workflows/ci-typescript.yml:161`、
`.github/workflows/release-typescript.yml:53`。`npm test` 缺少
`behavior.test.js` 与 `tool-schema.test.js`；SDK CI 与发布流程包含前者但仍缺
后者，后者校验工具参数与风险信息进入模型工具声明，属于实际契约行为。本次以
通配符运行全部文件，101 项全部通过；风险在于未来回归不会阻断发布。应统一为
自动发现目标文件的单一测试入口，而不是维护多份手写清单。

### P2：共享 Go HTTP 客户端丢失默认重定向跳数限制

`pkg/httpclient/client.go:69` 与 `client.go:210`。自定义 `CheckRedirect` 正确
拒绝跨源跳转，但从不检查 `len(via)`，Go 内置跳数限制随之失效。同源重定向循环
只能等待总超时；调用者关闭超时后则完全无界。这是资源消耗与失败边界缺口，而非
凭证泄露，且与[边界加固设计](../../security/boundary-hardening.md)
中的跳数约束不一致。保留同源检查，增加有限跳数，并覆盖重定向循环回归。

### P2：安全支持与 roadmap 记录已偏离发布事实

`SECURITY.md:9`、`ROADMAP.md:3`、`docs/project/planning/roadmap.md:3`、
`docs/security/boundary-hardening.md:121`。`VERSION` 与 GitHub Release 已是 Go
`2.12.0`，而安全策略仍把 `2.11.x` 标为当前支持线，roadmap 仍写 `2.11.3`，
加固状态仍把已发布变更描述为未发布。审计期间 roadmap、元数据与门禁检查全部
通过，说明一致性检查本身存在覆盖缺口。当前版本与支持线应自动校验；安全修复按
实现、版本、源码 SHA、制品与验证范围记录。历史记录保持只增不改，新状态以
追加方式呈现。

## Fortran 验证限制

Fortran agent 循环的静态审查显示：`model.generate` 授权
（`praxo_agent.f90:190`）与中间件/审批编辑后的最终重授权
（`praxo_agent.f90:469-471`）与参考语义一致；`governance.f90` 覆盖
deny-before-effect、委托深度、预算与范围收缩。路径策略已文档化为词法归一化、
不解析符号链接（`language/fortran/README.md:264`），属于声明过的限制而非隐藏
缺陷。JSON 解析有界（262144 字节、4096 节点、64 深度），RE2 桥接 `max_mem`
上限 8 MiB。托管 `fortran-conformance` 在 `8497dc48` 通过。本次审计未做本地
运行时验证，因为本机限制本地可执行文件生成；托管 CI 是唯一执行证据，本地
独立复跑仍未完成。

## 实现覆盖

本轮未对全部已声明实现做认证。下表记录实际审查范围。“已审查”指逐行检查
agent 循环、授权绑定及对应解析或路径接口；“表面扫描”指仅自动检索
`model.generate` 与 `tool.invoke` 调用点；“未审计”指本轮未审查，也不作任何
方向的结论。

| 实现 | 本轮状态 | 证据 |
| --- | --- | --- |
| Go | 已审查（前次） | 本地测试、vet、发布门禁 |
| Python | 已审查 | 本地探针、120 项原生测试 |
| TypeScript | 已审查 | 构建加 101 项测试，发布 smoke 缺口 |
| R | 已审查 | 原生测试、向量、探针 |
| Fortran | 静态审查 | 托管 `fortran-conformance` 通过；无本地产物 |
| Zig | 已审查 | 13 项 agent 测试、向量、探针 |
| Dart | 已审查 | 向量通过；数值重授权缺口 |
| PowerShell | 已审查 | pwsh 7 wrapper 测试通过；委托 C# Core |
| OCaml | 已审查 | API 快照通过；本地运行被 DkML 环境阻断 |
| C# | 已审查共享不变量 | model 授权、深拷贝快照、托管测试 |
| Elixir | 表面扫描，有发现 | 循环缺少 model 授权 |
| Erlang | 表面扫描，有发现 | 循环缺少 model 授权 |
| Java | 仅表面扫描 | 存在 `model.generate` 与 `tool.invoke` |
| Rust | 仅表面扫描 | 存在 `model.generate` 与 `tool.invoke` |
| C、C++ | 仅表面扫描 | 存在授权调用点 |
| PHP、Ruby | 仅表面扫描 | 存在授权调用点 |
| Swift、Julia | 仅表面扫描 | 存在授权调用点 |
| Haskell | 仅表面扫描 | 存在 `model.generate` |
| Lua、Perl、Nim、V、D | 仅表面扫描 | 存在授权调用点 |
| Delphi、COBOL、Objective-C | 仅表面扫描 | 存在授权调用点 |
| MATLAB / Octave | 仅表面扫描 | 共享模块存在调用点 |
| Kotlin、Scala、Groovy、Clojure、F#、OpenCL | 未审计 | 基于 JVM/.NET/Core 的示例 |
| Lisp、Tcl、Prolog | 未审计 | bridge 包装层 |
| Ada、Mojo、Solidity、VBScript、FoxPro、Classic VB、Q、Assembly、Scratch、ABAP | 未审计 | 计划或受门禁，无运行时 |

表面扫描发现调用点不能证明顺序正确、最终重授权或零副作用；这些实现在完成逐行
审查前，其 `complete` 标签不应被视为安全结论。


## 修复状态（2026-11-30）

本节及后续修复计划保留 2026-11-30 历史快照；后续源码标签与 registry 状态见
[2026-12-01 补充](#current-source-tag-and-registry-status-2026-12-01)。

源码修复已合入但尚未发布；版本号未变，各语言发布流程仍需运行新增测试。下列验证
除特别说明外均为本地运行时证据。Zig conformance 未在本地重建，因为本机限制可执行
文件生成；托管 CI 仍是发布门禁。

| 项目 | 状态 | 本地验证 |
| --- | --- | --- |
| P0 Zig 审批参数别名 | 源码已修复，未发布 | \zig test src/agent_test.zig\ 13/13 |
| P0 Zig provider 数值 panic | 源码已修复，未发布 | \zig test src/openaicompat_test.zig\ 7/7 |
| P0 R \model.generate\ 授权 | 源码已修复，未发布 | R 测试套件 |
| P0 R JSON 严格性与数组判等 | 源码已修复，未发布 | R 测试套件与向量 |
| P1 Zig 开头 \..\ | 源码已修复，未发布 | \zig test src/agent_test.zig\ |
| P1 R 路径大小写与 curl 超时 | 源码已修复，未发布 | R 测试套件 |
| P1 Elixir \model.generate\ 授权 | 源码已修复，未发布 | Elixir 测试套件 |
| P1 Erlang \model.generate\ 授权 | 源码已修复，未发布 | \python language/erlang/run-tests.py\ |
| P1 TypeScript 发布 smoke | 源码已修复，未发布 | 对消费者安装运行 installed-smoke |
| P2 Dart 数值重授权 | 源码已修复，未发布 | \dart run test/run.dart\、向量 |
| P2 Python 根路径 containment | 源码已修复，未发布 | 120 项 Python 测试、\	est_path_policy.py\ |
| P2 Go 重定向跳数 | 源码已修复，未发布 | \go test ./pkg/httpclient/\ |
| P2 TypeScript 测试入口 | 源码已修复，未发布 | ode --test tests/all.test.js\ 101/101 |
| P2 版本一致性 | 源码已修复，未发布 | \	est_roadmap.py\ 11/11 |

关闭前仍需：提升并发布受影响 SDK、在各发布流程运行新增测试、记录制品与 registry
证据。独立 containment 评审（issue #8）仍未关闭。

## 修复计划

1. **P0，在下一个 R 与 Zig 版本之前：** Zig interrupt 参数深拷贝或改为返回值；
   Zig 浮点转换改为受控错误；R 补上 `model.generate` 授权；R JSON 字面量/字符串
   严格校验；R 的 `json_equals` 支持数组比较。
2. **P1：** Zig 相对授权保留并拒绝开头的 `..`；R 按平台区分路径大小写并接通
   curl 超时；Elixir 与 Erlang 补 `model.generate` 授权；TypeScript 发布包
   allow/deny 消费者 smoke。
3. **P1 发布门禁：** 为上述每项发现向所属语言的 conformance 与发布流程补回归
   测试，使 R、Zig、Elixir、Erlang、Dart 的 `complete` 成熟度标签重新具备含义。
4. **P2：** Dart 数值表示重授权；Python 根路径按组件比较并补根/sibling-prefix
   向量；TypeScript 统一测试入口；Go 共享客户端有限重定向跳数；版本/支持线
   一致性自动校验。
5. **覆盖跟进：** 对仅表面扫描与未审计的实现做逐行审查，之后才能作为安全边界
   引用。

## 范围外

- 全部 31 个实现的运行时复验。
- 真实 provider、工作区 provider、负载或生产测试。
- 声称修复上述事项即完成 issue #8 跟踪的独立 containment 评审。

## 当前源码标签与 Registry 状态（2026-12-01） {#current-source-tag-and-registry-status-2026-12-01}

上文“未发布”指审计当日，不代表当前源码标签。对下表每个源码标签执行
`git merge-base --is-ancestor 3e35f58d <tag>` 均成功，证明标签包含该修复提交，
不新增运行时、发布流程、制品或独立验收证据。Registry 状态取自已有
[发布记录](../../languages/registry-status.md)，不是新一轮在线 registry 审计。

| 实现 | 包含 `3e35f58d` 的源码标签 | 已记录 Registry 状态 |
| --- | --- | --- |
| Go | `v2.13.0` | Go proxy `v2.13.0`；版本与源码标签一致；本次不新增消费者 smoke |
| Python | `python/v0.13.0` | PyPI `0.12.0`；早于修复提交 |
| TypeScript | `typescript/v0.12.0` | npm `0.11.0`；早于修复提交 |
| R | `r/v0.13.0` | r-universe `0.12.0`，已记录构建 HEAD `9b417e3`；未证明该制品含较新源码标签修复 |
| Zig | `zig/v0.10.0` | 无中央 registry；仅证明源码标签包含修复 |
| Dart | `dart/v0.9.0` | pub.dev `0.8.2`；未记录较新源码版本发布 |
| Elixir | `elixir/v0.12.0` | Hex `0.11.1`；早于修复提交 |
| Erlang | `erlang/v0.11.0` | Hex `0.10.1`；早于修复提交 |

源码包含修复不等于历史发现已获独立验收。发布/制品检查与消费者 smoke 仍只覆盖原记录的
精确版本与运行。Split 标签、索引条目和 registry 制品相互独立，不自动继承源码标签的验证。
Issue #8 仍未关闭。本次不将后续仅源码变更标为已发布。
