const fs = require("node:fs");
const path = require("node:path");
const ts = require("typescript");

function sdkContractVersion(root) {
  const file = path.join(root, "src", "index.ts");
  const source = ts.createSourceFile(file, fs.readFileSync(file, "utf8"),
    ts.ScriptTarget.Latest, true);
  const values = [];
  for (const statement of source.statements) {
    if (!ts.isVariableStatement(statement) ||
        !statement.modifiers?.some((item) => item.kind === ts.SyntaxKind.ExportKeyword)) continue;
    for (const declaration of statement.declarationList.declarations) {
      if (ts.isIdentifier(declaration.name) && declaration.name.text === "SPEC_VERSION") {
        const value = declaration.initializer;
        if (!value || !ts.isStringLiteral(value)) {
          throw new Error("SDK SPEC_VERSION must be a string literal");
        }
        values.push(value.text);
      }
    }
  }
  if (values.length !== 1 || !/^\d+\.\d+\.\d+$/.test(values[0])) {
    throw new Error("SDK must declare exactly one SPEC_VERSION");
  }
  return values[0];
}

module.exports = { sdkContractVersion };
