import * as c from "../correlation";
import { COR_SCENARIOS } from "./correlationCorScenariosB";
import type { Data } from "./correlationCorScenariosA";

export function deepEqual(left: unknown, right: unknown): boolean {
  if (Object.is(left, right)) return true;
  if (
    typeof left !== "object" ||
    typeof right !== "object" ||
    left === null ||
    right === null
  ) {
    return false;
  }
  if (Array.isArray(left) !== Array.isArray(right)) return false;
  if (Array.isArray(left) && Array.isArray(right)) {
    return (
      left.length === right.length &&
      left.every((item, index) => deepEqual(item, right[index]))
    );
  }
  const a = left as Record<string, unknown>;
  const b = right as Record<string, unknown>;
  const aKeys = Object.keys(a).filter((key) => a[key] !== undefined).sort();
  const bKeys = Object.keys(b).filter((key) => b[key] !== undefined).sort();
  if (aKeys.length !== bKeys.length) return false;
  return aKeys.every(
    (key, index) =>
      key === bKeys[index] && deepEqual(a[key], b[key])
  );
}

export function runCorFixture(
  fixture: Record<string, any>,
  source = "<cor>"
): number {
  if (!c.isRecord(fixture) || fixture.specVersion !== "0.5.0") {
    throw new Error(`${source}: invalid cor fixture`);
  }
  const cases = fixture.cases;
  if (!Array.isArray(cases) || !cases.length) {
    throw new Error(`${source}: cor cases must not be empty`);
  }
  const seen = new Set<string>();
  const validated: Array<[string, (data: Data) => Data, Data, Data]> = [];
  for (const item of cases) {
    if (!c.isRecord(item)) {
      throw new Error(`${source}: cor case must be an object`);
    }
    const caseId = item.id;
    if (
      typeof caseId !== "string" ||
      !caseId ||
      seen.has(caseId)
    ) {
      throw new Error(`${source}: duplicate or missing cor case id`);
    }
    seen.add(caseId);
    const scenario = COR_SCENARIOS[item.scenario as string];
    if (!scenario) {
      throw new Error(
        `${source}: unknown cor scenario ${JSON.stringify(item.scenario)}`
      );
    }
    if (!c.isRecord(item.expect)) {
      throw new Error(`${source}: cor case ${caseId} missing expect`);
    }
    validated.push([
      caseId,
      scenario,
      (item.input as Data) ?? {},
      item.expect as Data,
    ]);
  }
  for (const [caseId, scenario, data, expected] of validated) {
    const actual = scenario(data);
    if (!deepEqual(actual, expected)) {
      throw new Error(
        `${source}: cor case ${caseId} expected ${JSON.stringify(expected)}, got ${JSON.stringify(actual)}`
      );
    }
  }
  return cases.length;
}

