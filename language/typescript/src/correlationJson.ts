import { invalid } from "./correlationProfile";

function normalize(value: unknown): unknown {
  if (value === null || typeof value !== "object") return value;
  if (Array.isArray(value)) return value.map(normalize);
  const record = value as Record<string, unknown>;
  const out: Record<string, unknown> = {};
  for (const key of Object.keys(record).sort()) {
    const item = record[key];
    if (item !== undefined) out[key] = normalize(item);
  }
  return out;
}

export function canonicalJson(value: unknown): string {
  return JSON.stringify(normalize(value));
}

export function byteLength(value: unknown): number {
  const text = typeof value === "string" ? value : canonicalJson(value);
  return Buffer.byteLength(text, "utf8");
}

export function hasControl(text: string): boolean {
  for (const char of text) {
    const code = char.charCodeAt(0);
    if (code < 32 || code === 127) return true;
  }
  return false;
}

export function parseStrictJson(text: string): unknown {
  let index = 0;
  const length = text.length;

  function fail(): never {
    throw invalid("invalid JSON");
  }

  function skipSpace(): void {
    while (index < length) {
      const code = text.charCodeAt(index);
      if (code === 32 || code === 9 || code === 10 || code === 13) {
        index += 1;
      } else {
        break;
      }
    }
  }

  function parseString(): string {
    if (text[index] !== '"') fail();
    index += 1;
    let out = "";
    while (index < length) {
      const char = text[index];
      index += 1;
      if (char === '"') return out;
      if (char === "\\") {
        if (index >= length) fail();
        const escape = text[index];
        index += 1;
        if (escape === '"' || escape === "\\" || escape === "/") {
          out += escape;
        } else if (escape === "b") out += "\b";
        else if (escape === "f") out += "\f";
        else if (escape === "n") out += "\n";
        else if (escape === "r") out += "\r";
        else if (escape === "t") out += "\t";
        else if (escape === "u") {
          const hex = text.slice(index, index + 4);
          if (!/^[0-9a-fA-F]{4}$/.test(hex)) fail();
          out += String.fromCharCode(parseInt(hex, 16));
          index += 4;
        } else {
          fail();
        }
      } else {
        const code = char.charCodeAt(0);
        if (code < 32) fail();
        out += char;
      }
    }
    fail();
  }

  function parseNumber(): number {
    const match = /^-?(?:0|[1-9]\d*)(?:\.\d+)?(?:[eE][+-]?\d+)?/.exec(
      text.slice(index)
    );
    if (!match) fail();
    index += match[0].length;
    const value = Number(match[0]);
    if (!Number.isFinite(value)) fail();
    return value;
  }

  function parseValue(): unknown {
    skipSpace();
    if (index >= length) fail();
    const char = text[index];
    if (char === '"') return parseString();
    if (char === "{") {
      index += 1;
      const out: Record<string, unknown> = {};
      skipSpace();
      if (text[index] === "}") {
        index += 1;
        return out;
      }
      while (true) {
        skipSpace();
        const key = parseString();
        if (Object.prototype.hasOwnProperty.call(out, key)) {
          fail();
        }
        skipSpace();
        if (text[index] !== ":") fail();
        index += 1;
        out[key] = parseValue();
        skipSpace();
        if (text[index] === "}") {
          index += 1;
          return out;
        }
        if (text[index] !== ",") fail();
        index += 1;
      }
    }
    if (char === "[") {
      index += 1;
      const out: unknown[] = [];
      skipSpace();
      if (text[index] === "]") {
        index += 1;
        return out;
      }
      while (true) {
        out.push(parseValue());
        skipSpace();
        if (text[index] === "]") {
          index += 1;
          return out;
        }
        if (text[index] !== ",") fail();
        index += 1;
      }
    }
    if (text.startsWith("true", index)) {
      index += 4;
      return true;
    }
    if (text.startsWith("false", index)) {
      index += 5;
      return false;
    }
    if (text.startsWith("null", index)) {
      index += 4;
      return null;
    }
    return parseNumber();
  }

  const result = parseValue();
  skipSpace();
  if (index !== length) fail();
  return result;
}
