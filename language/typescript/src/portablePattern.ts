import {
  AtomInfo,
  GroupState,
  MAX_OVERLAPPING_QUANTIFIERS,
  type CharSet,
  dotSet,
  emptySet,
  overlaps,
  predicateSet,
  singleAsciiCode,
  singleSet,
  unionSet,
} from "./portableCharSet";

const MAX_REPEAT = 1000;
const MAX_DEPTH = 32;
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

export function compilePortablePattern(pattern: string): RegExp {
  return new RegExp(translatePortablePattern(pattern), "u");
}

function translatePortablePattern(pattern: string): string {
  let out = "";
  let index = 0;
  const stack: GroupState[] = [new GroupState()];
  let lastAtom: AtomInfo | null = null;

  const flushAtom = (): void => {
    if (lastAtom) {
      stack[stack.length - 1].addUnquantified(lastAtom);
      lastAtom = null;
    }
  };

  while (index < pattern.length) {
    const ch = pattern[index];
    if (ch === "\\") {
      flushAtom();
      const escaped = translateEscape(pattern, index, false);
      out += escaped.text;
      index = escaped.next;
      lastAtom = new AtomInfo(
        escaped.charset,
        escaped.charset,
        escaped.text === "\\b" || escaped.text === "\\B"
      );
    } else if (ch === "[") {
      flushAtom();
      const translated = translateClass(pattern, index);
      out += translated.text;
      index = translated.next;
      lastAtom = new AtomInfo(translated.charset);
    } else if (ch === "(") {
      flushAtom();
      if (stack.length >= MAX_DEPTH) {
        throw new Error(`group nesting exceeds ${MAX_DEPTH}`);
      }
      if (pattern.startsWith("(?:", index)) {
        out += "(?:";
        index += 3;
      } else if (pattern[index + 1] === "?") {
        throw new Error("unsupported regex syntax: '(?' construct");
      } else {
        out += "(";
        index += 1;
      }
      stack.push(new GroupState());
    } else if (ch === ")") {
      if (stack.length === 1) throw new Error("unbalanced ')'");
      flushAtom();
      const finished = stack.pop()!.finish();
      out += ")";
      index += 1;
      lastAtom = finished;
    } else if (ch === "|") {
      flushAtom();
      const group = stack[stack.length - 1];
      group.endBranch();
      group.hasAlternation = true;
      if (group.nullable) group.ambiguous = true;
      group.branchFirst = emptySet();
      group.nullable = true;
      group.active = emptySet();
      group.overlapCount = 0;
      index += 1;
    } else if (ch === "*" || ch === "+" || ch === "?") {
      if (!lastAtom) throw new Error("quantifier has no target");
      out += ch;
      index += 1;
      const lazy = optionalLazyString(pattern, index);
      out += lazy.suffix;
      index = lazy.next;
      if (ch === "?") {
        lastAtom.nullable = true;
        stack[stack.length - 1].addUnquantified(lastAtom);
      } else {
        stack[stack.length - 1].addVariable(lastAtom);
      }
      lastAtom = null;
    } else if (ch === "{") {
      if (!lastAtom) throw new Error("quantifier has no target");
      const parsed = translateQuantifier(pattern, index);
      out += parsed.text;
      const lazy = optionalLazyString(pattern, parsed.next);
      out += lazy.suffix;
      index = lazy.next;
      if (parsed.maximum !== undefined && parsed.maximum <= 1) {
        if (parsed.minimum === 0) lastAtom.nullable = true;
        stack[stack.length - 1].addUnquantified(lastAtom);
      } else {
        stack[stack.length - 1].addVariable(lastAtom);
      }
      lastAtom = null;
    } else if (ch === "^") {
      flushAtom();
      out += "^";
      index += 1;
    } else if (ch === "$") {
      flushAtom();
      out += "(?![\\s\\S])";
      index += 1;
    } else if (ch === ".") {
      flushAtom();
      out += "[^\\n]";
      index += 1;
      lastAtom = new AtomInfo(dotSet());
    } else if (ch === "]") {
      throw new Error("unmatched ']'");
    } else {
      flushAtom();
      out += ch;
      index += 1;
      lastAtom = new AtomInfo(singleSet(ch));
    }
  }
  flushAtom();
  if (stack.length !== 1) throw new Error("unbalanced '('");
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
): { text: string; next: number; minimum: number; maximum?: number } {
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
  return { text: pattern.slice(index, cursor + 1), next: cursor + 1, minimum, maximum };
}

