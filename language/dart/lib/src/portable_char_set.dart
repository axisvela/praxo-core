const maxOverlappingQuantifiers = 3;

class PortableCharSet {
  final List<bool> bits;
  bool nonAscii;

  PortableCharSet({List<bool>? bits, this.nonAscii = false})
      : bits = bits ?? List<bool>.filled(256, false);

  factory PortableCharSet.empty() => PortableCharSet();

  factory PortableCharSet.single(int codePoint) {
    final set = PortableCharSet();
    if (codePoint < 256) {
      set.bits[codePoint] = true;
    } else {
      set.nonAscii = true;
    }
    return set;
  }

  factory PortableCharSet.predicate(String chars, [bool negated = false]) {
    final set = PortableCharSet();
    for (final codePoint in chars.runes) {
      set.bits[codePoint] = true;
    }
    if (negated) {
      for (var index = 0; index < 256; index++) {
        set.bits[index] = !set.bits[index];
      }
    }
    set.nonAscii = negated;
    return set;
  }

  factory PortableCharSet.dot() {
    final set = PortableCharSet();
    for (var index = 0; index < 256; index++) {
      set.bits[index] = index != 10;
    }
    set.nonAscii = true;
    return set;
  }

  PortableCharSet copy() => PortableCharSet(
        bits: List<bool>.from(bits),
        nonAscii: nonAscii,
      );

  void union(PortableCharSet other) {
    for (var index = 0; index < 256; index++) {
      if (other.bits[index]) bits[index] = true;
    }
    nonAscii = nonAscii || other.nonAscii;
  }

  bool overlaps(PortableCharSet other) {
    if (nonAscii && other.nonAscii) return true;
    for (var index = 0; index < 256; index++) {
      if (bits[index] && other.bits[index]) return true;
    }
    return false;
  }

  int singleAsciiCode() {
    if (nonAscii) {
      throw const FormatException('unsupported character class range');
    }
    var found = -1;
    for (var index = 0; index < 256; index++) {
      if (!bits[index]) continue;
      if (found >= 0) {
        throw const FormatException('unsupported character class range');
      }
      found = index;
    }
    if (found < 0) {
      throw const FormatException('unsupported character class range');
    }
    return found;
  }

  void addRange(int low, int high) {
    if (high < low) {
      throw const FormatException('invalid character class range');
    }
    if (low < 256) {
      final end = high < 255 ? high : 255;
      for (var code = low; code <= end; code++) {
        bits[code] = true;
      }
    }
    if (high >= 256) nonAscii = true;
  }

  void negate() {
    for (var index = 0; index < 256; index++) {
      bits[index] = !bits[index];
    }
    nonAscii = true;
  }
}

class PortableAtomInfo {
  PortableCharSet charset;
  PortableCharSet first;
  bool nullable;
  bool hasVariable;
  bool innerOverlap;
  bool ambiguous;
  PortableCharSet? active;
  int overlapCount;
  bool group;

  PortableAtomInfo(
    this.charset, {
    PortableCharSet? first,
    this.nullable = false,
    this.hasVariable = false,
    this.innerOverlap = false,
    this.ambiguous = false,
    this.active,
    this.overlapCount = 0,
    this.group = false,
  }) : first = first ?? charset;

  PortableAtomInfo copyWith({bool? nullable}) => PortableAtomInfo(
        charset,
        first: first,
        nullable: nullable ?? this.nullable,
        hasVariable: hasVariable,
        innerOverlap: innerOverlap,
        ambiguous: ambiguous,
        active: active,
        overlapCount: overlapCount,
        group: group,
      );
}

class PortableGroupState {
  PortableCharSet first = PortableCharSet.empty();
  PortableCharSet branchFirst = PortableCharSet.empty();
  PortableCharSet allChars = PortableCharSet.empty();
  bool nullable = true;
  bool anyNullable = false;
  bool hasAlternation = false;
  bool ambiguous = false;
  bool hasVariable = false;
  bool innerOverlap = false;
  PortableCharSet active = PortableCharSet.empty();
  int overlapCount = 0;

  void _noteBranchFirst(PortableCharSet chars) {
    if (!nullable) return;
    if (hasAlternation && first.overlaps(chars)) ambiguous = true;
    branchFirst.union(chars);
  }

  void endBranch() {
    if (nullable) anyNullable = true;
    first.union(branchFirst);
  }

  void addUnquantified(PortableAtomInfo atom) {
    _noteBranchFirst(atom.first);
    allChars.union(atom.charset);
    hasVariable = hasVariable || atom.hasVariable;
    final atomActive = atom.active;
    if (atomActive != null) {
      if (!atom.nullable && !active.overlaps(atom.first)) {
        active = atomActive.copy();
        overlapCount = atom.overlapCount;
      } else if (active.overlaps(atomActive)) {
        active.union(atomActive);
        if (atom.overlapCount > overlapCount) {
          overlapCount = atom.overlapCount;
        }
      } else {
        active = atomActive.copy();
        overlapCount = atom.overlapCount;
      }
      if (overlapCount > maxOverlappingQuantifiers) {
        throw const FormatException('excessive overlapping variable quantifiers');
      }
    }
    nullable = atom.nullable;
  }

  void addVariable(PortableAtomInfo atom) {
    if (atom.group) {
      if (atom.nullable) {
        throw const FormatException('quantified group can match empty');
      }
      if (atom.hasVariable && atom.innerOverlap) {
        throw const FormatException(
            'nested overlapping variable quantifiers are unsupported');
      }
      if (atom.ambiguous) {
        throw const FormatException('ambiguous quantified alternation is unsupported');
      }
    }
    final chars =
        atom.group && atom.hasVariable ? atom.first : atom.charset;
    _noteBranchFirst(chars);
    allChars.union(atom.charset);
    hasVariable = true;
    innerOverlap = innerOverlap || branchFirst.overlaps(chars);
    if (atom.group && atom.hasVariable && !active.overlaps(chars)) {
      active = PortableCharSet.empty();
      overlapCount = 0;
    }
    if (active.overlaps(chars)) {
      active.union(chars);
      overlapCount += 1;
    } else {
      active = chars.copy();
      overlapCount = 1;
    }
    if (overlapCount > maxOverlappingQuantifiers) {
      throw const FormatException('excessive overlapping variable quantifiers');
    }
    nullable = false;
  }

  PortableAtomInfo finish() {
    endBranch();
    return PortableAtomInfo(
      allChars,
      first: first,
      nullable: anyNullable,
      hasVariable: hasVariable,
      innerOverlap: innerOverlap,
      ambiguous: ambiguous,
      active: active.copy(),
      overlapCount: overlapCount,
      group: true,
    );
  }
}
