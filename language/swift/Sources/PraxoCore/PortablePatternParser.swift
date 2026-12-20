import Foundation

private let portableWordChars =
    "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz_"
private let portableSpaceChars = " \t\n\u{0C}\r"
private let portableWordBoundary =
    "(?:(?<![A-Za-z0-9_])(?=[A-Za-z0-9_])|(?<=[A-Za-z0-9_])(?![A-Za-z0-9_]))"
private let portableNonWordBoundary =
    "(?:(?<![A-Za-z0-9_])(?![A-Za-z0-9_])|(?<=[A-Za-z0-9_])(?=[A-Za-z0-9_]))"

private func portableScalarText(_ scalar: Unicode.Scalar) -> String {
    var text = ""
    text.unicodeScalars.append(scalar)
    return text
}

private func portableContains(_ text: String, _ scalar: Unicode.Scalar) -> Bool {
    text.unicodeScalars.contains { $0 == scalar }
}

private func portableIsAsciiDigit(_ scalar: Unicode.Scalar) -> Bool {
    scalar.value >= 48 && scalar.value <= 57
}

private func portableIsEscapeAlnum(_ scalar: Unicode.Scalar) -> Bool {
    let value = scalar.value
    if value < 128 {
        return (value >= 48 && value <= 57) ||
            (value >= 65 && value <= 90) ||
            (value >= 97 && value <= 122)
    }
    return (value >= 0x00C0 && value <= 0x02FF) ||
        (value >= 0x0370 && value <= 0x1FFF) ||
        (value >= 0x2C00 && value <= 0x2FFF) ||
        (value >= 0x3040 && value <= 0x30FF) ||
        (value >= 0x3400 && value <= 0x9FFF) ||
        (value >= 0xAC00 && value <= 0xD7AF) ||
        (value >= 0xF900 && value <= 0xFAFF) ||
        (value >= 0x20000 && value <= 0x2FA1F)
}

private func portableHexValue(_ scalar: Unicode.Scalar) -> Int {
    let value = scalar.value
    if value >= 48 && value <= 57 { return Int(value - 48) }
    if value >= 97 && value <= 102 { return Int(value - 97 + 10) }
    if value >= 65 && value <= 70 { return Int(value - 65 + 10) }
    return -1
}

private struct PortableTranslation {
    let text: String
    let next: Int
    let charset: PortablePatternCharSet
    let single: Unicode.Scalar?
    let boundary: Bool
}

private struct PortableQuantifier {
    let text: String
    let next: Int
    let minimum: Int
    let hasMaximum: Bool
    let maximum: Int
}

final class PortablePatternTranslator {
    private let chars: [Unicode.Scalar]
    private var output = ""
    private var stack: [PortablePatternGroupState] = [PortablePatternGroupState()]
    private var lastAtom: PortablePatternAtomInfo?
    private var index = 0

    init(_ pattern: String) {
        self.chars = Array(pattern.unicodeScalars)
    }

