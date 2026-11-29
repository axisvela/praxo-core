import * as fs from "node:fs";
import * as path from "node:path";

import { PolicyError } from "./errors";

export type PathAccess = "read" | "write" | "readwrite";

export interface Action {
  kind: string;
  sessionId: string;
  toolName?: string;
  arguments?: Record<string, unknown>;
}

export interface Decision {
  allowed: boolean;
  reason?: string;
}

export interface Hook {
  authorize(action: Action): Promise<Decision> | Decision;
}

export class FuncHook implements Hook {
  constructor(
    private readonly fn: (action: Action) => Promise<Decision> | Decision
  ) {}

  authorize(action: Action): Promise<Decision> | Decision {
    return this.fn(action);
  }
}

export interface PathGrant {
  root: string;
  access: PathAccess;
}

const ACCESS = new Set<string>(["read", "write", "readwrite"]);

export class PathChecker {
  private readonly grants: PathGrant[];

  constructor(grants: PathGrant[]) {
    this.grants = grants.map((grant) => {
      if (!grant.root) {
        throw new PolicyError("policy: path grant root is required");
      }
      if (!ACCESS.has(grant.access)) {
        throw new PolicyError(
          `policy: invalid grant access ${JSON.stringify(grant.access)}`
        );
      }
      return { root: resolvePath(grant.root), access: grant.access };
    });
  }

  check(target: string, need: PathAccess = "read"): Decision {
    if (!ACCESS.has(need)) {
      throw new PolicyError(
        `policy: invalid requested access ${JSON.stringify(need)}`
      );
    }
    if (!this.grants.length) {
      return { allowed: false, reason: "no allowed roots" };
    }
    const resolved = resolvePath(target);
    let matched = "";
    for (const grant of this.grants) {
      if (!within(grant.root, resolved)) continue;
      matched = grant.root;
      if (allows(grant.access, need)) {
        return { allowed: true, reason: `path within ${grant.root}` };
      }
    }
    if (matched) {
      return {
        allowed: false,
        reason: `path within ${matched} but the grant is insufficient`,
      };
    }
    return { allowed: false, reason: "path outside allowed roots" };
  }

  allowed(target: string, need: PathAccess = "read"): boolean {
    try {
      return this.check(target, need).allowed;
    } catch {
      return false;
    }
  }
}

const MAX_RESOLVE_STEPS = 256;

// resolvePath resolves a target the way the filesystem would: components are
// walked left to right, a symlink is followed before any later ".." is applied,
// and a missing leaf is kept as-is. Resolving ".." lexically first (path.resolve
// / path.normalize) would collapse "link/.." using the link's name rather than
// its target and let a path escape an allowed root.
function resolvePath(value: string): string {
  return resolveComponents(absoluteRaw(value), 0);
}

function absoluteRaw(value: string): string {
  if (path.isAbsolute(value)) {
    return value;
  }
  return process.cwd() + path.sep + value;
}

function resolveComponents(raw: string, steps: number): string {
  if (steps > MAX_RESOLVE_STEPS) {
    throw new PolicyError(`policy: resolve ${raw}: too many components`);
  }
  const { prefix, rest } = splitRoot(raw);
  const parts = rest.split(/[\\/]+/).filter((part) => part.length > 0);
  let resolved = prefix;
  for (let i = 0; i < parts.length; i += 1) {
    const part = parts[i];
    if (part === ".") {
      continue;
    }
    if (part === "..") {
      resolved = parentOf(resolved);
      continue;
    }
    const candidate = joinRaw(resolved, part);
    let stat: fs.Stats;
    try {
      stat = fs.lstatSync(candidate);
    } catch (error) {
      if ((error as NodeJS.ErrnoException).code === "ENOENT") {
        resolved = candidate;
        continue;
      }
      throw new PolicyError(`policy: resolve ${candidate}: ${String(error)}`);
    }
    if (stat.isSymbolicLink()) {
      const link = stripNamespace(fs.readlinkSync(candidate));
      const base = path.isAbsolute(link)
        ? link
        : joinRaw(parentOf(candidate), link);
      const tail = parts.slice(i + 1);
      const combined = tail.length > 0 ? joinRaw(base, tail.join("/")) : base;
      return resolveComponents(combined, steps + 1);
    }
    resolved = fs.realpathSync.native(candidate);
  }
  return resolved;
}

function splitRoot(raw: string): { prefix: string; rest: string } {
  if (process.platform === "win32") {
    const unc = /^[\\/]{2}([^\\/]+)[\\/]([^\\/]+)(.*)$/.exec(raw);
    if (unc) {
      return { prefix: `\\\\${unc[1]}\\${unc[2]}`, rest: unc[3] ?? "" };
    }
    if (/^[A-Za-z]:[\\/]/.test(raw)) {
      return { prefix: raw.slice(0, 3), rest: raw.slice(3) };
    }
  }
  if (raw.startsWith("/")) {
    return { prefix: "/", rest: raw.slice(1) };
  }
  return { prefix: "", rest: raw };
}

function parentOf(value: string): string {
  const { prefix, rest } = splitRoot(value);
  const parts = rest.split(/[\\/]+/).filter((part) => part.length > 0);
  if (parts.length === 0) {
    return prefix;
  }
  parts.pop();
  return parts.length === 0 ? prefix : joinRaw(prefix, parts.join("/"));
}

function joinRaw(dir: string, child: string): string {
  if (dir === "") {
    return child;
  }
  if (dir.endsWith("/") || dir.endsWith(path.sep)) {
    return dir + child;
  }
  return dir + path.sep + child;
}

function stripNamespace(value: string): string {
  if (process.platform !== "win32") {
    return value;
  }
  if (/^\\\\\?\\UNC\\/i.test(value)) {
    return "\\\\" + value.slice(8);
  }
  if (/^\\\\\?\\/.test(value)) {
    return value.slice(4);
  }
  return value;
}

function within(root: string, target: string): boolean {
  const normalize = (value: string): string =>
    process.platform === "win32" ? value.toLowerCase() : value;
  const rootValue = normalize(path.normalize(root));
  const targetValue = normalize(path.normalize(target));
  return (
    rootValue === targetValue ||
    targetValue.startsWith(rootValue + path.sep)
  );
}

function allows(grant: PathAccess, need: PathAccess): boolean {
  if (need === "read") return grant === "read" || grant === "readwrite";
  if (need === "write") return grant === "write" || grant === "readwrite";
  return grant === "readwrite";
}
