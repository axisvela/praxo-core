import * as fs from "node:fs";
import * as path from "node:path";

export function selectVectors(root: string, version: string): string {
  const spec = path.join(root, "spec");
  const catalog = JSON.parse(
    fs.readFileSync(path.join(spec, "contract-versions.json"), "utf8")
  );
  if (catalog?.schema !== 1) {
    throw new Error("unsupported contract catalog schema");
  }
  const versions = catalog.versions;
  if (!versions || typeof versions !== "object" || Array.isArray(versions)) {
    throw new Error("missing contract versions");
  }
  const active = fs.readFileSync(path.join(spec, "SPEC_VERSION"), "utf8").trim();
  const selected = Object.keys(versions).filter(
    (key) => versions[key]?.status === "active"
  );
  if (selected.length !== 1 || selected[0] !== active) {
    throw new Error("contract catalog does not match SPEC_VERSION");
  }
  const entry = versions[version];
  if (!entry || !["active", "supported"].includes(entry.status)) {
    throw new Error(`SDK contract ${JSON.stringify(version)} is not active or supported`);
  }
  if (typeof entry.vectors !== "string" || !entry.vectors) {
    throw new Error("missing contract vector directory");
  }
  const vectors = fs.realpathSync(path.resolve(spec, entry.vectors));
  const relative = path.relative(fs.realpathSync(spec), vectors);
  if (
    relative === ".." || relative.startsWith(`..${path.sep}`) ||
    path.isAbsolute(relative) || !fs.statSync(vectors).isDirectory()
  ) {
    throw new Error("invalid contract vector directory");
  }
  return vectors;
}
