# PRAXO-CORE V 框架实现（中文）

[English README](README.md)

PRAXO-CORE（praxo-core、praxocore）是一个可嵌入、MIT 许可的 Agent 执行框架，提供工具调用、Policy、人工审批、checkpoint、事件与流式等能力。本目录包含 `V` 原生框架实现；规范源码位于 [axisvela/praxo-core](https://github.com/axisvela/praxo-core)。

## 概览

| 项目 | 值 |
| --- | --- |
| 包名 | `axisvela.praxocore` |
| 当前源码版本 | `0.22.0` |
| 源码标签 | `v/v0.22.0` |
| 契约 | `SPEC_VERSION` `0.4.0` |
| 注册表 | VPM |
| 发布状态 | 已发布 `0.11.0`；published 0.11.0 on VPM; source tag v/v0.22.0 staged in metadata; split tag 0.21.0 on praxo-core-v; VPM 0.21.0 index pending |
| 许可证 | MIT |
| 文档 | [中文](https://axisvela.github.io/praxo-core/zh-CN/languages/v/) / [English](https://axisvela.github.io/praxo-core/languages/v/) |

## 安装与构建

注册表安装：`v install axisvela.praxocore`

源码或分发构建：`Source checkout: language/v (see README build instructions)`

完整安装、测试和示例命令见[中文语言文档](https://axisvela.github.io/praxo-core/zh-CN/languages/v/)以及同目录 `README.md`。

## 文档与示例

- [中文语言文档](https://axisvela.github.io/praxo-core/zh-CN/languages/v/)
- [英文语言文档](https://axisvela.github.io/praxo-core/languages/v/)
- [示例](examples)
- [场景教程](Tutorial)
- [参考应用](application)
- 共享契约：https://github.com/axisvela/praxo-core/tree/main/spec

## 边界与限制

参考应用源码不等于端到端应用组合验收；请按各 README 声明的范围和证据理解。PRAXO-CORE 不是托管模型、工作流引擎、身份提供商或安全控制器，不能据此推断 exactly-once 执行、完整沙箱隔离、生产安全认证、真实 Provider 行为或物理安全。源码标签不等于注册表发布，注册表版本与本文件版本以实际发布记录为准。

## 规范源码与分发说明

- 规范源码：https://github.com/axisvela/praxo-core/tree/main/language/v
- 分发仓库：https://github.com/axisvela/praxo-core-v
- 发布索引：https://axisvela.github.io/praxo-core/languages/registry-status/

本文件随规范源码同步到分发仓库；monorepo 是唯一规范真源。

MIT 许可证。
