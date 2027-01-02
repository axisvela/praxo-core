# 各语言独立仓库

PRAXO-CORE 是多语言框架。Go 是参考实现；其他语言有独立发布包和独立仓库，
避免语言发现依赖在 Go 导向的 monorepo 中查找子目录。

规范源码、spec 与发布流程仍位于
[`axisvela/praxo-core`](https://github.com/axisvela/praxo-core)。独立仓库可能是
发布源，也可能是发现镜像；消费者实际安装的版本仍以 registry 为准。

## 已实现语言

| 语言 | 仓库 | 角色 |
| --- | --- | --- |
| Go | [axisvela/praxo-core-go](https://github.com/axisvela/praxo-core-go) | 根目录 Go 模块、`language/go` 与 `spec/` 的发现镜像；规范模块路径不变 |
| Python | [axisvela/praxo-core-python](https://github.com/axisvela/praxo-core-python) | `language/python` 的发现镜像；包含 `spec/` |
| TypeScript | [axisvela/praxo-core-typescript](https://github.com/axisvela/praxo-core-typescript) | `language/typescript` 的发现镜像；包含 `spec/` |
| Java | [axisvela/praxo-core-java](https://github.com/axisvela/praxo-core-java) | `language/java` 的发现镜像；包含 `spec/`，并在匹配的发布存在时镜像已封存的 JAR 发布资产 |
| Rust | [axisvela/praxo-core-rust](https://github.com/axisvela/praxo-core-rust) | `language/rust` 的发现镜像；包含 `spec/` |
| C# / .NET | [axisvela/praxo-core-csharp](https://github.com/axisvela/praxo-core-csharp) | `language/csharp` 的发现镜像；包含 `spec/` |
| R | [axisvela/praxo-core-r](https://github.com/axisvela/praxo-core-r) | `language/r` 的发现镜像；包含 `spec/` |
| Elixir | [axisvela/praxo-core-elixir](https://github.com/axisvela/praxo-core-elixir) | `language/elixir` 的发现镜像；包含 `spec/` |
| Ruby | [axisvela/praxo-core-ruby](https://github.com/axisvela/praxo-core-ruby) | RubyGems 发布源 |
| PHP | [axisvela/praxo-core-php](https://github.com/axisvela/praxo-core-php) | Packagist 发布源 |
| Lua | [axisvela/praxo-core-lua](https://github.com/axisvela/praxo-core-lua) | 独立 Lua 仓库 |
| Swift | [axisvela/praxo-core-swift](https://github.com/axisvela/praxo-core-swift) | Swift Package Index 源 |
| Julia | [axisvela/PraxoCore.jl](https://github.com/axisvela/PraxoCore.jl) | Julia General Registry 镜像 |
| V | [axisvela/praxo-core-v](https://github.com/axisvela/praxo-core-v) | V 独立仓库 |
| OCaml | [axisvela/praxo-core-ocaml](https://github.com/axisvela/praxo-core-ocaml) | OCaml 独立仓库 |
| Nim | [axisvela/praxo-core-nim](https://github.com/axisvela/praxo-core-nim) | Nim 独立仓库 |
| D | [axisvela/praxo-core-d](https://github.com/axisvela/praxo-core-d) | DUB 发布源 |
| Erlang | [axisvela/praxo-core-erlang](https://github.com/axisvela/praxo-core-erlang) | `language/erlang` 的发现镜像；包含 `spec/` |
| Perl | [axisvela/praxo-core-perl](https://github.com/axisvela/praxo-core-perl) | `language/perl` 的发现镜像；包含 `spec/` |
| Haskell | [axisvela/praxo-core-haskell](https://github.com/axisvela/praxo-core-haskell) | `language/haskell` 的发现镜像；包含 `spec/` |
| Dart | [axisvela/praxo-core-dart](https://github.com/axisvela/praxo-core-dart) | `language/dart` 的发现镜像；包含 `spec/` |
| Zig | [axisvela/praxo-core-zig](https://github.com/axisvela/praxo-core-zig) | `language/zig` 的发现镜像；包含 `spec/` |
| C | [axisvela/praxo-core-c](https://github.com/axisvela/praxo-core-c) | `language/c` 的发现镜像；包含 `spec/` |
| C++ | [axisvela/praxo-core-cpp](https://github.com/axisvela/praxo-core-cpp) | `language/cpp` 的发现镜像；包含 `spec/` |
| Fortran | [axisvela/praxo-core-fortran](https://github.com/axisvela/praxo-core-fortran) | `language/fortran` 的发现镜像；包含 `spec/` |
| COBOL | [axisvela/praxo-core-cobol](https://github.com/axisvela/praxo-core-cobol) | `language/cobol` 的发现镜像；包含 `spec/` |
| PowerShell | [axisvela/praxo-core-powershell](https://github.com/axisvela/praxo-core-powershell) | `language/powershell` 的发现镜像；包含 `spec/` |
| MATLAB | [axisvela/praxo-core-matlab](https://github.com/axisvela/praxo-core-matlab) | `language/matlab` 的发现镜像，含共享 MATLAB/Octave core |
| GNU Octave | [axisvela/praxo-core-octave](https://github.com/axisvela/praxo-core-octave) | `language/octave` 的发现镜像，含共享 MATLAB/Octave core |
| Delphi / Free Pascal | [axisvela/praxo-core-delphi](https://github.com/axisvela/praxo-core-delphi) | `language/delphi` 的发现镜像；包含 `spec/` |
| Objective-C | [axisvela/praxo-core-objc](https://github.com/axisvela/praxo-core-objc) | `language/objc` 的发现镜像；包含 `spec/` |

## 示例与教程镜像

仅示例语言仍然是宿主 Core 之上的示例，不是独立 Core 实现或独立包。它们的专用镜像
收集教程、示例与参考应用，并链接到宿主 Framework Implementation 仓库与文档：

| 语言 | 仓库 | 宿主 Core | 范围 |
| --- | --- | --- | --- |
| JavaScript | [axisvela/praxo-core-javascript](https://github.com/axisvela/praxo-core-javascript) | [TypeScript](https://github.com/axisvela/praxo-core-typescript) | `language/javascript` 教程、示例与参考应用；无独立包 |
| Kotlin | [axisvela/praxo-core-kotlin](https://github.com/axisvela/praxo-core-kotlin) | [Java](https://github.com/axisvela/praxo-core-java) | `language/kotlin` 教程、示例与参考应用；无独立包 |
| Clojure | [axisvela/praxo-core-clojure](https://github.com/axisvela/praxo-core-clojure) | [Java](https://github.com/axisvela/praxo-core-java) | `language/clojure` 教程、示例与参考应用；无独立包 |
| Groovy | [axisvela/praxo-core-groovy](https://github.com/axisvela/praxo-core-groovy) | [Java](https://github.com/axisvela/praxo-core-java) | `language/groovy` 教程与示例；无独立包 |
| Scala | [axisvela/praxo-core-scala](https://github.com/axisvela/praxo-core-scala) | [Java](https://github.com/axisvela/praxo-core-java) | `language/scala` 教程、示例与参考应用；无独立包 |

每个示例镜像都有一个仅用于标签绑定的镜像 tag（JavaScript 为 `v0.9.0`；Kotlin、Clojure、
Groovy、Scala 为 `v0.11.0`），绑定到规范示例源码 tag 与同步的 monorepo 提交；这些 tag
不发布包或 registry 版本。以 Java 为宿主的示例镜像记录 Java Core 的 Maven Central 坐标（`0.29.0` 已发布）；
构建的 GitHub Release JAR 仅记录为可选本地 JAR 备选，不是等待 Central 追上的必需备用方式。

Go 保持仓库根目录，因为其模块路径为 `github.com/axisvela/praxo-core-go/v2`。
发现镜像复制根模块与 `language/go/`，包括示例、教程和应用源码。
`bindings/` 下的 bridge 仍留在 monorepo。

## 自动刷新

`.github/workflows/language-mirrors.yml` 在 `main` 上的复制源码或 README 输入变更时
重建 27 个镜像：22 个 Core/发布镜像和 5 个示例/教程镜像。输入包括 `language/`、`spec/`、`LICENSE`、根目录 Go 源码目录
（`pkg/`、`adapters/`、`cmd/`、`internal/`、`api/`、`benchmarks/`、`tests/`）、
Go 模块与版本文件、复制的根文档、`docs/languages/go/index.md`、镜像生成器和测试。
涉及这些输入的 pull request 会运行测试与本地 dry-run。它需要 `PRAXO_MIRROR_TOKEN` secret，
并具备镜像仓库的推送权限。手动 `workflow_dispatch` 选择 `mode=check` 可只报告漂移、
不推送。未配置 secret 时，同步 job 输出 warning 并跳过推送。

九个发布源仓库（Ruby、PHP、Lua、Swift、Julia、V、OCaml、Nim、D）刻意排除，因为它们
有自己的发布布局与流程；应通过其发布流程更新，不能用镜像布局覆盖。

仅示例实现（Kotlin、Scala、Groovy、Clojure、VB.NET、F#、JavaScript 与 OpenCL）
留在 monorepo，作为宿主 Core 的示例。JavaScript、Kotlin、Clojure、Groovy 与 Scala
另有教程、示例与参考应用的示例发现镜像；它们不是独立 Core 实现或包，除非升级为
独立版本化的 Core，否则不需要独立 Core 仓库。VB.NET、F# 与 OpenCL 仍仅保留在 monorepo。

## 为什么镜像包含 `spec/`

Core 或发布镜像保留规范的 `language/<language>` 目录与共享 `spec/` 向量，使测试和
一致性 runner 可用。示例/教程镜像保留 `language/<language>` 示例树、例子、参考应用与
宿主链接，但有意不包含 `spec/`，也不复制宿主 Core 源码。两者都不替代 monorepo 发布
流程。镜像会从规范源码刷新；若镜像滞后，以 monorepo 与 registry 版本为准。不要从仓库
存在推断 registry 可用性、一致性通过或生产就绪。

镜像的 `main` 分支跟踪当前规范源码，不是发布快照。镜像 README 中的源码标签指向
`axisvela/praxo-core`，不代表镜像中一定存在同名标签。刷新分支不会发布标签或 registry 包。
应用目录包含参考应用源码；请查看各 README 的实现范围与验证状态，不要假设所有应用均已完成。

## 新增或更新仓库

1. 规范源码继续位于 monorepo 的 `language/<language>`，Go 则位于根目录。
2. Core/发布镜像包含该源码，并加入 `spec/`、`LICENSE` 与语言专用 README；示例镜像只复制示例树、`LICENSE`、README 与宿主链接，不包含 `spec/` 或宿主 Core 源码。
3. 复用语言 README 的 registry、安装与范围说明，并链接回规范源码与文档。
4. 在镜像中运行该语言的 conformance 与测试后再公开。
5. 仓库启用后，更新本页与对应语言的 `REGISTRY.md` 或 `llms.txt`。