    func run() throws -> String {
        while index < chars.count {
            let ch = chars[index]
            if ch == "\\" {
                try flushAtom()
                let escaped = try translateEscape(index, inClass: false)
                output.append(escaped.text)
                index = escaped.next
                var info = PortablePatternAtomInfo(escaped.charset)
                info.nullable = escaped.boundary
                lastAtom = info
            } else if ch == "[" {
                try flushAtom()
                let translated = try translateClass(index)
                output.append(translated.text)
                index = translated.next
                lastAtom = PortablePatternAtomInfo(translated.charset)
            } else if ch == "(" {
                try flushAtom()
                if stack.count >= 32 {
                    throw PortablePatternError.invalid("group nesting exceeds 32")
                }
                if startsWith(index, "(?:") {
                    output.append("(?:")
                    index += 3
                } else if index + 1 < chars.count && chars[index + 1] == "?" {
                    throw PortablePatternError.invalid("unsupported regex syntax")
                } else {
                    output.append("(")
                    index += 1
                }
                stack.append(PortablePatternGroupState())
            } else if ch == ")" {
                if stack.count == 1 {
                    throw PortablePatternError.invalid("unbalanced ')'")
                }
                try flushAtom()
                var finished = stack.removeLast()
                let info = finished.finish()
                output.append(")")
                index += 1
                lastAtom = info
            } else if ch == "|" {
                try flushAtom()
                let slot = stack.count - 1
                stack[slot].endBranch()
                stack[slot].hasAlternation = true
                if stack[slot].nullable {
                    stack[slot].ambiguous = true
                }
                stack[slot].branchFirst = PortablePatternCharSet.empty()
                stack[slot].nullable = true
                stack[slot].active = PortablePatternCharSet.empty()
                stack[slot].overlapCount = 0
                output.append("|")
                index += 1
            } else if ch == "*" || ch == "+" || ch == "?" {
                guard let atom = lastAtom else {
                    throw PortablePatternError.invalid("quantifier has no target")
                }
                output.unicodeScalars.append(ch)
                index += 1
                index = try consumeLazy(index)
                lastAtom = nil
                if ch == "?" {
                    var info = atom
                    info.nullable = true
                    try stack[stack.count - 1].addUnquantified(info)
                } else {
                    try stack[stack.count - 1].addVariable(atom)
                }
            } else if ch == "{" {
                guard let atom = lastAtom else {
                    throw PortablePatternError.invalid("quantifier has no target")
                }
                let quantifier = try translateQuantifier(index)
                output.append(quantifier.text)
                index = quantifier.next
                index = try consumeLazy(index)
                lastAtom = nil
                if quantifier.hasMaximum && quantifier.maximum <= 1 {
                    if quantifier.minimum == 0 {
                        var info = atom
                        info.nullable = true
                        try stack[stack.count - 1].addUnquantified(info)
                    } else {
                        try stack[stack.count - 1].addUnquantified(atom)
                    }
                } else {
                    try stack[stack.count - 1].addVariable(atom)
                }
            } else if ch == "^" {
                try flushAtom()
                output.append("\\A")
                index += 1
            } else if ch == "$" {
                try flushAtom()
                output.append("\\z")
                index += 1
            } else if ch == "." {
                try flushAtom()
                output.append("[^\\n]")
                index += 1
                lastAtom = PortablePatternAtomInfo(PortablePatternCharSet.dot())
            } else if ch == "]" {
                throw PortablePatternError.invalid("unmatched ']'")
            } else {
                try flushAtom()
                output.unicodeScalars.append(ch)
                index += 1
                lastAtom = PortablePatternAtomInfo(PortablePatternCharSet.single(ch))
            }
        }
        try flushAtom()
        if stack.count != 1 {
            throw PortablePatternError.invalid("unbalanced '('")
        }
        return output
    }

    private func flushAtom() throws {
        guard let atom = lastAtom else {
            return
        }
        lastAtom = nil
        try stack[stack.count - 1].addUnquantified(atom)
    }

    private func startsWith(_ index: Int, _ prefix: String) -> Bool {
        let scalars = Array(prefix.unicodeScalars)
        if index + scalars.count > chars.count {
            return false
        }
        for offset in 0..<scalars.count where chars[index + offset] != scalars[offset] {
            return false
        }
        return true
    }

    private func consumeLazy(_ start: Int) throws -> Int {
        if start < chars.count && chars[start] == "?" {
            output.append("?")
            return start + 1
        }
        if start < chars.count && chars[start] == "+" {
            throw PortablePatternError.invalid("possessive quantifiers are unsupported")
        }
        return start
    }

    private func parseRepeat(_ start: Int, _ end: Int) -> Int {
        var value = 0
        for cursor in start..<end {
            value = value * 10 + Int(chars[cursor].value - 48)
            if value > 1000 {
                return 1001
            }
        }
        return value
    }

    private func substring(_ start: Int, _ end: Int) -> String {
        var text = ""
        for cursor in start..<end {
            text.unicodeScalars.append(chars[cursor])
        }
        return text
    }

