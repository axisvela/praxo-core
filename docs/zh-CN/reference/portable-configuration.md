# 可移植配置设计

**状态：实验原型，非活动契约；2026-12-12。** Go（`internal/portableconfig`）、
Python（`praxo.portable_config`）和 TypeScript（`src/portableconfig.ts`）提供下述
子集的实验加载器。Nim、D、V、OCaml、Zig、C、C++、Objective-C、Swift 与 Delphi
另有内部 pilot
（`language/nim/src/praxo/experimental/portable_shared_config.nim`、
`language/d/source/praxo/experimental/portable_shared_config.d`、
`language/v/praxo/experimental/portableshared/portable_shared_config.v`、
`language/ocaml/src/experimental/praxo_portable_shared_config.ml`、
`language/zig/src/portable_shared_config.zig`、
`language/c/src/portable_shared_config.c`、
`language/cpp/src/portable_shared_config.cpp`、
`language/objc/src/PraxoPortableShared.m`、
`language/swift/Sources/PraxoCore/Experimental/PortableSharedLoader.swift`、
`language/delphi/src/portable_shared_config.pas`），不进入包 API。
`cmd/praxo` 原型提供 `config validate` 与 `config check`；
`run` 不是受支持 CLI。原型不激活契约、不改变 `SPEC_VERSION`、不新增活动向量组、
不发布软件包，也不证明跨语言实现已可互换。

已实现的源码入口见[治理 API 指南](../guides/governance-api.md)，已有要求见
[执行契约演进](contract-evolution.md)。

## 入口核对（2026-12-25）

- 旧公开 `praxo.config/v1` `0.3.0` loader（含 Python `praxo.portable_config` 与 Go
  `language/go/internal/portableconfig`）是不同的遗留入口：只接受 `0.3.0` 文档并拒绝
  `0.4.0` 文档，属于实验/遗留入口，不是 active `0.4.0` portable-configuration 入口。
- 2026-12-30 核对（取代 2026-12-25 的旧计数）：active `0.4.0` `portable-configuration`
  （CONFIG4）与 MCP4 组件由全部 31 个当前 Core 源码绑定公开声明（已推送 `0.4.0` 源码标签上的
  31 个公开 release claim），并与治理及受治理委派（DELEG4）一同声明。Go、Python、TypeScript
  与 Java 提供公开原生入口（`contract04`、`praxo.contract04`、`dist/contract04`、
  `portableconfig.Contract04`），其余 27 个当前 Core 实现也对其当前 `0.4.0` 绑定声明
  CONFIG4/MCP4 与 DELEG4。12 个 Bridge/Sample 快照携带 `0.4.0` 标签但不声明 Core 组件，
  6 个 planned 条目既无发布标签也无契约绑定。
- 这 31 个 `0.4.0` 声明方在各自声明范围内具备原生配置、MCP 生命周期与隔离打包制品/缺文件
  负控证据。Haskell 的遗留 `Praxo.PortableConfig` 原型模块与其声明的 `0.4.0` 组件属于不同
  表面。MATLAB 共享代码在 GNU Octave 11.3.0 下验证（原生 MATLAB 未验证），声明本身不等于
  生产验收。
- `cmd/praxo` 原型只提供 `config validate` 与 `config check`；受支持的 `cmd/praxo run`
  仍未实现，不能当作可用 CLI 命令。
- 扩展（extension）声明仍是提案；尚无实现将其作为已接受组件发布。

## 目标与边界

应用应能在兼容的原生实现之间复用同一份声明式 Agent 定义，并独立选择实现语言。
兼容指在已验证的共同能力范围内保持等价的治理与执行义务，不要求类名、模型回答、
延迟、调度顺序或原生异常类完全相同。

首个目标是对**新运行**切换实现。迁移进行中的执行、导入任意原生对象、迁移
checkpoint、保证 exactly-once 外部效果，不属于本提案初期范围。

