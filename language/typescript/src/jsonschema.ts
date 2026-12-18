export interface Schema {
  type?: string;
  properties?: Record<string, Schema>;
  required?: string[];
  items?: Schema;
  enum?: unknown[];
  minLength?: number;
  maxLength?: number;
  minimum?: number;
  maximum?: number;
  pattern?: string;
  description?: string;
}

export interface ValidationError {
  path: string;
  message: string;
}

export function fromJson(raw: string): Schema {
  return JSON.parse(raw) as Schema;
}

export function validate(
  schema: Schema | Record<string, unknown>,
  data: unknown
): ValidationError[] {
  const errors: ValidationError[] = [];
  visit(schema as Schema, data, "$", errors);
  return errors;
}

function visit(
  schema: Schema,
  data: unknown,
  path: string,
  errors: ValidationError[]
): void {
  if (data === null || data === undefined) {
    if (schema.type) {
      errors.push({
        path,
        message: `expected ${schema.type}, got null`,
      });
    } else {
      checkEnum(schema, data, path, errors);
    }
    return;
  }

  if (schema.type === "object") {
    if (!isObject(data)) {
      errors.push({ path, message: "expected object" });
      return;
    }
    for (const name of schema.required ?? []) {
      if (!(name in data)) {
        errors.push({
          path: `${path}.${name}`,
          message: "required field missing",
        });
      }
    }
    for (const [key, child] of Object.entries(schema.properties ?? {})) {
      if (key in data) visit(child, data[key], `${path}.${key}`, errors);
    }
    checkEnum(schema, data, path, errors);
    return;
  }

  if (schema.type === "array") {
    if (!Array.isArray(data)) {
      errors.push({ path, message: "expected array" });
      return;
    }
    if (schema.items) {
      data.forEach((item, index) => {
        visit(schema.items as Schema, item, `${path}[${index}]`, errors);
      });
    }
    checkEnum(schema, data, path, errors);
    return;
  }

  if (schema.type === "string") {
    if (typeof data !== "string") {
      errors.push({ path, message: "expected string" });
      return;
    }
    const length = Array.from(data).length;
    const min = schema.minLength ?? 0;
    const max = schema.maxLength ?? 0;
    if (min > 0 && length < min) {
      errors.push({
        path,
        message: `min length ${min}, got ${length}`,
      });
    }
    if (max > 0 && length > max) {
      errors.push({
        path,
        message: `max length ${max}, got ${length}`,
      });
    }
    if (schema.pattern) {
      try {
        if (!compilePortablePattern(schema.pattern).test(data)) {
          errors.push({
            path,
            message: `pattern '${schema.pattern}' not matched`,
          });
        }
      } catch (error) {
        errors.push({
          path,
          message: `invalid pattern '${schema.pattern}': ${String(error)}`,
        });
      }
    }
    checkEnum(schema, data, path, errors);
    return;
  }

  if (schema.type === "number" || schema.type === "integer") {
    if (typeof data !== "number" || Number.isNaN(data)) {
      errors.push({ path, message: "expected number" });
      return;
    }
    if (schema.type === "integer" && !Number.isInteger(data)) {
      errors.push({ path, message: `expected integer, got ${data}` });
      return;
    }
    checkEnum(schema, data, path, errors);
    const min = schema.minimum ?? 0;
    const max = schema.maximum ?? 0;
    if (min !== 0 && data < min) {
      errors.push({
        path,
        message: `value ${data} below minimum ${min}`,
      });
    }
    if (max !== 0 && data > max) {
      errors.push({
        path,
        message: `value ${data} above maximum ${max}`,
      });
    }
    return;
  }

  if (schema.type === "boolean") {
    if (typeof data !== "boolean") {
      errors.push({ path, message: "expected boolean" });
      return;
    }
    checkEnum(schema, data, path, errors);
    return;
  }

  if (!schema.type) {
    checkEnum(schema, data, path, errors);
  }
}

function checkEnum(
  schema: Schema,
  data: unknown,
  path: string,
  errors: ValidationError[]
): void {
  if (
    schema.enum?.length &&
    !schema.enum.some((item) => jsonValueEqual(item, data))
  ) {
    errors.push({
      path,
      message: `value not in enum: ${JSON.stringify(schema.enum)}`,
    });
  }
}

