# SDK 稳定性证据

**状态：** 公开证据摘要，2026-12-05。源码契约 `0.3.0` 已生效；下列打包证据覆盖已发布的 `0.2.0` 产物。
本页不发布新 SDK 版本，也不宣称 `0.3.0` 的发布验收。门槛定义见
[SDK 稳定性验收](../../contributing/sdk-stability.md)。

修订：`1ed0f3079c5374034ef9faf7719346b8f769ef7f`。该修订的全部 CI 工作流通过。
以下证据是仓库与打包产物证据，不是独立生产验证。

## 门槛状态

`pass` 表示在所述范围内有证据支持；`partial` 表示已有部分证据但仍缺明确条件；
`pending` 表示尚未作出验收决定。

| SDK | 01 契约 | 02 治理 | 03 错误 | 04 生命周期 | 05 API | 06 运行时 | 07 产物 | 08 交付 | 09 维护 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| Go | pending | partial | partial | partial | partial | partial | pending | partial | pass |
| Python | pending | partial | partial | partial | partial | partial | partial | partial | pass |
| TypeScript | pending | partial | partial | partial | partial | partial | partial | partial | pass |
| Rust | pending | partial | partial | partial | partial | partial | partial | partial | pass |
| C# | pending | partial | partial | partial | partial | partial | partial | partial | pass |
| Java | pending | partial | partial | partial | partial | partial | partial | partial | pass |

局部治理/生命周期测试、分类器与快照一致不等于完整门槛验收。原生原因/脱敏覆盖、
上一版本 API 兼容审查、候选源码最低运行时/平台证据仍需逐项关联。下方矩阵包含
已发布包消费者，不能自动作为候选源码运行时通过证据。

STAB-01 尚未激活新发布到规范的绑定。STAB-08 仍为 partial，因为已发布 Java jar
早于 LICENSE 修复，且尚未复核 registry 渲染页面。STAB-09 在组织级别通过：`MAINTAINERS.md` 将 AxisVela 指定为维护责任方，支持范围与迁移策略均已记录。

## STAB-06 运行时矩阵

以下 CI 系统在记录的修订上通过。

| SDK | 系统 | 运行时版本 | 状态 |
| --- | --- | --- | --- |
| Go | Ubuntu、Windows、macOS | Go 1.26.11 | pass |
| Python | Ubuntu、Windows、macOS | Python 3.11、3.12 | pass |
| TypeScript | Ubuntu、Windows、macOS | Node 20、22 | pass |
| Java | Ubuntu、Windows、macOS | Java 21；Ubuntu 另有 23 | pass |
| Rust | Ubuntu | stable | partial |
| C# | Ubuntu | .NET 8.0.x | partial |

Rust 与 C# 当前未在本仓库声明更广的 CI 运行时矩阵。

## STAB-07 打包消费者

以下本地候选产物在开发过程中构建，安装或解包到 checkout 之外，并从临时消费者运行。
每次运行覆盖：受治理构造、legacy 执行、缺 Policy 拒绝、named scope 下允许工具执行，
以及 deny 后工具不被调用。

| SDK | 产物 | SHA-256 |
| --- | --- | --- |
| C# | `Praxo.Core.0.14.0.nupkg` | `78AAC59D33025DF034A54C6948D8D1CBB515A38436DDC4009CDAFA62104B1DF1` |
| Python | `praxo_core-0.14.0-py3-none-any.whl` | `1914CF245F5F7051B128D0849C2E33DB1AE2B7D53E4F3E9B623A1768ADBC2565` |
| Java | `praxo-core-0.14.0.jar` | `C5F5454DA5379ED62A8150C2AA99FDCEBFEB1AE0DA0C9A3B70DEBD607166A4A1` |
| TypeScript | `axisvela-praxo-core-0.13.2.tgz` | `D0618F30B0DB8062347B783C843FE50F31B411660426F91B8B189F20E3F08EE8` |
| Rust | `praxo-core-0.14.1.crate` | `521B2663CB77A1DBCA3EF6E52633FC588422A4D3814EE5FCD8C2242E7D721788` |

并非每个产物都记录了构建 revision，不能将其哈希归属于上方 CI revision。这些产物
沿用现有版本标签，但不是同名同版本的已发布不可变包，不得覆盖已发布包。
Rust 使用解包后的 crate 作为 path 依赖，不是 registry 安装。Go、Java、Python 与
TypeScript 的已发布消费者任务在 CI 中通过。候选产物的首次运行与 registry 安装场景仍待完成。

## STAB-08 交付审计

六个 Core SDK 的版本字段、包内容、安装文档与许可证声明在本地一致。Go、Python、
TypeScript、Java、C# 与 Rust 产物包含许可证条款或等效包元数据，以及 README/registry
文档。Java jar 现已包含 `LICENSE`。

2026-12-05 registry 审计：

- Go proxy `v2.14.0`：标签 `v2.14.0`，origin `ce4c6db193d8931aaed238348e053ac8ada1b28b`。
- PyPI `0.14.0`：`License-Expression: MIT`；wheel SHA-256
  `7f90dc292b8fb51cb6c853501eaf562251fc718bfede47d2e5fa16dfa943a71c`。
  wheel 与 sdist 均带有 GitHub 工作流 `release-python.yml` 生成的 PEP 740 attestation，
  且 attested SHA-256 摘要与已发布文件一致。
- npm `0.13.2`：MIT，带 provenance attestation 与 integrity。
- crates.io `0.14.1`：MIT，checksum `ad3c81a8143dd6ccb2ade481f8062ad0c0414bbd4f41d22bb8a16584b0479dd6`，
  带 trusted-publishing 数据。
- NuGet `0.14.0`：MIT expression，README，仓库提交 `a8aa0de468288120279496fdf2ded6fbe09b94b5`。
- Maven Central `0.14.0`：MIT，标签 `java/v0.14.0`；已发布 jar 早于本地 `LICENSE` 打包修复。

该修订的标签、清单、发布说明、语言矩阵、支持页面、适配器状态与镜像同步检查均通过。
该门槛保持 partial，直到下一次发布包含 LICENSE 修复，并完成渲染页面复审。

## STAB-09 维护

- 支持范围：[语言实现支持](../../languages/support.md) 与
  [兼容性策略](../status/compatibility-policy.md)。
- 迁移策略：[执行契约演进](../../reference/contract-evolution.md)、
  [v2 迁移](../release/migration-v2.md) 与
  [受治理默认值迁移](../release/migration-governance.md)。
- 安全报告与范围：仓库根目录 `SECURITY.md`。
- 具名维护责任：仓库根目录 `MAINTAINERS.md` 指定 AxisVela。发布时可按 SDK 追加维护者。

## 限制

本页仅汇总证据，不承诺生产就绪、独立安全验证、registry 可用性，或与下一版规范的兼容性。
证据级别见[测试与证据分类](test-and-evidence-taxonomy.md)。
