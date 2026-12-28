# PRAXO-CORE JavaScript Sample

JavaScript consumes the TypeScript Core; it is a sample, not a second contract
implementation. The TypeScript package compiles to CommonJS and works from Node
20+.

## Build and run

```bash
cd language/typescript
npm ci
npm run build
cd ../..
node language/javascript/examples/sample.mjs
```

## Usage

```js
import { createRequire } from "node:module";
const require = createRequire(import.meta.url);
const praxo = require("../../typescript/dist/index.js");

const model = {
  async generate() {
    return { message: { role: "assistant", content: "hello" } };
  },
};

const agent = new praxo.Agent({ model, policy, scope: { mode: "named", names: ["echo"] }, tools, maxSteps: 4 });
const result = await agent.run({ id: "demo", messages: [] }, "hello");
console.log(result.output);
```

Tools, middleware, memory, checkpoints, policy, and streaming are the same
TypeScript APIs; do not create a separate JavaScript core.

## Representative Chain and Governance

JavaScript uses the TypeScript implementation directly. Run the host language
examples instead of creating a separate JavaScript chain:

- [TypeScript representative chain](../../typescript/examples/representative-chain/README.md)
- [TypeScript advanced delegation](../../typescript/examples/advanced-delegation/README.md)

## Release

Sample source version `0.9.0`, bound to `SPEC_VERSION` `0.4.0` and
`typescript/v0.28.0`. No separate package; JavaScript ships with the TypeScript Core.