| 关注点 | 设计选择 |
| --- | --- |
| 原生构造器 | 保留语言惯例和既有名称，增加薄配置装配层，而非重命名已发布 API。 |
| 原生错误 | 保留原生异常、结果和 cause；公共诊断通过评审后的错误契约映射。 |
| 验证时机 | 统一新配置装配层的边界，不强制所有旧构造器在同一时刻报错。 |
| Agent 循环 | 继续使用各语言独立实现，不将所有语言转调 Go。 |
| Legacy 入口 | 保留已记录的迁移行为；可移植加载器不得回退到宽松入口。 |
| 部署选择 | 将语言实现及制品选择与可移植 Agent 定义分离。 |

现有 Go bridge 不是这里设计的 launcher。原生 `Options`、provider profile，
以及 Spring、Django、Laravel 的应用设置，也不是可移植 Agent 定义。一个 JSON
形状的工具或策略引用，不等于其实现。

## 分层

### 多份定义，每份一个 Agent {#multiple-definitions-one-agent-each}

每份 `praxo.config/v1` 定义保留一个 `agent`。加载器可以装配多份独立定义，由宿主
服务目录通过已授权的 `serviceId` 和不可变有效 revision 选择。不向当前 schema 添加
`agents`、`services`、部署设置、隐式继承或 include。目录不是可移植定义，也不是
已接受的部署语法。

装配之间隔离绑定、policy、扩展、可变状态和资源所有权，包括指向不同目标的同名
工具。安装或激活前预检全部必需绑定和扩展计划；无效定义安装/激活次数为零，后续
候选失败需有界清理，但不承诺撤销任意远程效果。热更新只发布准备完成的候选，
在途运行固定到旧 revision，直到可以排空其资源。

[可配置服务设计](configured-service.md)定义拟议多服务和共用客户端边界。其 HTTP API
及独立 UI 均为 1.0/稳定基线之后的长期工作，不是活动契约，也不向本提案增加字段。
应用当前可直接嵌入原生框架实例，无需 loader、服务或 UI；配置安全修复不启动延期的
服务实施。

### 装配分层 {#assembly-layers}

```text
可移植定义                         部署选择
  model、governance、tools、limits    实现语言 + 精确的已安装制品
                 \                 /
              无执行地解析与归一化
                       |
              校验 schema、版本与能力
                       |
              解析可信绑定与凭据引用
                       |
              构建并冻结有效装配
                       |
              原生运行入口复核必需控制
                       |
              原生模型/工具循环及效果边界
```

可移植层位于原生 SDK 装配之上。Core 不得为此导入可选 adapter。宿主提供可信的
adapter、policy、tool、approval、storage 工厂。命令行 launcher 可以转换输入、
选择运行时，但不得再实现一套 Agent 循环。

## 拟议定义

以下 YAML 仅用于说明，不是现有命令接受的输入。`praxo.config/v1` 是拟议标识，
不是已冻结或激活的版本。

```yaml
apiVersion: praxo.config/v1
contractVersion: "0.3.0"
agent:
  model:
    adapter: openai-compatible
    model: example-model
    baseUrl: https://models.example.com/v1
    credentials:
      apiKeyEnv: PRAXO_API_KEY
  governance:
    policy:
      mode: required
      binding: policy.catalog-read.v1
    toolScope:
      mode: named
      names: [catalog.lookup]
  tools:
    - name: catalog.lookup
      binding: tool.catalog-lookup.v1
  limits:
    maxSteps: 8
  requirements:
    - final-tool-reauthorization
```

上述每个字段和能力标识都需经过 schema 评审。尤其是配置请求的契约必须与目标制品
声明的发布绑定相符；修改配置中的版本号不能升级已安装 SDK。

## 表示规则

拟采用 JSON 作为规范数据模型。YAML 仅在能产生完全相同的已验证模型时，作为可选
人工编辑语法。初期只支持 JSON，比各 SDK 使用不一致的 YAML 解析器更合适。
launcher 可以把获准的 YAML 转成 JSON，避免要求 C 等原生 SDK 引入 YAML 依赖。

实现前的 schema 评审应确定：

- UTF-8 输入、输入体积与嵌套上限，以及重复键拒绝规则。
- 拒绝未知字段、非有限数值、冲突字段和未知必需能力，不静默忽略或自动降级。
- 明确整数范围，布尔值不作为整数；使用可移植数值边界，不依赖 JavaScript 或
  某种原生整数宽度。
