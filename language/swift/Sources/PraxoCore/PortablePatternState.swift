import Foundation

enum PortablePatternError: Error {
    case invalid(String)
}

struct PortablePatternCharSet {
    var bits = [Bool](repeating: false, count: 256)
    var nonAscii = false

    static func empty() -> PortablePatternCharSet {
        PortablePatternCharSet()
    }

    static func single(_ value: Unicode.Scalar) -> PortablePatternCharSet {
        var set = PortablePatternCharSet()
        let code = value.value
        if code < 256 {
            set.bits[Int(code)] = true
        } else {
            set.nonAscii = true
        }
        return set
    }

    static func predicate(_ chars: String, negated: Bool = false) -> PortablePatternCharSet {
        var set = PortablePatternCharSet()
        for scalar in chars.unicodeScalars where scalar.value < 256 {
            set.bits[Int(scalar.value)] = true
        }
        if negated {
            for index in 0..<256 {
                set.bits[index].toggle()
            }
        }
        set.nonAscii = negated
        return set
    }

    static func dot() -> PortablePatternCharSet {
        var set = PortablePatternCharSet()
        for index in 0..<256 where index != 10 {
            set.bits[index] = true
        }
        set.nonAscii = true
        return set
    }

    mutating func union(_ other: PortablePatternCharSet) {
        for index in 0..<256 where other.bits[index] {
            bits[index] = true
        }
        nonAscii = nonAscii || other.nonAscii
    }

    func overlaps(_ other: PortablePatternCharSet) -> Bool {
        if nonAscii && other.nonAscii {
            return true
        }
        for index in 0..<256 where bits[index] && other.bits[index] {
            return true
        }
        return false
    }

    mutating func addRange(low: UInt32, high: UInt32) throws {
        if high < low {
            throw PortablePatternError.invalid("invalid character class range")
        }
        if low < 256 {
            let end = min(high, 255)
            var code = low
            while code <= end {
                bits[Int(code)] = true
                if code == end { break }
                code += 1
            }
        }
        if high >= 256 {
            nonAscii = true
        }
    }

    mutating func negate() {
        for index in 0..<256 {
            bits[index].toggle()
        }
        nonAscii = true
    }
}

struct PortablePatternAtomInfo {
    let charset: PortablePatternCharSet
    var first: PortablePatternCharSet
    var nullable = false
    var hasVariable = false
    var innerOverlap = false
    var ambiguous = false
    var active: PortablePatternCharSet?
    var overlapCount = 0
    var group = false

    init(_ charset: PortablePatternCharSet) {
        self.charset = charset
        self.first = charset
    }
}

struct PortablePatternGroupState {
    static let maxOverlappingQuantifiers = 3

    var first = PortablePatternCharSet.empty()
    var branchFirst = PortablePatternCharSet.empty()
    var allChars = PortablePatternCharSet.empty()
    var nullable = true
    var anyNullable = false
    var hasAlternation = false
    var ambiguous = false
    var hasVariable = false
    var innerOverlap = false
    var active = PortablePatternCharSet.empty()
    var overlapCount = 0

    mutating func noteBranchFirst(_ chars: PortablePatternCharSet) {
        if !nullable {
            return
        }
        if hasAlternation && first.overlaps(chars) {
            ambiguous = true
        }
        branchFirst.union(chars)
    }

    mutating func endBranch() {
        if nullable {
            anyNullable = true
        }
        first.union(branchFirst)
    }

    mutating func addUnquantified(_ atom: PortablePatternAtomInfo) throws {
        noteBranchFirst(atom.first)
        allChars.union(atom.charset)
        hasVariable = hasVariable || atom.hasVariable
        if let atomActive = atom.active {
            if !atom.nullable && !active.overlaps(atom.first) {
                active = atomActive
                overlapCount = atom.overlapCount
            } else if active.overlaps(atomActive) {
                active.union(atomActive)
                overlapCount = max(overlapCount, atom.overlapCount)
            } else {
                active = atomActive
                overlapCount = atom.overlapCount
            }
            if overlapCount > Self.maxOverlappingQuantifiers {
                throw PortablePatternError.invalid("excessive overlapping variable quantifiers")
            }
        }
        nullable = atom.nullable
    }

    mutating func addVariable(_ atom: PortablePatternAtomInfo) throws {
        if atom.group {
            if atom.nullable {
                throw PortablePatternError.invalid("quantified group can match empty")
            }
            if atom.hasVariable && atom.innerOverlap {
                throw PortablePatternError.invalid("nested overlapping variable quantifiers are unsupported")
            }
            if atom.ambiguous {
                throw PortablePatternError.invalid("ambiguous quantified alternation is unsupported")
            }
        }
        let chars = atom.group && atom.hasVariable ? atom.first : atom.charset
        noteBranchFirst(chars)
        allChars.union(atom.charset)
        hasVariable = true
        innerOverlap = innerOverlap || branchFirst.overlaps(chars)
        if atom.group && atom.hasVariable && !active.overlaps(chars) {
            active = PortablePatternCharSet.empty()
            overlapCount = 0
        }
        if active.overlaps(chars) {
            active.union(chars)
            overlapCount += 1
        } else {
            active = chars
            overlapCount = 1
        }
        if overlapCount > Self.maxOverlappingQuantifiers {
            throw PortablePatternError.invalid("excessive overlapping variable quantifiers")
        }
        nullable = false
    }

    mutating func finish() -> PortablePatternAtomInfo {
        endBranch()
        var info = PortablePatternAtomInfo(allChars)
        info.first = first
        info.nullable = anyNullable
        info.hasVariable = hasVariable
        info.innerOverlap = innerOverlap
        info.ambiguous = ambiguous
        info.active = active
        info.overlapCount = overlapCount
        info.group = true
        return info
    }
}