    private func translateQuantifier(_ start: Int) throws -> PortableQuantifier {
        var cursor = start + 1
        let startMin = cursor
        while cursor < chars.count && portableIsAsciiDigit(chars[cursor]) {
            cursor += 1
        }
        if cursor == startMin {
            throw PortablePatternError.invalid("invalid '{' quantifier")
        }
        let minimum = parseRepeat(startMin, cursor)
        var hasMaximum = true
        var maximum = minimum
        if cursor < chars.count && chars[cursor] == "," {
            cursor += 1
            let startMax = cursor
            while cursor < chars.count && portableIsAsciiDigit(chars[cursor]) {
                cursor += 1
            }
            if cursor > startMax {
                maximum = parseRepeat(startMax, cursor)
            } else {
                hasMaximum = false
                maximum = 0
            }
        }
        if cursor >= chars.count || chars[cursor] != "}" {
            throw PortablePatternError.invalid("unterminated '{' quantifier")
        }
        if minimum > 1000 || (hasMaximum && maximum > 1000) {
            throw PortablePatternError.invalid("repeat count exceeds 1000")
        }
        if hasMaximum && maximum < minimum {
            throw PortablePatternError.invalid("invalid repeat range")
        }
        return PortableQuantifier(
            text: substring(start, cursor + 1),
            next: cursor + 1,
            minimum: minimum,
            hasMaximum: hasMaximum,
            maximum: maximum
        )
    }

    private func singleEscape(
        _ scalar: Unicode.Scalar,
        text: String,
        start: Int,
        next: Int
    ) -> PortableTranslation {
        PortableTranslation(
            text: text,
            next: next,
            charset: PortablePatternCharSet.single(scalar),
            single: scalar,
            boundary: false
        )
    }

    private func translateEscape(_ start: Int, inClass: Bool) throws -> PortableTranslation {
        if start + 1 >= chars.count {
            throw PortablePatternError.invalid("trailing backslash")
        }
        let next = chars[start + 1]
        switch next {
        case "d":
            return PortableTranslation(
                text: inClass ? "0-9" : "[0-9]",
                next: start + 2,
                charset: PortablePatternCharSet.predicate("0123456789"),
                single: nil,
                boundary: false
            )
        case "D":
            if inClass {
                throw PortablePatternError.invalid("unsupported negated shorthand inside class")
            }
            return PortableTranslation(
                text: "[^0-9]",
                next: start + 2,
                charset: PortablePatternCharSet.predicate("0123456789", negated: true),
                single: nil,
                boundary: false
            )
        case "w":
            return PortableTranslation(
                text: inClass ? "A-Za-z0-9_" : "[A-Za-z0-9_]",
                next: start + 2,
                charset: PortablePatternCharSet.predicate(portableWordChars),
                single: nil,
                boundary: false
            )
        case "W":
            if inClass {
                throw PortablePatternError.invalid("unsupported negated shorthand inside class")
            }
            return PortableTranslation(
                text: "[^A-Za-z0-9_]",
                next: start + 2,
                charset: PortablePatternCharSet.predicate(portableWordChars, negated: true),
                single: nil,
                boundary: false
            )
        case "s":
            return PortableTranslation(
                text: inClass ? " \\t\\n\\f\\r" : "[ \\t\\n\\f\\r]",
                next: start + 2,
                charset: PortablePatternCharSet.predicate(portableSpaceChars),
                single: nil,
                boundary: false
            )
        case "S":
            if inClass {
                throw PortablePatternError.invalid("unsupported negated shorthand inside class")
            }
            return PortableTranslation(
                text: "[^ \\t\\n\\f\\r]",
                next: start + 2,
                charset: PortablePatternCharSet.predicate(portableSpaceChars, negated: true),
                single: nil,
                boundary: false
            )
        case "b", "B":
            if inClass {
                throw PortablePatternError.invalid("word boundary inside class unsupported")
            }
            return PortableTranslation(
                text: next == "b" ? portableWordBoundary : portableNonWordBoundary,
                next: start + 2,
                charset: PortablePatternCharSet.empty(),
                single: nil,
                boundary: true
            )
        case "n":
            return singleEscape("\n", text: "\\n", start: start, next: start + 2)
        case "r":
            return singleEscape("\r", text: "\\r", start: start, next: start + 2)
        case "t":
            return singleEscape("\t", text: "\\t", start: start, next: start + 2)
        case "f":
            return singleEscape("\u{0C}", text: "\\f", start: start, next: start + 2)
        case "x":
            if start + 4 > chars.count {
                throw PortablePatternError.invalid("invalid hex escape")
            }
            let high = portableHexValue(chars[start + 2])
            let low = portableHexValue(chars[start + 3])
            if high < 0 || low < 0 {
                throw PortablePatternError.invalid("invalid hex escape")
            }
            let value = UInt32((high << 4) | low)
            let scalar = Unicode.Scalar(value)!
            let text = "\\x" + portableScalarText(chars[start + 2]) +
                portableScalarText(chars[start + 3])
            return singleEscape(scalar, text: text, start: start, next: start + 4)
        default:
            if portableIsEscapeAlnum(next) || next == "_" {
                throw PortablePatternError.invalid("unsupported regex escape")
            }
            let text: String
            if inClass {
                if portableContains("[]\\^-", next) {
                    text = "\\" + portableScalarText(next)
                } else {
                    text = portableScalarText(next)
                }
            } else if portableContains(".[]{}()*+?^$|\\", next) {
                text = "\\" + portableScalarText(next)
            } else {
                text = portableScalarText(next)
            }
            return singleEscape(next, text: text, start: start, next: start + 2)
        }
    }