- 拟议时长字段统一为毫秒；分别定义 provider 调用超时、run deadline 和 shutdown
  grace。缺省、零、禁用和无限制必须明确，不能继承 SDK 各自默认值。
- 只有一份经过评审的默认值表；原生默认值不得改变归一化结果。
- 不支持任意表达式求值、递归环境变量插值、可执行 YAML tag、隐式对象构造或
  自动文件 include。
- 若采用 YAML，拒绝 merge key 和含糊的隐式标量转换；显式评审 alias 和嵌套
  行为，而非直接继承解析器默认设置。

归一化配置仍然是定义，不是授权决定，也不是已验证的执行计划。脱敏诊断视图不能
替代包含凭据引用的可执行配置。

## 治理与绑定

| 可移植意图 | 装配行为要求 |
| --- | --- |
| 缺失 policy 或必需绑定不存在 | 在模型请求或工具执行前拒绝。 |
| 显式无 policy 模式 | 仅当可信宿主允许时有效，不关闭任何其他检查。 |
| 缺失 scope | 拒绝，不能解释为全部工具。 |
| Scope 为 `none` | 不暴露、不调用任何工具。 |
| Scope 为 `named` | 解析全部名称，仅允许这些名称，仍受 policy 和 approval 约束。 |
| Scope 为 `all-registered` | 快照可移植装配声明的工具绑定，而非进程中所有可用工具。 |
| 已提供的 policy 拒绝或失败 | fail-closed，不因其他控制被显式放宽而跳过。 |

为了可移植，定义中的工具声明应是该装配绑定的完整工具集。运行时特有的隐式内置
工具不得进入 all-registered 范围。需要便于审查权限集合的部署应优先采用 named。

绑定 ID 由可信注册表解析，不能是任意类名、导入路径、shell 命令、脚本或下载代码。
每个绑定需有身份、版本化输入输出契约、支持的操作和行为测试。ID 相同不代表授权
或业务行为相同。

冻结前需解析并绑定实际 policy/tool 实例。后续注册或同名替换不能改变该装配的执行
目标；重新绑定必须重新装配。现有原生实现也必须按此义务验证后，才能声明加载器
验收通过。

回调、闭包、取消对象、事件 sink 和持久化 store 仍由宿主提供。共享服务或进程协议
可以使其绑定可移植，但不能把任意原生代码转换成另一种语言。可选传输与隔离保证
需要各自的证据。

### 绑定协议（原型）

原型将宿主绑定形式化如下：

- ID 带版本：`<kind>.<name>.v<major>`，例如 `tool.catalog-lookup.v1`。
- 宿主按 ID 注册工具与策略实现，并为配置的 adapter 提供模型工厂；配置只引用 ID。
- 工具注册同时声明期望的工具名；用不同声明名解析会被拒绝。
- 重复 ID 被拒绝；替换绑定必须使用新注册表并重新装配。
- 注册表声明支持的能力；必需能力不在集合中时，在解析模型/工具之前拒绝。
- 注册绝不从配置加载代码、命令、路径、URL 或模块。

这是进程内原型协议。跨进程/服务绑定协议、动态版本协商与打包制品验证尚未实现。

## 能力预检

未来的机器可读清单应标识精确实现与制品版本、支持的配置与执行契约、支持字段、
绑定协议，以及能够实际执行的精确定义能力。源码 tag、成熟度标签或全局能力列表
都不足以替代这些信息。

能力声明应关联证据，不是安全自认证。可信宿主决定实际加载哪个制品及绑定；不能
信任不可信定义提供的 manifest 路径或可执行文件。

- 必需的增量 streaming 不能降级为完整 body 缓冲。
- 必需的并行执行不能降级为顺序批处理。
- 必需审批不能因 handler 不可用而消失。
- sandbox 接口不能替代必需的文件系统/网络隔离。
- 必需的取消、deadline、token 计量、重试/效果规则需有准确语义及测试，而非仅有
  相似字段名。
- 未知或不可用的必需能力必须在执行前拒绝。

初期可移植子集应排除上下文估算算法、自动恢复等尚无可比较语义的功能。不支持的
单元格仍为 unsupported，不能算作通过或推断为 fallback。

