# PRAXO-CORE OCaml 框架实现（中文）

[English README](README.md)

PRAXO-CORE（praxo-core、praxocore）是一个可嵌入、MIT 许可的 Agent 执行框架。本目录包含 OCaml 原生框架实现，提供 Agent 循环、工具调用、Policy、人工审批、checkpoint、事件、流式、进程插件宿主以及 `SPEC_VERSION` `0.4.0` 的公开治理入口。

## 概览

| 项目 | 值 |
| --- | --- |
| 包名 | `praxo-core` |
| 当前源码版本 | `__VERSION__` |
| 源码标签 | `ocaml/v__VERSION__` |
| 契约 | `SPEC_VERSION` `0.4.0` |
| 注册表 | 未发布到 opam；注册等待处理 |
| 许可证 | MIT |
| 文档 | [中文](https://axisvela.github.io/praxo-core/zh-CN/languages/ocaml/) / [English](https://axisvela.github.io/praxo-core/languages/ocaml/) |

## 安装与构建

需要 OCaml >= 4.14、Dune >= 3.0 以及匹配的 C 工具链：

```sh
dune build -p praxo-core
dune runtest -p praxo-core
opam install . --with-test
```

## 文档与示例

- [中文语言文档](https://axisvela.github.io/praxo-core/zh-CN/languages/ocaml/)
- [英文语言文档](https://axisvela.github.io/praxo-core/languages/ocaml/)
- [规范源码中的示例](__REPOSITORY__/tree/main/language/ocaml/examples)
- [场景教程](__REPOSITORY__/tree/main/language/ocaml/Tutorial)
- [参考应用](__REPOSITORY__/tree/main/language/ocaml/application)
- 共享契约：https://github.com/axisvela/praxo-core/tree/main/spec

## 边界与限制

Provider HTTP 传输由调用方提供，本包不内置 HTTP 客户端或凭据。参考应用源码不等于端到端应用组合验收；请按各 README 声明的范围和证据理解。PRAXO-CORE 不是托管模型、工作流引擎、身份提供商或安全控制器，不能据此推断 exactly-once 执行、完整沙箱隔离、生产安全认证、真实 Provider 行为或物理安全。源码标签不等于注册表发布。

## 规范源码与分发说明

- 规范源码：__REPOSITORY__/tree/main/language/ocaml
- 分发仓库：https://github.com/axisvela/praxo-core-ocaml
- 发布索引：https://axisvela.github.io/praxo-core/languages/registry-status/

本文件随规范源码同步到分发仓库；monorepo 是唯一规范真源。

MIT 许可证。
