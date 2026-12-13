import Foundation

struct PortableSharedParseFailure: Error {
    let code: String
    let message: String
}

struct PortableSharedScanner {
    private let bytes: [UInt8]
    private var position = 0
    private(set) var rootIsObject = false

    init(_ text: String) {
        bytes = Array(text.utf8)
    }

    mutating func scanRoot() throws {
        skipWhitespace()
        guard position < bytes.count else {
            throw PortableSharedParseFailure(code: "CONFIG_JSON_INVALID", message: "configuration is not valid JSON")
        }
        rootIsObject = bytes[position] == 0x7B
        try scanValue(depth: 0)
        skipWhitespace()
        guard position == bytes.count else {
            throw PortableSharedParseFailure(code: "CONFIG_JSON_TRAILING", message: "configuration has trailing data")
        }
    }

    private mutating func scanValue(depth: Int) throws {
        skipWhitespace()
        guard position < bytes.count else { throw invalid() }
        switch bytes[position] {
        case 0x22:
            _ = try scanString()
        case 0x7B:
            try scanObject(depth: depth + 1)
        case 0x5B:
            try scanArray(depth: depth + 1)
        case 0x74:
            try match("true")
        case 0x66:
            try match("false")
        case 0x6E:
            try match("null")
        default:
            try scanNumber()
        }
    }

    private mutating func scanObject(depth: Int) throws {
        if depth > PortableSharedConfig.maxDepth {
            throw PortableSharedParseFailure(code: "CONFIG_JSON_TOO_DEEP", message: "configuration exceeds the nesting limit")
        }
        position += 1
        var keys = Set<String>()
        skipWhitespace()
        if position < bytes.count, bytes[position] == 0x7D {
            position += 1
            return
        }
        while true {
            skipWhitespace()
            let key = try scanString()
            guard keys.insert(key).inserted else {
                throw PortableSharedParseFailure(code: "CONFIG_JSON_DUPLICATE_KEY", message: "duplicate JSON key")
            }
            skipWhitespace()
            guard position < bytes.count, bytes[position] == 0x3A else { throw invalid() }
            position += 1
            try scanValue(depth: depth)
            skipWhitespace()
            guard position < bytes.count else { throw invalid() }
            if bytes[position] == 0x2C {
                position += 1
                continue
            }
            if bytes[position] == 0x7D {
                position += 1
                return
            }
            throw invalid()
        }
    }

    private mutating func scanArray(depth: Int) throws {
        if depth > PortableSharedConfig.maxDepth {
            throw PortableSharedParseFailure(code: "CONFIG_JSON_TOO_DEEP", message: "configuration exceeds the nesting limit")
        }
        position += 1
        skipWhitespace()
        if position < bytes.count, bytes[position] == 0x5D {
            position += 1
            return
        }
        while true {
            try scanValue(depth: depth)
            skipWhitespace()
            guard position < bytes.count else { throw invalid() }
            if bytes[position] == 0x2C {
                position += 1
                continue
            }
            if bytes[position] == 0x5D {
                position += 1
                return
            }
            throw invalid()
        }
    }

    private mutating func scanString() throws -> String {
        guard position < bytes.count, bytes[position] == 0x22 else { throw invalid() }
        position += 1
        var output: [UInt8] = []
        while position < bytes.count {
            let byte = bytes[position]
            position += 1
            if byte == 0x22 {
                return String(decoding: output, as: UTF8.self)
            }
            if byte < 0x20 { throw invalid() }
            if byte != 0x5C {
                output.append(byte)
                continue
            }
            guard position < bytes.count else { throw invalid() }
            let escape = bytes[position]
            position += 1
            switch escape {
            case 0x22: output.append(0x22)
            case 0x5C: output.append(0x5C)
            case 0x2F: output.append(0x2F)
            case 0x62: output.append(0x08)
            case 0x66: output.append(0x0C)
            case 0x6E: output.append(0x0A)
            case 0x72: output.append(0x0D)
            case 0x74: output.append(0x09)
            case 0x75:
                let scalar = try scanUnicodeEscape()
                output.append(contentsOf: Array(String(scalar).utf8))
            default:
                throw invalid()
            }
        }
        throw invalid()
    }