## 声明式扩展（提案）

定义可以声明可选的、由宿主注册的扩展，而无需在核心形状中加入任意键或可执行引用。
扩展是增量的：不能削弱 policy、扩大工具 scope、提高宿主上限或替换核心绑定。

```json
"extensions": [
  { "id": "middleware.pii-redaction.v1", "config": { "mode": "mask" } },
  { "id": "memory.vector.v1", "required": false, "config": { "storeRef": "primary" } }
]
```

- `extensions` 可选；省略即无扩展。
- 每项需要唯一 `id`，形式为 `<namespace>.<name>.v<major>`，例如
  `middleware.pii-redaction.v1`；顺序保留。
- `required` 可选，默认 `true`。
- `config` 可选，且必须是 JSON 对象；由宿主注册的扩展契约校验，核心 schema 不理解
  扩展私有字段。
- 可信宿主把 `id` 解析为版本化实现与校验器。配置永不提供类名、导入路径、URL、
  命令、脚本或代码。
- 未知的必需扩展在模型/工具效果前拒绝；未知的可选扩展跳过并记录
  `optional_extension_unsupported`，不产生部分效果。
- 重复或非法 ID、非对象 config、内联 secret 均拒绝。
- 扩展与绑定一起解析并冻结；后续注册或同名替换不能改变装配。
- 扩展不能增加工具、改变 scope 或改变授权。工具暴露仍只来自 `agent.tools` 与
  named/all-registered；授权仍来自 policy binding。
- 扩展诊断脱敏，不回显配置值、secret 或原生 cause。

这与 DeerFlow 式 `use:` 导入路径、middleware 类路径、插件代码和环境变量插值明确
不同：它们适合受信任的 Python 操作者，不适合由多种原生运行时消费的可移植定义。
我们借鉴分层，不借鉴可执行引用。

C0 不要求扩展。不支持任何扩展 profile 的加载器，遇到含必需扩展的定义必须拒绝，
不能忽略。

## MCP Server 声明（提案，host-bound）

定义可以声明可选的 `mcpServers`，由受信宿主解析实现，配置本身不提供命令、
URL、密钥或可执行引用：

```json
"mcpServers": [
  {
    "id": "calendar.calendar-read.v1",
    "transport": "host-bound",
    "required": true,
    "capabilities": ["tools.list", "tools.call"],
    "binding": "calendar.remote.v1"
  }
]
```

- `id` 为唯一、带版本稳定标识，形式 `<namespace>.<name>.v<major>`；`binding`
  为宿主注册的标识。
- 首版 proposal 仅允许 `host-bound` transport，不支持的类型拒绝。
- `required` 默认 `true`；必需 server 缺少或不匹配宿主 binding/能力时，在模型或
  工具效果前拒绝；可选 server 记录为跳过且零效果。
- server 能力为封闭枚举（首版 `tools.list`、`tools.call`、`tools.read`），必须由
  宿主 binding 提供。
- Go（`internal/portableconfig`）与 Python（`praxo.portable_config`）原型仅实现
  该 schema/semantics 与 binding 预检；shared fake-server 握手/list/call 契约测试、
  真实传输、取消/清理和其他实现支持仍未完成，不作承诺。

## 验证与诊断

| 阶段 | 职责与失败边界 |
| --- | --- |
| Parse | 解析有界输入，拒绝语法错误、重复键和不支持的编辑语法。 |
| Schema 与归一化 | 在不实例化服务的前提下验证字段、范围、显式治理意图和评审默认值。 |
| 实现解析 | 选择已安装的可信制品，校验精确配置/契约支持和必需能力。 |
| Binding | 解析声明的工厂与凭据引用，拒绝缺失或不兼容依赖。 |
| Assembly | 绑定执行目标、应用宿主可信上限、冻结有效配置，再返回可运行句柄。 |
| 运行入口与执行 | 复核运行时控制，保留最终授权、审批、取消和效果边界检查。 |

纯验证不得调用模型、执行工具、启动插件进程或探测外部 endpoint。若未来提供网络
及进程探测，必须是单独命名、显式开启且记录副作用的操作。