function jsonValueEqual(left: unknown, right: unknown): boolean {
  if (left === right) return true;
  if (left === null || right === null) return false;
  if (Array.isArray(left) || Array.isArray(right)) {
    if (!Array.isArray(left) || !Array.isArray(right)) return false;
    return (
      left.length === right.length &&
      left.every((item, index) => jsonValueEqual(item, right[index]))
    );
  }
  if (typeof left === "object" && typeof right === "object") {
    const leftRecord = left as Record<string, unknown>;
    const rightRecord = right as Record<string, unknown>;
    const keys = Object.keys(leftRecord);
    return (
      keys.length === Object.keys(rightRecord).length &&
      keys.every(
        (key) =>
          Object.prototype.hasOwnProperty.call(rightRecord, key) &&
          jsonValueEqual(leftRecord[key], rightRecord[key])
      )
    );
  }
  return false;
}

function isObject(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

const MAX_REPEAT = 1000;
const CLASS_PUNCTUATION = new Set(["]", "\\", "^", "-"]);
const OUTSIDE_PUNCTUATION = new Set([
  ".",
  "[",
  "]",
  "{",
  "}",
  "(",
  ")",
  "*",
  "+",
  "?",
  "^",
  "$",
  "|",
  "\\",
]);

function compilePortablePattern(pattern: string): RegExp {
  return new RegExp(translatePortablePattern(pattern), "u");
}

function translatePortablePattern(pattern: string): string {
  let out = "";
  let index = 0;
  let depth = 0;
  let canQuantify = false;
  while (index < pattern.length) {
    const ch = pattern[index];
    if (ch === "\\") {
      const escaped = translateEscape(pattern, index, false);
      out += escaped.text;
      index = escaped.next;
      canQuantify = true;
    } else if (ch === "[") {
      const translated = translateClass(pattern, index);
      out += translated.text;
      index = translated.next;
      canQuantify = true;
    } else if (ch === "(") {
      if (pattern.startsWith("(?:", index)) {
        out += "(?:";
        index += 3;
      } else if (pattern[index + 1] === "?") {
        throw new Error("unsupported regex syntax: '(?' construct");
      } else {
        out += "(";
        index += 1;
      }
      depth += 1;
      canQuantify = false;
    } else if (ch === ")") {
      if (depth === 0) throw new Error("unbalanced ')'");
      depth -= 1;
      out += ")";
      index += 1;
      canQuantify = true;
    } else if (ch === "|") {
      out += "|";
      index += 1;
      canQuantify = false;
    } else if (ch === "*" || ch === "+" || ch === "?") {
      if (!canQuantify) throw new Error("quantifier has no target");
      out += ch;
      index += 1;
      const lazy = optionalLazyString(pattern, index);
      out += lazy.suffix;
      index = lazy.next;
      canQuantify = false;
    } else if (ch === "{") {
      const parsed = translateQuantifier(pattern, index);
      if (!canQuantify) throw new Error("quantifier has no target");
      out += parsed.text;
      const lazy = optionalLazyString(pattern, parsed.next);
      out += lazy.suffix;
      index = lazy.next;
      canQuantify = false;
    } else if (ch === "^") {
      out += "^";
      index += 1;
      canQuantify = false;
    } else if (ch === "$") {
      out += "(?![\\s\\S])";
      index += 1;
      canQuantify = false;
    } else if (ch === ".") {
      out += "[^\\n]";
      index += 1;
      canQuantify = true;
    } else if (ch === "]") {
      throw new Error("unmatched ']'");
    } else {
      out += ch;
      index += 1;
      canQuantify = true;
    }
  }
  if (depth !== 0) throw new Error("unbalanced '('");
  return out;
}

function optionalLazyString(
  pattern: string,
  index: number
): { suffix: string; next: number } {
  if (pattern[index] === "?") return { suffix: "?", next: index + 1 };
  if (pattern[index] === "+") {
    throw new Error("possessive quantifiers are unsupported");
  }
  return { suffix: "", next: index };
}

function translateQuantifier(
  pattern: string,
  index: number
): { text: string; next: number } {
  let cursor = index + 1;
  const startMin = cursor;
  while (
    cursor < pattern.length &&
    pattern[cursor] >= "0" &&
    pattern[cursor] <= "9"
  ) {
    cursor += 1;
  }
  if (cursor === startMin) throw new Error("invalid '{' quantifier");
  const minimum = Number(pattern.slice(startMin, cursor));
  let maximum: number | undefined = minimum;
  if (pattern[cursor] === ",") {
    cursor += 1;
    const startMax = cursor;
    while (
      cursor < pattern.length &&
      pattern[cursor] >= "0" &&
      pattern[cursor] <= "9"
    ) {
      cursor += 1;
    }
    maximum =
      cursor > startMax ? Number(pattern.slice(startMax, cursor)) : undefined;
  }
  if (pattern[cursor] !== "}") {
    throw new Error("unterminated '{' quantifier");
  }
  if (
    !Number.isFinite(minimum) ||
    minimum > MAX_REPEAT ||
    (maximum !== undefined && (!Number.isFinite(maximum) || maximum > MAX_REPEAT))
  ) {
    throw new Error(`repeat count exceeds ${MAX_REPEAT}`);
  }
  if (maximum !== undefined && maximum < minimum) {
    throw new Error("invalid repeat range");
  }
  return { text: pattern.slice(index, cursor + 1), next: cursor + 1 };
}

function translateClass(
  pattern: string,
  start: number
): { text: string; next: number } {
  let out = "[";
  let index = start + 1;
  if (pattern[index] === "^") {
    out += "^";
    index += 1;
  }
  let content = false;
  while (index < pattern.length) {
    const ch = pattern[index];
    if (ch === "]") {
      if (!content) throw new Error("empty character class or unescaped ']'");
      out += "]";
      return { text: out, next: index + 1 };
    }
    if (ch === "\\") {
      const escaped = translateEscape(pattern, index, true);
      out += escaped.text;
      index = escaped.next;
    } else if (ch === "[") {
      out += "\\[";
      index += 1;
    } else {
      out += ch;
      index += 1;
    }
    content = true;
  }
  throw new Error("unterminated character class");
}

function translateEscape(
  pattern: string,
  index: number,
  inClass: boolean
): { text: string; next: number } {
  const next = pattern[index + 1];
  if (next === undefined) throw new Error("trailing backslash");
  switch (next) {
    case "d":
      return { text: inClass ? "0-9" : "[0-9]", next: index + 2 };
    case "D":
      if (inClass) throw new Error("unsupported negated shorthand inside class");
      return { text: "[^0-9]", next: index + 2 };
    case "w":
      return { text: inClass ? "A-Za-z0-9_" : "[A-Za-z0-9_]", next: index + 2 };
    case "W":
      if (inClass) throw new Error("unsupported negated shorthand inside class");
      return { text: "[^A-Za-z0-9_]", next: index + 2 };
    case "s":
      return {
        text: inClass ? " \\t\\n\\f\\r" : "[ \\t\\n\\f\\r]",
        next: index + 2,
      };
    case "S":
      if (inClass) throw new Error("unsupported negated shorthand inside class");
      return { text: "[^ \\t\\n\\f\\r]", next: index + 2 };
    case "b":
    case "B":
      if (inClass) throw new Error("word boundary inside class unsupported");
      return { text: `\\${next}`, next: index + 2 };
    case "n":
    case "r":
    case "t":
    case "f":
      return { text: `\\${next}`, next: index + 2 };
    case "x": {
      const hex = pattern.slice(index + 2, index + 4);
      if (!/^[0-9A-Fa-f]{2}$/.test(hex)) {
        throw new Error("invalid hex escape");
      }
      return { text: `\\x${hex}`, next: index + 4 };
    }
    default:
      if (/[\p{L}\p{N}_]/u.test(next)) {
        throw new Error(`unsupported regex escape \\${next}`);
      }
      if (inClass) {
        if (CLASS_PUNCTUATION.has(next)) {
          return { text: `\\${next}`, next: index + 2 };
        }
        return { text: next, next: index + 2 };
      }
      if (OUTSIDE_PUNCTUATION.has(next)) {
        return { text: `\\${next}`, next: index + 2 };
      }
      return { text: next, next: index + 2 };
  }
}
