const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const test = require("node:test");
const { runAll } = require("../dist/conformance/run");
const { selectVectors } = require("../dist/conformance/contract");
const { SPEC_VERSION } = require("../dist/index");
const source = path.resolve(__dirname, "../../..");

test("old SDK contract survives a newer active version", async () => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "praxo-contract-"));
  try {
    const spec = path.join(root, "spec");
    fs.cpSync(path.join(source, "spec", "vectors-0.2.0"), path.join(spec, "vectors"), {
      recursive: true,
    });
    fs.cpSync(selectVectors(source, SPEC_VERSION), path.join(spec, "new-vectors"), {
      recursive: true,
    });
    fs.writeFileSync(path.join(spec, "SPEC_VERSION"), SPEC_VERSION);
    fs.writeFileSync(path.join(spec, "contract-versions.json"), JSON.stringify({
      schema: 1,
      versions: {
        "0.2.0": { status: "supported", vectors: "vectors" },
        [SPEC_VERSION]: { status: "active", vectors: "new-vectors" },
      },
    }));
    assert.deepEqual(await runAll(root, "0.2.0"), []);
    assert.deepEqual(await runAll(root), []);
    const fixture = path.join(spec, "new-vectors", "toolcall.json");
    const original = JSON.parse(fs.readFileSync(fixture, "utf8"));
    for (const [name, mutate] of Object.entries({
      version: (data) => { data.specVersion = "9.0.0"; },
      unknown: (data) => { data.group = "unknown"; },
      empty: (data) => { data.vectors = []; },
      duplicate: (data) => { data.vectors.push(data.vectors[0]); },
    })) {
      const data = structuredClone(original);
      mutate(data);
      fs.writeFileSync(fixture, JSON.stringify(data));
      assert.ok((await runAll(root)).length, name);
    }
    fs.unlinkSync(fixture);
    assert.ok((await runAll(root)).some(
      (failure) => failure.detail === "missing required vector group"
    ));
  } finally {
    fs.rmSync(root, { recursive: true, force: true });
  }
});

test("missing, unknown, proposed and escaping SDK contracts fail closed", async () => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "praxo-contract-"));
  try {
    assert.ok((await runAll(root)).length);
    const spec = path.join(root, "spec");
    fs.mkdirSync(spec);
    fs.writeFileSync(path.join(spec, "SPEC_VERSION"), "0.3.0");
    for (const entry of [
      undefined,
      { status: "proposed" },
      { status: "supported", vectors: "../outside" },
      { status: "supported", vectors: "" },
    ]) {
      fs.mkdirSync(path.join(root, "outside"), { recursive: true });
      fs.writeFileSync(path.join(spec, "contract-versions.json"), JSON.stringify({
        schema: 1,
        versions: {
          "0.3.0": { status: "active", vectors: "new-vectors" },
          "0.2.0": entry,
        },
      }));
      const failures = await runAll(root, "0.2.0");
      assert.equal(failures.length, 1);
      assert.equal(failures[0].group, "contract");
    }
  } finally {
    fs.rmSync(root, { recursive: true, force: true });
  }
});