诊断应包含稳定阶段、经过评审的公共分类和安全字段位置。原生 cause 留在本地。
禁止通过解析消息推断稳定 code、用报告错误替换主错误，或输出凭据、provider
响应体、原始参数、租户数据。

配置诊断需有评审后的映射或独立版本化命名空间，不能静默重命名 SDK 已有身份，
例如将 `AGENT_ABORTED` 与 `AGENT_CANCELLED` 混为一谈；也不能未经协同兼容性
评审扩展冻结的 event/wire envelope。

## CLI 与嵌入式使用

以下仅为拟议命令形式，不是已实现命令：

```text
praxo config validate --file agent.json
praxo config check --file agent.json --implementation java
praxo run --config agent.json --implementation java
praxo run --config agent.json --implementation python
```

`validate` 表示纯验证；`check` 额外检查可信本地制品和绑定声明，但不激活它们；
`run` 解析并执行已安装的原生实现。validate/check 成功不得报告为运行时 conformance
或 provider 连通性验证。

嵌入式宿主使用相同解析/归一化规则，注入自己的绑定，不必启动 CLI 子进程。移动
和受限平台可以支持嵌入式加载，而不支持进程式运行时选择。

CLI 标志应保持少量：输入路径、实现选择、输出格式及明确评审的类型化覆盖。初期
不提议任意 `--set`、输入 shell 插值、凭据参数或自动安装软件包。stdout 输出机器
结果、stderr 输出诊断，退出码契约另行评审。

## 覆盖与信任

可信宿主制定上限，配置文件和 CLI 不能授予自身权限。在上限内，普通字段拟按
“评审默认值、显式文件值、获准的类型化 CLI 覆盖”确定优先级。环境访问仅限声明的
引用，不作为可暗中改变治理的隐式覆盖层。

权限集合与宿主 grant 取交集，数值限制不能超出宿主 ceiling，宿主必需 policy 不能
被无 policy 模式删除。任何覆盖都不能移除必需能力、审批义务或隔离。冲突应报错，
不能静默将部署转换成更弱配置。

有效配置诊断必须脱敏，并能说明字段来源。未来若引入归一化定义 hash，必须定义
canonicalization 并排除已解析 secret；hash 证明的是定义身份，而非模型可复现性
或制品可信性。

## 版本与验收

配置语法/版本、执行 `SPEC_VERSION`、SDK 包版本、绑定契约版本、launcher 协议
版本互相独立。支持组合必须有显式绑定与测试，不能使用全局 latest 回退。未知版本
拒绝，迁移必须显式且可检查。

本提案本身不修改 active wire 或现有向量组。未来实验 schema/fixture 在协同采用
获准前必须与 active runner inventory 隔离。既有构造器、异常类型和 legacy 行为
继续受[兼容性政策](../project/status/compatibility-policy.md)约束。

以下是拟议验收义务，不是 active spec 符号：

| ID | 必需证据 |
| --- | --- |
| PC-01 | 相同 JSON fixture 得到等价归一化结果，覆盖默认值和拒绝输入。 |
| PC-02 | 缺失 policy/scope 拒绝；显式 none 和独立退出都有正反测试。 |
| PC-03 | 后续注册、同名替换、原始 options 修改均不能扩大冻结装配。 |
| PC-04 | 缺失绑定、不兼容版本、必需能力缺口均在模型/工具效果前拒绝。 |
| PC-05 | 目标语言实际执行原生循环；fixture transcript 验证最终工具授权等价。 |
| PC-06 | 错误阶段、公共分类、字段位置、主错误优先级和隐私可比较。 |
| PC-07 | CLI 与嵌入式装配使用相同归一化语义，CLI 不能绕过宿主 ceiling。 |
| PC-08 | 隔离打包消费者在无 checkout 回退下复现 allow/deny 和实现切换。 |
| EXT-01 | 省略/无/必需/可选扩展用例；未知必需拒绝，未知可选记录且零效果。 |
| EXT-02 | 重复或非法 ID、非对象 config、内联 secret 在执行前拒绝。 |
| EXT-03 | 扩展不能扩大 scope、提高上限、替换 policy 或增加工具；后注册不改变冻结装配。 |
| EXT-04 | 扩展配置不加载代码、路径、URL、命令或 secret；诊断脱敏。 |

