package com.axisvela.praxo.jsonschema;

final class PatternComplexity {
    static final int MAX_OVERLAPPING_QUANTIFIERS = 3;

    private PatternComplexity() {
    }

    static final class CharSet {
        final boolean[] bits = new boolean[256];
        boolean nonAscii;

        static CharSet empty() {
            return new CharSet();
        }

        static CharSet single(char value) {
            CharSet set = new CharSet();
            if (value < 256) {
                set.bits[value] = true;
            } else {
                set.nonAscii = true;
            }
            return set;
        }

        static CharSet predicate(String chars, boolean negated) {
            CharSet set = new CharSet();
            for (int index = 0; index < chars.length(); index++) {
                set.bits[chars.charAt(index)] = true;
            }
            if (negated) {
                for (int index = 0; index < 256; index++) {
                    set.bits[index] = !set.bits[index];
                }
            }
            set.nonAscii = negated;
            return set;
        }

        static CharSet dot() {
            CharSet set = new CharSet();
            for (int index = 0; index < 256; index++) {
                set.bits[index] = index != '\n';
            }
            set.nonAscii = true;
            return set;
        }

        CharSet copy() {
            CharSet copy = new CharSet();
            System.arraycopy(bits, 0, copy.bits, 0, 256);
            copy.nonAscii = nonAscii;
            return copy;
        }

        void union(CharSet other) {
            for (int index = 0; index < 256; index++) {
                if (other.bits[index]) {
                    bits[index] = true;
                }
            }
            nonAscii = nonAscii || other.nonAscii;
        }

        boolean overlaps(CharSet other) {
            if (nonAscii && other.nonAscii) {
                return true;
            }
            for (int index = 0; index < 256; index++) {
                if (bits[index] && other.bits[index]) {
                    return true;
                }
            }
            return false;
        }

        int singleAsciiCode() {
            if (nonAscii) {
                throw new IllegalArgumentException("unsupported character class range");
            }
            int found = -1;
            for (int index = 0; index < 256; index++) {
                if (!bits[index]) {
                    continue;
                }
                if (found >= 0) {
                    throw new IllegalArgumentException("unsupported character class range");
                }
                found = index;
            }
            if (found < 0) {
                throw new IllegalArgumentException("unsupported character class range");
            }
            return found;
        }

        void addRange(int low, int high) {
            if (high < low) {
                throw new IllegalArgumentException("invalid character class range");
            }
            for (int code = low; code <= high; code++) {
                bits[code] = true;
            }
        }
    }

    static final class AtomInfo {
        final CharSet charset;
        final CharSet first;
        final boolean nullable;
        final boolean hasVariable;
        final boolean innerOverlap;
        final boolean ambiguous;
        final CharSet active;
        final int overlapCount;
        final boolean group;

        AtomInfo(CharSet charset) {
            this(charset, charset, false, false, false, false, null, 0, false);
        }

        AtomInfo(CharSet charset, CharSet first, boolean nullable,
                boolean hasVariable, boolean innerOverlap, boolean ambiguous,
                CharSet active, int overlapCount, boolean group) {
            this.charset = charset;
            this.first = first;
            this.nullable = nullable;
            this.hasVariable = hasVariable;
            this.innerOverlap = innerOverlap;
            this.ambiguous = ambiguous;
            this.active = active;
            this.overlapCount = overlapCount;
            this.group = group;
        }
    }

    static final class GroupState {
        CharSet first = CharSet.empty();
        CharSet branchFirst = CharSet.empty();
        CharSet allChars = CharSet.empty();
        boolean nullable = true;
        boolean anyNullable;
        boolean hasAlternation;
        boolean ambiguous;
        boolean hasVariable;
        boolean innerOverlap;
        CharSet active = CharSet.empty();
        int overlapCount;

        private void noteBranchFirst(CharSet chars) {
            if (!nullable) {
                return;
            }
            if (hasAlternation && first.overlaps(chars)) {
                ambiguous = true;
            }
            branchFirst.union(chars);
        }

        void endBranch() {
            if (nullable) {
                anyNullable = true;
            }
            first.union(branchFirst);
        }

        void addUnquantified(AtomInfo atom) {
            noteBranchFirst(atom.first);
            allChars.union(atom.charset);
            hasVariable = hasVariable || atom.hasVariable;
            if (atom.active != null) {
                if (!atom.nullable && !active.overlaps(atom.first)) {
                    active = atom.active.copy();
                    overlapCount = atom.overlapCount;
                } else if (active.overlaps(atom.active)) {
                    active.union(atom.active);
                    overlapCount = Math.max(overlapCount, atom.overlapCount);
                } else {
                    active = atom.active.copy();
                    overlapCount = atom.overlapCount;
                }
                if (overlapCount > MAX_OVERLAPPING_QUANTIFIERS) {
                    throw new IllegalArgumentException(
                            "excessive overlapping variable quantifiers");
                }
            }
            nullable = atom.nullable;
        }

        void addVariable(AtomInfo atom) {
            if (atom.group) {
                if (atom.nullable) {
                    throw new IllegalArgumentException("quantified group can match empty");
                }
                if (atom.hasVariable && atom.innerOverlap) {
                    throw new IllegalArgumentException(
                            "nested overlapping variable quantifiers are unsupported");
                }
                if (atom.ambiguous) {
                    throw new IllegalArgumentException(
                            "ambiguous quantified alternation is unsupported");
                }
            }
            CharSet chars = atom.group && atom.hasVariable ? atom.first : atom.charset;
            noteBranchFirst(chars);
            allChars.union(atom.charset);
            hasVariable = true;
            innerOverlap = innerOverlap || branchFirst.overlaps(chars);
            if (atom.group && atom.hasVariable && !active.overlaps(chars)) {
                active = CharSet.empty();
                overlapCount = 0;
            }
            if (active.overlaps(chars)) {
                active.union(chars);
                overlapCount += 1;
            } else {
                active = chars.copy();
                overlapCount = 1;
            }
            if (overlapCount > MAX_OVERLAPPING_QUANTIFIERS) {
                throw new IllegalArgumentException(
                        "excessive overlapping variable quantifiers");
            }
            nullable = false;
        }

        AtomInfo finish() {
            endBranch();
            return new AtomInfo(allChars, first, anyNullable, hasVariable,
                    innerOverlap, ambiguous, active.copy(), overlapCount, true);
        }
    }
}