    private func translateClass(_ start: Int) throws -> PortableTranslation {
        var text = "["
        var cursor = start + 1
        let negated = cursor < chars.count && chars[cursor] == "^"
        if negated {
            text.append("^")
            cursor += 1
        }
        var content = false
        var accumulated = PortablePatternCharSet.empty()
        var previous: PortableTranslation?
        while cursor < chars.count {
            let ch = chars[cursor]
            if ch == "]" {
                if !content {
                    throw PortablePatternError.invalid("empty character class")
                }
                text.append("]")
                if negated {
                    accumulated.negate()
                }
                return PortableTranslation(
                    text: text,
                    next: cursor + 1,
                    charset: accumulated,
                    single: nil,
                    boundary: false
                )
            }
            if ch == "-" && previous != nil && cursor + 1 < chars.count
                && chars[cursor + 1] != "]" {
                let nextCh = chars[cursor + 1]
                let high: Unicode.Scalar
                let highText: String
                if nextCh == "\\" {
                    let escaped = try translateEscape(cursor + 1, inClass: true)
                    guard let escapedSingle = escaped.single else {
                        throw PortablePatternError.invalid("unsupported character class range")
                    }
                    high = escapedSingle
                    highText = escaped.text
                    cursor = escaped.next
                } else {
                    high = nextCh
                    highText = portableScalarText(nextCh)
                    cursor += 2
                }
                guard let low = previous?.single else {
                    throw PortablePatternError.invalid("unsupported character class range")
                }
                if high.value < low.value {
                    throw PortablePatternError.invalid("invalid character class range")
                }
                text.append("-")
                text.append(highText)
                try accumulated.addRange(low: low.value, high: high.value)
                previous = nil
                content = true
                continue
            }
            let atom: PortableTranslation
            if ch == "\\" {
                atom = try translateEscape(cursor, inClass: true)
                cursor = atom.next
            } else if ch == "[" {
                atom = PortableTranslation(
                    text: "\\[",
                    next: cursor + 1,
                    charset: PortablePatternCharSet.single("["),
                    single: "[",
                    boundary: false
                )
                cursor += 1
            } else {
                let scalarText = portableScalarText(ch)
                atom = PortableTranslation(
                    text: scalarText,
                    next: cursor + 1,
                    charset: PortablePatternCharSet.single(ch),
                    single: ch,
                    boundary: false
                )
                cursor += 1
            }
            text.append(atom.text)
            accumulated.union(atom.charset)
            previous = atom
            content = true
        }
        throw PortablePatternError.invalid("unterminated character class")
    }
}