比较使用确定性模型与带计数的假工具，观察归一化治理、最终授权调用、效果次数和
分类结果，不要求 run ID、时间戳、偶然并发顺序或真实模型文本相同。SDK 与平台
证据必须分开，一个实现通过不能证明其他实现通过。

## 实现前待决策

1. 确认最小可移植功能子集及必需能力 ID。
2. 确认 schema dialect、配置版本规则、数值/默认值，以及仅 JSON 或附带 YAML。
3. 确认绑定身份、版本匹配、可信运行时发现与同名替换保护。
4. 确认错误阶段/code 映射、验证副作用边界、CLI 退出码与输出行为。
5. 选择命名消费者，在扩大支持声明或实施全语言矩阵前，至少比较两个原生实现。
6. 确认扩展 ID 语法、`required` 默认值、config 对象形状，以及 `extensions` 留在
   `praxo.config/v1` 还是需要新版本。

预期价值是跨部署选择复用受治理定义和可比较的集成测试。没有上述验收门槛，配置
只会用另一种格式重复 SDK 差异。

## 工作决策（2026-12-10）

- 首个原型消费者为 `catalog-read` 参考消费者，使用确定性 fake model/tool/policy，
  不构成产品采用声明。
- Go 原型采用内部结构解码加语义校验，不引入 JSON Schema 依赖；完整 schema 校验仍
  由 Python 参考承担。
- 原型不新增公开 `pkg/...` API；Go 实现位于内部包。
- 可信宿主绑定通过内部 `Binder` 接口按稳定标识解析；原型仅提供 reference binder，
  未知绑定或真实 provider 适配器会被拒绝。
- 首批比较为 Go 与 Python 针对共享 fixture 清单，并包含源码级参考消费者，对相同提案
  配置断言 named allow、policy 拒绝、后注册与 no-policy opt-in；Go/Python transcript
  对比在 Python 可用时随核心 Go 测试运行，否则跳过。已有 `validate`/`check` 及
  仅限内置绑定与 `reference` 适配器的 `run` 原型；真实 provider 适配器与宿主绑定
  会被拒绝，且它不是受支持的 CLI。打包消费者与 proposal-only 触发为下一门槛。

## 工作决策（2026-12-11）

- `cmd/praxo` 新增原型 `config validate` 与 `config check`；`run` 仍未实现。
  `check` 对未声明的必需扩展报告 unsupported；未知可选扩展跳过且不产生效果。
- `language/python/praxo/portable_config.py` 新增实验性 loader，采用相同
  parse/schema/semantics 规则和宿主 `Bindings` 协议；尚未进入稳定 Python API
  snapshot，也不是打包消费者。
- 扩展仍是提案：没有 SDK 发布它，也没有制品验收。

## 已定决策（2026-12-12）

- Go、Python、TypeScript 及 Nim/D/V/OCaml/Zig/C/C++/Objective-C/Swift/Delphi
  pilot 加载器在解析绑定前拒绝不支持的 `contractVersion`，使用原型默认
  `maxSteps=8`，并以该有效值与宿主上限比较。
- 配置解析拒绝超过 1 MiB 的输入和超过 64 层容器的嵌套。这些限制仅适用于上述
  原型加载器，不代表全部实现。
- Go 对已解码定义再次校验，并要求宿主显式允许无策略模式。绑定失败使用 `binding`
  阶段，且不回显原生 cause。Go、Python、TypeScript、Rust、C#、Java、Nim、D、V、
  OCaml、C、Zig、Objective-C、Swift、Delphi 提供可选 model-with-hints binding，
  接收 `baseUrl`、`apiKeyEnv`、`timeoutMs`；由宿主决定
  endpoint/凭据源映射，loader 不读取凭据值，也不把 hints 当作授权。Go、Python、
  TypeScript、Rust、C#、Java、C++、Nim、D、V、OCaml、C、Zig、Objective-C、Swift、
  Delphi 还提供可选 extension installer（`plan` → `install` →
  `activate`）；校验阶段不执行安装 I/O。Go 参考实现还可通过可选
  `ExtensionVerifier` 在 install 前验证 plan 的 digest/provenance；其他宿主需自行验证。
