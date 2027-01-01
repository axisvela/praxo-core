# Swift Advanced Delegation

Governed `Contract04Delegation` parent/child delegation plus six governance
negative checks.

From `language/swift/` (or the repository root with `--package-path`):

```bash
swift run --package-path language/swift praxo-governance-example
```

Expected output:

```text
Swift advanced delegation governance: 6/6 passed
```

The checks cover child scope narrowing, parent/child policy composition, shared
sibling budgets, child-count and depth limits, cancellation before effects, and
final-argument reauthorization through `Contract04Delegation`. The legacy
ungoverned `SubagentManager` is removed.
