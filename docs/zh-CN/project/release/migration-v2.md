# PRAXO-CORE v2 迁移

## Go 模块迁移（2026-12-20） {#go-module-migration-2026-12-20}

Go 参考实现已移动到单仓库的 `language/go/` 目录。Go 模块路径从
`github.com/axisvela/praxo-core/v2` 迁移为
`github.com/axisvela/praxo-core-go/v2`，并由发布镜像仓库
`axisvela/praxo-core-go` 发布模块标签。

消费者迁移步骤：

1. 将 `go.mod` 中的模块改为 `github.com/axisvela/praxo-core-go/v2`。
2. 将所有 import 路径中的 `github.com/axisvela/praxo-core/v2/` 替换为
   `github.com/axisvela/praxo-core-go/v2/`。
3. 将 `github.com/axisvela/praxo-core/adapters/<name>` 替换为
   `github.com/axisvela/praxo-core-go/adapters/<name>`。
4. 运行 `go mod tidy`、`go test ./...` 和 `go build ./...`。

旧的 `github.com/axisvela/praxo-core/v2` 标签保持不变，但不再接收新版本。

`2.20.0` 之后的独立 tag 命名空间：

- 根 `vX.Y.Z` tag 表示 praxo-core 公共部分版本（`VERSION`）。
- Go 源码发布在规范单仓库中使用 `go/vX.Y.Z`。
- Go 模块发布在 `axisvela/praxo-core-go` 上继续使用无前缀 `vX.Y.Z`。

历史 `v2.20.0` 根 tag 保持不变；后续 Go 源码发布不得复用根 tag。

**状态：** v2 分支，2026-10-18。

v2 为语义导入版本控制更改了 Go 模块路径。导出的 API、能力包、JSON 标签和
线格式契约与 1.7.0 保持不变。

## 模块路径

```go
require github.com/axisvela/praxo-core/v2 v2.0.0
```

所有导入从：

```go
"github.com/axisvela/praxo-core/pkg/agent"
```

改为：

```go
"github.com/axisvela/praxo-core/v2/pkg/agent"
```

## 使用方步骤

1. 更新 `go.mod`：

   ```sh
   go get github.com/axisvela/praxo-core/v2@v2.0.0
   ```

2. 重写源文件中的导入：

   ```sh
   rg -l '"github.com/axisvela/praxo-core/' | xargs sed -i \
     's#"github.com/axisvela/praxo-core/#"github.com/axisvela/praxo-core/v2/#g'
   ```

   在 PowerShell 上：

   ```powershell
   Get-ChildItem -Recurse -Filter *.go | ForEach-Object {
     $c = [System.IO.File]::ReadAllText($_.FullName)
     $n = $c.Replace('"github.com/axisvela/praxo-core/', '"github.com/axisvela/praxo-core/v2/')
     if ($n -ne $c) {
       [System.IO.File]::WriteAllText($_.FullName, $n, (New-Object System.Text.UTF8Encoding($false)))
     }
   }
   ```

3. 移除任何 v1 `replace` 指令，或将其指向 v2 检出目录。
4. 运行 `go mod tidy`、`go test ./...` 和 `go build ./...`。

## 兼容性

- 根 `agent.*` 别名保留，因此除非需要，能力类型无需从子包导入。
- 尚未迁移的使用方仍可使用 v1 标签。
- v2 不会移除 `toolcall.ToolCall` 治理元数据；它仍是 PRAXOVELA 使用的产品
  契约。

## 发布门禁

在 PRAXOVELA/open 和 EE 拥有通过完整测试套件的 v2 分支之前，不要发布
`v2.0.0`。

## 受治理默认值（预备源码）

预备源码改变了 Go 默认构造器。`agent.New` 现在在未设置 `AllowNoPolicy` 时要求
Policy，要求显式 `ToolScope`，组装时快照 `AllRegistered`，并在运行入口拒绝直接
构造的 Agent。

迁移步骤：

1. 提供 `policy.Hook`，或对纯模型运行设置 `AllowNoPolicy: true`。
2. 用显式 scope 替换旧 `AllowedTools`：
   - 子集：`&agent.ToolScope{Mode: agent.ToolScopeNamed, Names: ...}`；
   - 零工具：`&agent.ToolScope{Mode: agent.ToolScopeNone}`；
   - 全部：`&agent.ToolScope{Mode: agent.ToolScopeAllRegistered}`。
3. 不要同时使用旧 `AllowedTools` 与 `Scope`。
4. 把直接构造的 `agent.Agent` 改为 `agent.New` 或 `agent.NewLegacy`；`Run` 会拒绝
   未校验的值。
5. 迁移期若确实需要旧的宽松默认，使用 `agent.NewLegacy`。它是临时逃生口，不是目标设计。

这是破坏性默认变更；升级前请固定版本。