- 解析/校验与装配拆分为不同文件便于评审。Nim/D/V/OCaml/Zig/C/C++/Objective-C/Swift/Delphi
  pilot 使用共享 proposal fixture manifest，并增加“被拒定义不调用 model/tool
  binding”的测试；不改变公开 `pkg/...` API 或活动 wire 契约。
- `language/go/tests/portable-config/service` 提供 local-only 服务原型：用宿主 bindings 装配一份
  定义并暴露 `POST /run`。它拒绝非 loopback 地址，支持可选 Bearer 认证、运行超时、
  并发上限、本地 TLS 入口、原子 `Reload`、轮询 `WatchFile` 和按租户路由到独立
  Service；路由隔离不是进程/内存沙箱。没有文件系统事件热重载、证书管理或远程
  代码加载；不是受支持的服务。
- 这些仍是原型行为，不完成 registry 制品验收或生产服务托管。上述 installer pilot
  清单不证明全部预检、候选清理、多配置隔离或打包服务验收完成，需分别提供证据。

## 源码修复（2026-12-13） {#source-remediation-2026-12-13}

Go、Python、TypeScript、Java、C#、Rust、C、C++、Nim、D、V、OCaml、Objective-C、
Swift、Delphi、Ruby、PHP、Lua、Dart、Perl、Julia、R、Elixir、Erlang 及
MATLAB/Octave 共享模块现在先收集全部扩展、解析模型/工具/policy 绑定并构造原生装配，
再执行安装、激活或 resolver 回调。必需绑定缺失、后续必需扩展不支持或计划被拒时，
扩展效果为零；Go 还在任何安装前完成全部计划验证。安装器回调顺序从逐扩展
plan/install/activate 改为先完成全部 plan，再按声明顺序 install/activate；计划须无副作用。

Python、TypeScript 及开发期 Python 参考校验器拒绝扩展对象/数组中的数值溢出为无穷，
仍接受有限指数数值。可选的 `strict-numeric` fixture 档案独立记录这些用例；其他解析器
仍待复核，暂不能声称全语言验收完成。
Go 服务原型增加请求体读取截止时间，在占用运行名额前读取请求体，并在解析前拒绝超限
配置文件；参考校验器以及 Ruby、R、PHP、Lua、Perl、Erlang 的文件入口同样在解析或分配前限额读取。

install/activate/resolver 回调仍可能在前面回调已产生效果后失败。Go、Python、
所有带 installer 的实验加载器现提供可选失败清理钩子：按逆序清理已激活值，清理错误
不覆盖主诊断，最终清理仍由宿主负责。Go 装配报告还提供一次性 release 回调；本地服务
原型按代际引用计数，替换后在在途运行结束才释放旧装配。这是原型所有权，不是跨语言
生命周期契约。覆盖 Go、Python、TypeScript、Java、C#、Rust、
C、C++、Nim、D、V、OCaml、Zig、Swift、Objective-C 与 Delphi；Nim 运行时证据交由
CI，Swift 清理仅完成 typecheck，XCTest 仍受环境限制。尚未实现事务回滚，其他实现仍依赖宿主清理。本地验证覆盖 Go、Python、TypeScript、Java、C#、Rust、C、C++、
D、V、Delphi、Octave、Ruby、R、Julia、PHP、Lua、Dart、Perl、Elixir、Erlang、
Zig、OCaml 与 Objective-C。Zig 在补齐 agent 所需的 policy context 后测试通过；
OCaml 在设置 `OCAMLLIB` 指向现有 DkML bytecode 库后测试通过；Objective-C 将依赖
运行时行为的 `containsObject:` 能力检查改为显式字符串比较后测试通过。Swift 源码
使用组装 Windows SDK 完成 typecheck，但 XCTest 仍需 macOS 或可工作的 MSVC 链接环境。
Nim 编译成功，但本地环境在执行前移除了产物，运行时单元仍未验证。这些单元的证据
等级不同。修复不激活契约、不发布制品，也不启动延期到 1.0 之后的可配置服务/API/UI 工作。
