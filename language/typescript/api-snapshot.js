const fs = require("node:fs");
const path = require("node:path");
const ts = require("typescript");
const { matches } = require("./api-compare");
const { sdkContractVersion } = require("./sdk-contract-version");

const root = __dirname;
const pkg = JSON.parse(
  fs.readFileSync(path.join(root, "package.json"), "utf8")
);
const specVersion = sdkContractVersion(root);

function snapshot(entry = "index.ts") {
  const config = ts.readConfigFile(
    path.join(root, "tsconfig.json"),
    ts.sys.readFile
  );
  const parsed = ts.parseJsonConfigFileContent(
    config.config,
    ts.sys,
    root
  );
  const program = ts.createProgram(
    [path.join(root, "src", entry)],
    { ...parsed.options, noEmit: true }
  );
  const checker = program.getTypeChecker();
  const source = program.getSourceFile(path.join(root, "src", entry));
  const symbol = checker.getSymbolAtLocation(source);
  const names = symbol
    ? checker
        .getExportsOfModule(symbol)
        .map((item) => item.getName())
        .filter((name) => name !== "default")
        .sort()
    : [];
  return [
    `# PRAXO-CORE TypeScript API ${pkg.version}`,
    `# SPEC_VERSION ${specVersion}`,
    "",
    ...names,
    "",
  ].join("\n");
}

const check = process.argv.includes("--check");
const candidate = process.argv.includes("--contract04");
const target = path.join(root, "api", candidate ? "contract04.txt" : `${pkg.version}.txt`);
const content = (candidate ? "# Unreleased contract04 surface; not a published release claim\n" : "")
  + snapshot(candidate ? "contract04.ts" : "index.ts");
if (check) {
  if (!fs.existsSync(target)) {
    console.error(`missing snapshot: ${target}`);
    process.exitCode = 1;
  } else if (!matches(fs.readFileSync(target, "utf8"), content)) {
    console.error(`snapshot is stale: ${target}`);
    process.exitCode = 1;
  } else {
    console.log(`snapshot is current: ${target}`);
  }
} else {
  fs.mkdirSync(path.dirname(target), { recursive: true });
  fs.writeFileSync(target, content);
  console.log(`wrote ${target}`);
}
