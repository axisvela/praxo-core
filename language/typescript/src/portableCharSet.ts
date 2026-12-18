export const MAX_OVERLAPPING_QUANTIFIERS = 3;

export type CharSet = {
  bits: Uint8Array;
  nonAscii: boolean;
};

export function emptySet(): CharSet {
  return { bits: new Uint8Array(256), nonAscii: false };
}

export function singleSet(char: string): CharSet {
  const bits = new Uint8Array(256);
  const code = char.codePointAt(0) ?? 0;
  if (code < 256) {
    bits[code] = 1;
    return { bits, nonAscii: false };
  }
  return { bits, nonAscii: true };
}

export function predicateSet(chars: string, negated = false): CharSet {
  const bits = new Uint8Array(256);
  for (const char of chars) bits[char.charCodeAt(0)] = 1;
  if (negated) {
    for (let index = 0; index < 256; index += 1) bits[index] = bits[index] ? 0 : 1;
  }
  return { bits, nonAscii: negated };
}

export function dotSet(): CharSet {
  const bits = new Uint8Array(256).fill(1);
  bits[10] = 0;
  return { bits, nonAscii: true };
}

export function unionSet(target: CharSet, source: CharSet): void {
  for (let index = 0; index < 256; index += 1) {
    if (source.bits[index]) target.bits[index] = 1;
  }
  target.nonAscii = target.nonAscii || source.nonAscii;
}

export function overlaps(left: CharSet, right: CharSet): boolean {
  if (left.nonAscii && right.nonAscii) return true;
  for (let index = 0; index < 256; index += 1) {
    if (left.bits[index] && right.bits[index]) return true;
  }
  return false;
}

export function singleAsciiCode(charset: CharSet): number {
  if (charset.nonAscii) throw new Error("unsupported character class range");
  let found = -1;
  for (let code = 0; code < 256; code += 1) {
    if (!charset.bits[code]) continue;
    if (found >= 0) throw new Error("unsupported character class range");
    found = code;
  }
  if (found < 0) throw new Error("unsupported character class range");
  return found;
}


export type ActiveBudget = { chars: CharSet; count: number };

export class AtomInfo {
  constructor(
    public charset: CharSet,
    public first: CharSet = charset,
    public nullable = false,
    public hasVariable = false,
    public innerOverlap = false,
    public ambiguous = false,
    public active: ActiveBudget | null = null,
    public group = false
  ) {}
}

export class GroupState {
  first = emptySet();
  branchFirst = emptySet();
  allChars = emptySet();
  nullable = true;
  anyNullable = false;
  hasAlternation = false;
  ambiguous = false;
  hasVariable = false;
  innerOverlap = false;
  active = emptySet();
  overlapCount = 0;

  private noteBranchFirst(chars: CharSet): void {
    if (!this.nullable) return;
    if (this.hasAlternation && overlaps(this.first, chars)) this.ambiguous = true;
    unionSet(this.branchFirst, chars);
  }

  endBranch(): void {
    if (this.nullable) this.anyNullable = true;
    unionSet(this.first, this.branchFirst);
  }

  addUnquantified(atom: AtomInfo): void {
    this.noteBranchFirst(atom.first);
    unionSet(this.allChars, atom.charset);
    this.hasVariable = this.hasVariable || atom.hasVariable;
    if (atom.active) {
      const { chars: atomActive, count: atomCount } = atom.active;
      if (!atom.nullable && !overlaps(this.active, atom.first)) {
        this.active = {
          bits: new Uint8Array(atomActive.bits),
          nonAscii: atomActive.nonAscii,
        };
        this.overlapCount = atomCount;
      } else if (overlaps(this.active, atomActive)) {
        unionSet(this.active, atomActive);
        this.overlapCount = Math.max(this.overlapCount, atomCount);
      } else {
        this.active = {
          bits: new Uint8Array(atomActive.bits),
          nonAscii: atomActive.nonAscii,
        };
        this.overlapCount = atomCount;
      }
      if (this.overlapCount > MAX_OVERLAPPING_QUANTIFIERS) {
        throw new Error("excessive overlapping variable quantifiers");
      }
    }
    this.nullable = atom.nullable;
  }

  addVariable(atom: AtomInfo): void {
    if (atom.group) {
      if (atom.nullable) throw new Error("quantified group can match empty");
      if (atom.hasVariable && atom.innerOverlap) {
        throw new Error("nested overlapping variable quantifiers are unsupported");
      }
      if (atom.ambiguous) {
        throw new Error("ambiguous quantified alternation is unsupported");
      }
    }
    const chars = atom.group && atom.hasVariable ? atom.first : atom.charset;
    this.noteBranchFirst(chars);
    unionSet(this.allChars, atom.charset);
    this.hasVariable = true;
    this.innerOverlap = this.innerOverlap || overlaps(this.branchFirst, chars);
    if (atom.group && atom.hasVariable && !overlaps(this.active, chars)) {
      this.active = emptySet();
      this.overlapCount = 0;
    }
    if (overlaps(this.active, chars)) {
      unionSet(this.active, chars);
      this.overlapCount += 1;
    } else {
      this.active = { bits: new Uint8Array(chars.bits), nonAscii: chars.nonAscii };
      this.overlapCount = 1;
    }
    if (this.overlapCount > MAX_OVERLAPPING_QUANTIFIERS) {
      throw new Error("excessive overlapping variable quantifiers");
    }
    this.nullable = false;
  }

  finish(): AtomInfo {
    this.endBranch();
    return new AtomInfo(
      this.allChars,
      this.first,
      this.anyNullable,
      this.hasVariable,
      this.innerOverlap,
      this.ambiguous,
      { chars: this.active, count: this.overlapCount },
      true
    );
  }
}
