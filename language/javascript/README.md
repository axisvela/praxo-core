# JavaScript Sample

JavaScript consumes the TypeScript Core build. This is a sample, not an
independent contract implementation. Sample source version `0.9.0` is bound to
`SPEC_VERSION` `0.4.0` and `typescript/v0.27.0`; no separate package is
published.

- Host Core: [TypeScript repository](https://github.com/axisvela/praxo-core-typescript) · [TypeScript documentation](https://axisvela.github.io/praxo-core/languages/typescript/) · package `@axisvela/praxo-core`
- Sample mirror: [axisvela/praxo-core-javascript](https://github.com/axisvela/praxo-core-javascript) (tutorials, examples, and reference applications)
- [`examples/`](examples/): runnable sample and README.

## Governance

JavaScript has no independent governance assembly. `Agent`, `AgentOptions`, tool
scope, and policy enforcement are the TypeScript Core types, so GOV-01 through
GOV-05 are inherited unchanged; a JavaScript consumer cannot drop or widen those
checks without changing the TypeScript Core. The support-chatbot application
passes `policy`, `allowedTools`, `requirePolicy`, and `requireToolScope`
directly to the TypeScript `Agent` without remapping or relaxing them. Its
`legacy: true` setting is the TypeScript Core's documented migration escape
(`docs/project/release/migration-governance.md`), not a JavaScript override; the
minimal `examples/sample.mjs` uses explicit governed options with a policy and named tool scope, and verifies allow and deny paths.

## Reference Applications

| Application | Scope |
| --- | --- |
| [support-chatbot](application/support-chatbot) | JavaScript support chatbot; review-only with fixed fixtures and zero effectful actions. |