function translateClass(
  pattern: string,
  start: number
): { text: string; next: number; charset: CharSet } {
  let out = "[";
  let index = start + 1;
  const negated = pattern[index] === "^";
  if (negated) {
    out += "^";
    index += 1;
  }
  let content = false;
  const accumulated = emptySet();
  let previous: CharSet | null = null;
  while (index < pattern.length) {
    const ch = pattern[index];
    if (ch === "]") {
      if (!content) throw new Error("empty character class or unescaped ']'");
      out += "]";
      if (negated) {
        for (let code = 0; code < 256; code += 1) {
          accumulated.bits[code] = accumulated.bits[code] ? 0 : 1;
        }
        accumulated.nonAscii = true;
      }
      return { text: out, next: index + 1, charset: accumulated };
    }
    if (
      ch === "-" &&
      previous &&
      index + 1 < pattern.length &&
      pattern[index + 1] !== "]"
    ) {
      const nextCh = pattern[index + 1];
      let high: number;
      let highText: string;
      if (nextCh === "\\") {
        const escaped = translateEscape(pattern, index + 1, true);
        const codes = singleAsciiCode(escaped.charset);
        high = codes;
        highText = escaped.text;
        index = escaped.next;
      } else {
        high = nextCh.codePointAt(0) ?? 0;
        highText = nextCh;
        index += 2;
      }
      const low = singleAsciiCode(previous);
      if (high < low) throw new Error("invalid character class range");
      out += `-${highText}`;
      for (let code = low; code <= high; code += 1) accumulated.bits[code] = 1;
      previous = null;
      content = true;
      continue;
    }
    let charset: CharSet;
    if (ch === "\\") {
      const escaped = translateEscape(pattern, index, true);
      charset = escaped.charset;
      index = escaped.next;
    } else if (ch === "[") {
      out += "\\[";
      charset = singleSet("[");
      index += 1;
    } else {
      out += ch;
      charset = singleSet(ch);
      index += 1;
    }
    unionSet(accumulated, charset);
    previous = charset;
    content = true;
  }
  throw new Error("unterminated character class");
}

function translateEscape(
  pattern: string,
  index: number,
  inClass: boolean
): { text: string; next: number; charset: CharSet } {
  const next = pattern[index + 1];
  if (next === undefined) throw new Error("trailing backslash");
  switch (next) {
    case "d":
      return {
        text: inClass ? "0-9" : "[0-9]",
        next: index + 2,
        charset: predicateSet("0123456789"),
      };
    case "D":
      if (inClass) throw new Error("unsupported negated shorthand inside class");
      return {
        text: "[^0-9]",
        next: index + 2,
        charset: predicateSet("0123456789", true),
      };
    case "w": {
      const word = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz_";
      return {
        text: inClass ? "A-Za-z0-9_" : "[A-Za-z0-9_]",
        next: index + 2,
        charset: predicateSet(word),
      };
    }
    case "W": {
      if (inClass) throw new Error("unsupported negated shorthand inside class");
      const word = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz_";
      return {
        text: "[^A-Za-z0-9_]",
        next: index + 2,
        charset: predicateSet(word, true),
      };
    }
    case "s":
      return {
        text: inClass ? " \\t\\n\\f\\r" : "[ \\t\\n\\f\\r]",
        next: index + 2,
        charset: predicateSet(" \t\n\f\r"),
      };
    case "S":
      if (inClass) throw new Error("unsupported negated shorthand inside class");
      return {
        text: "[^ \\t\\n\\f\\r]",
        next: index + 2,
        charset: predicateSet(" \t\n\f\r", true),
      };
    case "b":
    case "B":
      if (inClass) throw new Error("word boundary inside class unsupported");
      return { text: `\\${next}`, next: index + 2, charset: emptySet() };
    case "n":
      return { text: "\\n", next: index + 2, charset: singleSet("\n") };
    case "r":
      return { text: "\\r", next: index + 2, charset: singleSet("\r") };
    case "t":
      return { text: "\\t", next: index + 2, charset: singleSet("\t") };
    case "f":
      return { text: "\\f", next: index + 2, charset: singleSet("\f") };
    case "x": {
      const hex = pattern.slice(index + 2, index + 4);
      if (!/^[0-9A-Fa-f]{2}$/.test(hex)) {
        throw new Error("invalid hex escape");
      }
      return {
        text: `\\x${hex}`,
        next: index + 4,
        charset: singleSet(String.fromCharCode(parseInt(hex, 16))),
      };
    }
    default: {
      if (/[\p{L}\p{N}_]/u.test(next)) {
        throw new Error(`unsupported regex escape \\${next}`);
      }
      if (inClass) {
        if (CLASS_PUNCTUATION.has(next)) {
          return { text: `\\${next}`, next: index + 2, charset: singleSet(next) };
        }
        return { text: next, next: index + 2, charset: singleSet(next) };
      }
      if (OUTSIDE_PUNCTUATION.has(next)) {
        return { text: `\\${next}`, next: index + 2, charset: singleSet(next) };
      }
      return { text: next, next: index + 2, charset: singleSet(next) };
    }
  }
}
