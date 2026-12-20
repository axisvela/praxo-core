# PRAXO-CORE v2 Migration

## Go Module Migration (2026-12-20) {#go-module-migration-2026-12-20}

The Go reference implementation now lives under `language/go/` in the
monorepo. Its module path moved from `github.com/axisvela/praxo-core/v2` to
`github.com/axisvela/praxo-core-go/v2`, and the Go module is published from
the `axisvela/praxo-core-go` repository.

Consumer steps:

1. Change the module requirement in `go.mod` to
   `github.com/axisvela/praxo-core-go/v2`.
2. Replace imports under `github.com/axisvela/praxo-core/v2/` with
   `github.com/axisvela/praxo-core-go/v2/`.
3. Replace adapter imports under `github.com/axisvela/praxo-core/adapters/<name>`
   with `github.com/axisvela/praxo-core-go/adapters/<name>`.
4. Run `go mod tidy`, `go test ./...`, and `go build ./...`.

Existing tags on the old module path remain available and immutable but receive
no further releases.

Independent tag namespaces after `2.20.0`:

- Root `vX.Y.Z` tags version the praxo-core common part (`VERSION`).
- Go source releases are tagged `go/vX.Y.Z` in the canonical monorepo.
- Go module publication tags remain unprefixed `vX.Y.Z` on
  `axisvela/praxo-core-go`.

The historical `v2.20.0` root tag remains immutable; future Go source releases
must not reuse root tags.

**Status:** v2 branch, 2026-10-18.

v2 changes the Go module path for semantic import versioning. The exported API,
capability packages, JSON tags, and wire contracts are unchanged from 1.7.0.

## Module Path

```go
require github.com/axisvela/praxo-core/v2 v2.0.0
```

All imports change from:

```go
"github.com/axisvela/praxo-core/pkg/agent"
```

to:

```go
"github.com/axisvela/praxo-core/v2/pkg/agent"
```

## Consumer Steps

1. Update `go.mod`:

   ```sh
   go get github.com/axisvela/praxo-core/v2@v2.0.0
   ```

2. Rewrite imports in source files:

   ```sh
   rg -l '"github.com/axisvela/praxo-core/' | xargs sed -i \
     's#"github.com/axisvela/praxo-core/#"github.com/axisvela/praxo-core/v2/#g'
   ```

   On PowerShell:

   ```powershell
   Get-ChildItem -Recurse -Filter *.go | ForEach-Object {
     $c = [System.IO.File]::ReadAllText($_.FullName)
     $n = $c.Replace('"github.com/axisvela/praxo-core/', '"github.com/axisvela/praxo-core/v2/')
     if ($n -ne $c) {
       [System.IO.File]::WriteAllText($_.FullName, $n, (New-Object System.Text.UTF8Encoding($false)))
     }
   }
   ```

3. Remove any v1 `replace` directive or point it at the v2 checkout.
4. Run `go mod tidy`, `go test ./...`, and `go build ./...`.

## Compatibility

- Root `agent.*` aliases remain, so capability types do not need to be imported
  from subpackages unless desired.
- v1 tags remain available for consumers that have not migrated.
- v2 does not remove `toolcall.ToolCall` governance metadata; that remains a
  product contract used by PRAXOVELA.

## Language Directory

Independent language implementations have moved from `sdk/` to `language/`.
Update checkout paths, scripts, and links accordingly; package names and Core
release tags such as `python/v0.2.0` are unchanged. Historical tags retain the
repository layout they had when published, including `sdk/` where applicable;
use `language/` when referring to the current checkout.

## Release Gate

Do not publish `v2.0.0` until PRAXOVELA/open and EE have a v2 branch that
passes their full test suites.

## Governed Defaults (prepared source)

Prepared source changes the default Go constructor. `agent.New` now requires a
Policy unless `AllowNoPolicy` is set, requires an explicit `ToolScope`, snapshots
`AllRegistered` names at assembly, and rejects directly constructed agents at run
entry.

Migration steps:

1. Provide a `policy.Hook`, or set `AllowNoPolicy: true` for model-only use.
2. Replace legacy `AllowedTools` with an explicit scope:
   - `&agent.ToolScope{Mode: agent.ToolScopeNamed, Names: ...}` for a subset;
   - `&agent.ToolScope{Mode: agent.ToolScopeNone}` for zero tools;
   - `&agent.ToolScope{Mode: agent.ToolScopeAllRegistered}` for all tools.
3. Do not combine legacy `AllowedTools` with `Scope`.
4. Replace directly constructed `agent.Agent` values with `agent.New` or
   `agent.NewLegacy`; `Run` rejects unvalidated values.
5. If the previous permissive defaults are intentionally required during
   migration, use `agent.NewLegacy`. It is a temporary escape hatch, not a target
   design.

This is a breaking default change. Pin a version before upgrading.
