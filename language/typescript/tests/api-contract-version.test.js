const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const test = require("node:test");
const { sdkContractVersion } = require("../sdk-contract-version");

test("API metadata follows the SDK source rather than the global version", () => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "praxo-api-version-"));
  try {
    fs.mkdirSync(path.join(root, "src"));
    fs.mkdirSync(path.join(root, "spec"));
    fs.writeFileSync(path.join(root, "spec", "SPEC_VERSION"), "0.3.0");
    const source = path.join(root, "src", "index.ts");
    fs.writeFileSync(source, 'export const SPEC_VERSION = "0.2.0";');
    assert.equal(sdkContractVersion(root), "0.2.0");
    for (const declaration of [
      '// export const SPEC_VERSION = "0.2.0";',
      'const SPEC_VERSION = "0.2.0";',
      'export const SPEC_VERSION = process.env.VERSION;',
      'export const SPEC_VERSION = "0.2.0"; export const SPEC_VERSION = "0.3.0";',
    ]) {
      fs.writeFileSync(source, declaration);
      assert.throws(() => sdkContractVersion(root), /SPEC_VERSION/);
    }
  } finally {
    fs.rmSync(root, { recursive: true, force: true });
  }
});