    private mutating func scanUnicodeEscape() throws -> Unicode.Scalar {
        guard position + 4 <= bytes.count else { throw invalid() }
        let hex = bytes[position..<position + 4]
        guard hex.allSatisfy(portableSharedIsHex) else { throw invalid() }
        position += 4
        let value = UInt32(String(decoding: hex, as: UTF8.self), radix: 16) ?? 0
        if value >= 0xD800, value <= 0xDBFF {
            guard position + 6 <= bytes.count,
                  bytes[position] == 0x5C,
                  bytes[position + 1] == 0x75 else { throw invalid() }
            let lowHex = bytes[position + 2..<position + 6]
            guard lowHex.allSatisfy(portableSharedIsHex) else { throw invalid() }
            position += 6
            let low = UInt32(String(decoding: lowHex, as: UTF8.self), radix: 16) ?? 0
            guard low >= 0xDC00, low <= 0xDFFF else { throw invalid() }
            let combined = 0x10000 + ((value - 0xD800) << 10) + (low - 0xDC00)
            guard let scalar = Unicode.Scalar(combined) else { throw invalid() }
            return scalar
        }
        guard value < 0xD800 || value > 0xDFFF, let scalar = Unicode.Scalar(value) else {
            throw invalid()
        }
        return scalar
    }

    private mutating func scanNumber() throws {
        let start = position
        if position < bytes.count, bytes[position] == 0x2D {
            position += 1
        }
        guard position < bytes.count else { throw invalid() }
        if bytes[position] == 0x30 {
            position += 1
            if position < bytes.count, portableSharedIsDigit(bytes[position]) { throw invalid() }
        } else {
            guard portableSharedIsDigit(bytes[position]) else { throw invalid() }
            while position < bytes.count, portableSharedIsDigit(bytes[position]) {
                position += 1
            }
        }
        if position < bytes.count, bytes[position] == 0x2E {
            position += 1
            guard position < bytes.count, portableSharedIsDigit(bytes[position]) else { throw invalid() }
            while position < bytes.count, portableSharedIsDigit(bytes[position]) {
                position += 1
            }
        }
        if position < bytes.count, bytes[position] == 0x65 || bytes[position] == 0x45 {
            position += 1
            if position < bytes.count, bytes[position] == 0x2B || bytes[position] == 0x2D {
                position += 1
            }
            guard position < bytes.count, portableSharedIsDigit(bytes[position]) else { throw invalid() }
            while position < bytes.count, portableSharedIsDigit(bytes[position]) {
                position += 1
            }
        }
        guard position > start else { throw invalid() }
    }

    private mutating func match(_ literal: String) throws {
        let target = Array(literal.utf8)
        guard position + target.count <= bytes.count,
              Array(bytes[position..<position + target.count]) == target else {
            throw invalid()
        }
        position += target.count
    }

    private mutating func skipWhitespace() {
        while position < bytes.count, portableSharedIsSpace(bytes[position]) {
            position += 1
        }
    }

    private func invalid() -> PortableSharedParseFailure {
        PortableSharedParseFailure(code: "CONFIG_JSON_INVALID", message: "configuration is not valid JSON")
    }
}

private func portableSharedIsSpace(_ byte: UInt8) -> Bool {
    byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D
}

private func portableSharedIsDigit(_ byte: UInt8) -> Bool {
    byte >= 0x30 && byte <= 0x39
}

private func portableSharedIsHex(_ byte: UInt8) -> Bool {
    portableSharedIsDigit(byte) || (byte >= 0x61 && byte <= 0x66) || (byte >= 0x41 && byte <= 0x46)
}

