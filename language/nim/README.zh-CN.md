# PRAXO-CORE Nim 框架实现（中文）

[English README](README.md)

PRAXO-CORE（praxo-core、praxocore）是一个可嵌入、MIT 许可的 Agent 执行框架，提供工具调用、Policy、人工审批、checkpoint、事件与流式等能力。本目录包含 `Nim` 原生框架实现；规范源码位于 [axisvela/praxo-core](https://github.com/axisvela/praxo-core)。

## 概览

| 项目 | 值 |
| --- | --- |
| 包名 | `praxo_core` |
| 当前源码版本 | `0.23.0` |
| 源码标签 | `nim/v0.23.0` |
| 契约 | `SPEC_VERSION` `0.5.0` |
| 注册表 | Nimble/nim-lang packages (unverified) |
| 发布状态 | 未记录包注册表发布；source tag `nim/v0.23.0`；split repository 已打 `v0.22.0`；nimpkgs recrawl pending |
| 许可证 | MIT |
| 文档 | [中文](https://axisvela.github.io/praxo-core/zh-CN/languages/nim/) / [English](https://axisvela.github.io/praxo-core/languages/nim/) |

## 安装与构建

源码或分发构建：`Source checkout: language/nim (see README build instructions)`

Nim 2 包内项目通过 `language/nim/config.nims` 默认启用 `--mm:atomicArc`。包外应用（包括导入已安装 `praxo` 包并运行受治理委派 worker 的项目）必须自行传入 `--mm:atomicArc`：Nim 默认 ORC/ARC 的非原子引用计数不适合跨 worker 线程共享引用。本源码验证的编译器为 Nim 2.2.12。`closeDelegation04` 会取消排队任务、拒绝新启动、等待运行中的 worker 退出，并且可幂等调用。

完整安装、测试和示例命令见[中文语言文档](https://axisvela.github.io/praxo-core/zh-CN/languages/nim/)以及同目录 `README.md`。

## 文档与示例

- [中文语言文档](https://axisvela.github.io/praxo-core/zh-CN/languages/nim/)
- [英文语言文档](https://axisvela.github.io/praxo-core/languages/nim/)
- [示例](examples)
- [场景教程](Tutorial)
- [参考应用](application)
- 共享契约：https://github.com/axisvela/praxo-core/tree/main/spec

## 边界与限制

参考应用源码不等于端到端应用组合验收；请按各 README 声明的范围和证据理解。PRAXO-CORE 不是托管模型、工作流引擎、身份提供商或安全控制器，不能据此推断 exactly-once 执行、完整沙箱隔离、生产安全认证、真实 Provider 行为或物理安全。源码标签不等于注册表发布，注册表版本与本文件版本以实际发布记录为准。

## 规范源码与分发说明

- 规范源码：https://github.com/axisvela/praxo-core/tree/main/language/nim
- 分发仓库：https://github.com/axisvela/praxo-core-nim
- 发布索引：https://axisvela.github.io/praxo-core/languages/registry-status/

本文件随规范源码同步到分发仓库；monorepo 是唯一规范真源。

MIT 许可证。
