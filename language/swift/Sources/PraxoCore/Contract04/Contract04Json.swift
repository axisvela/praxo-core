import Foundation

public struct Contract04JsonException: Error, CustomStringConvertible {
    public let code: String
    public let message: String

    public init(_ code: String, _ message: String) {
        self.code = code
        self.message = message
    }

    public var description: String { "\(code): \(message)" }
}

public enum Contract04Json {
    public static let maxInputBytes = 1 << 20
    public static let maxDepth = 128

    public static func parseDocument(_ data: Data) throws -> [String: Any] {
        let value = try parseAny(Array(data))
        guard let object = value as? [String: Any] else {
            throw Contract04JsonException("CONFIG_JSON_NOT_OBJECT",
                                          "configuration must be a JSON object")
        }
        return object
    }

    public static func parseDocument(_ text: String) throws -> [String: Any] {
        try parseDocument(Data(text.utf8))
    }

    public static func parseAny(_ bytes: [UInt8]) throws -> Any {
        if bytes.count > maxInputBytes {
            throw Contract04JsonException("CONFIG_JSON_TOO_LARGE",
                                          "configuration exceeds the input limit")
        }
        guard String(data: Data(bytes), encoding: .utf8) != nil else {
            throw Contract04JsonException("CONFIG_JSON_INVALID_UTF8",
                                          "input is not valid UTF-8")
        }
        var parser = StrictJsonParser(bytes: bytes)
        return try parser.parseRoot()
    }

    public static func parseAny(_ text: String) throws -> Any {
        try parseAny(Array(text.utf8))
    }

    public static func deepCopy(_ value: Any?) -> Any? {
        guard let value = value else { return nil }
        if value is NSNull { return NSNull() }
        if let object = value as? [String: Any] {
            var out: [String: Any] = [:]
            for (key, item) in object {
                out[key] = deepCopy(item) ?? NSNull()
            }
            return out
        }
        if let array = value as? [Any] {
            return array.map { deepCopy($0) ?? NSNull() }
        }
        return value
    }

    public static func deepCopyDictionary(_ value: [String: Any]) -> [String: Any] {
        deepCopy(value) as? [String: Any] ?? [:]
    }

    public static func deepUpdate(_ target: inout [String: Any], _ patch: [String: Any]) {
        for (key, value) in patch {
            if let nestedPatch = value as? [String: Any],
               var existing = target[key] as? [String: Any] {
                deepUpdate(&existing, nestedPatch)
                target[key] = existing
            } else {
                target[key] = deepCopy(value) ?? NSNull()
            }
        }
    }

    public static func equals(_ left: Any?, _ right: Any?) -> Bool {
        if left == nil || right == nil {
            return left == nil && right == nil
        }
        guard let left = left, let right = right else { return false }
        if left is NSNull || right is NSNull {
            return left is NSNull && right is NSNull
        }
        if isBool(left) || isBool(right) {
            return boolValue(left) == boolValue(right) && isBool(left) == isBool(right)
        }
        if let leftNumber = numericValue(left), let rightNumber = numericValue(right) {
            return leftNumber == rightNumber
        }
        if let left = left as? [String: Any], let right = right as? [String: Any] {
            if left.count != right.count { return false }
            for (key, value) in left {
                guard let other = right[key], equals(value, other) else { return false }
            }
            return true
        }
        if let left = left as? [Any], let right = right as? [Any] {
            if left.count != right.count { return false }
            for index in left.indices where !equals(left[index], right[index]) {
                return false
            }
            return true
        }
        if let left = left as? String, let right = right as? String {
            return left == right
        }
        return false
    }

    public static func isBool(_ value: Any?) -> Bool {
        if value is Bool { return true }
        if let number = value as? NSNumber {
            return String(cString: number.objCType) == "c"
        }
        return false
    }

    public static func boolValue(_ value: Any?) -> Bool? {
        guard let value = value else { return nil }
        if let bool = value as? Bool { return bool }
        if let number = value as? NSNumber, String(cString: number.objCType) == "c" {
            return number.boolValue
        }
        return nil
    }

    public static func intValue(_ value: Any?) -> Int? {
        guard let value = value else { return nil }
        if isBool(value) { return nil }
        if let int = value as? Int { return int }
        if let number = value as? NSNumber {
            let type = String(cString: number.objCType)
            if type == "d" || type == "f" { return nil }
            let double = number.doubleValue
            if double.isFinite && double.rounded() == double &&
                double >= Double(Int.min) && double <= Double(Int.max) {
                return Int(double)
            }
        }
        return nil
    }

    static func numericValue(_ value: Any) -> Double? {
        if isBool(value) { return nil }
        if let int = value as? Int { return Double(int) }
        if let double = value as? Double { return double }
        if let number = value as? NSNumber { return number.doubleValue }
        return nil
    }
}

private struct StrictJsonParser {
    let bytes: [UInt8]
    var position = 0

    init(bytes: [UInt8]) {
        self.bytes = bytes
    }

    func invalid(_ message: String = "configuration is not valid JSON") -> Contract04JsonException {
        Contract04JsonException("CONFIG_JSON_INVALID", message)
    }

    func isSpace(_ byte: UInt8) -> Bool {
        byte == 32 || byte == 9 || byte == 10 || byte == 13
    }

    mutating func skipSpace() {
        while position < bytes.count && isSpace(bytes[position]) {
            position += 1
        }
    }

    mutating func parseRoot() throws -> Any {
        skipSpace()
        let value = try parseValue(depth: 0)
        skipSpace()
        if position != bytes.count {
            throw Contract04JsonException("CONFIG_JSON_TRAILING",
                                          "trailing data after JSON value")
        }
        return value
    }

    mutating func parseValue(depth: Int) throws -> Any {
        if depth > Contract04Json.maxDepth {
            throw invalid("maximum nesting depth exceeded")
        }
        skipSpace()
        guard position < bytes.count else { throw invalid("unexpected end of input") }
        let byte = bytes[position]
        if byte == 123 { return try parseObject(depth: depth + 1) }
        if byte == 91 { return try parseArray(depth: depth + 1) }
        if byte == 34 { return try parseString() }
        if byte == 116 { try parseLiteral("true"); return true }
        if byte == 102 { try parseLiteral("false"); return false }
        if byte == 110 { try parseLiteral("null"); return NSNull() }
        if byte == 45 || (byte >= 48 && byte <= 57) { return try parseNumber() }
        throw invalid("unexpected character in JSON input")
    }

    mutating func parseLiteral(_ literal: String) throws {
        let target = Array(literal.utf8)
        guard position + target.count <= bytes.count else { throw invalid("invalid literal") }
        for index in target.indices where bytes[position + index] != target[index] {
            throw invalid("invalid literal")
        }
        position += target.count
    }

    mutating func parseObject(depth: Int) throws -> [String: Any] {
        position += 1
        var out: [String: Any] = [:]
        skipSpace()
        if position < bytes.count && bytes[position] == 125 {
            position += 1
            return out
        }
        while true {
            skipSpace()
            guard position < bytes.count, bytes[position] == 34 else {
                throw invalid("object key must be a string")
            }
            let key = try parseString()
            if out[key] != nil {
                throw Contract04JsonException("CONFIG_JSON_DUPLICATE_KEY",
                                              "duplicate JSON object key")
            }
            skipSpace()
            guard position < bytes.count, bytes[position] == 58 else {
                throw invalid("expected colon after object key")
            }
            position += 1
            out[key] = try parseValue(depth: depth)
            skipSpace()
            guard position < bytes.count else { throw invalid("unterminated object") }
            let separator = bytes[position]
            position += 1
            if separator == 125 { return out }
            if separator != 44 { throw invalid("expected comma or object end") }
        }
    }

    mutating func parseArray(depth: Int) throws -> [Any] {
        position += 1
        var out: [Any] = []
        skipSpace()
        if position < bytes.count && bytes[position] == 93 {
            position += 1
            return out
        }
        while true {
            out.append(try parseValue(depth: depth))
            skipSpace()
            guard position < bytes.count else { throw invalid("unterminated array") }
            let separator = bytes[position]
            position += 1
            if separator == 93 { return out }
            if separator != 44 { throw invalid("expected comma or array end") }
        }
    }

    mutating func parseHex4() throws -> Int {
        guard position + 4 <= bytes.count else { throw invalid("invalid unicode escape") }
        var value = 0
        for _ in 0..<4 {
            let byte = bytes[position]
            position += 1
            let digit: Int
            if byte >= 48 && byte <= 57 {
                digit = Int(byte - 48)
            } else if byte >= 65 && byte <= 70 {
                digit = Int(byte - 65 + 10)
            } else if byte >= 97 && byte <= 102 {
                digit = Int(byte - 97 + 10)
            } else {
                throw invalid("invalid unicode escape")
            }
            value = value * 16 + digit
        }
        return value
    }

    mutating func parseString() throws -> String {
        position += 1
        var output: [UInt8] = []
        while position < bytes.count {
            let byte = bytes[position]
            position += 1
            if byte == 34 {
                guard let text = String(bytes: output, encoding: .utf8) else {
                    throw invalid("invalid UTF-8 in string")
                }
                return text
            }
            if byte == 92 {
                guard position < bytes.count else { throw invalid("unterminated escape") }
                let escape = bytes[position]
                position += 1
                switch escape {
                case 34: output.append(34)
                case 92: output.append(92)
                case 47: output.append(47)
                case 98: output.append(8)
                case 102: output.append(12)
                case 110: output.append(10)
                case 114: output.append(13)
                case 116: output.append(9)
                case 117:
                    var code = try parseHex4()
                    if code >= 0xD800 && code <= 0xDBFF {
                        guard position + 2 <= bytes.count,
                              bytes[position] == 92, bytes[position + 1] == 117 else {
                            throw invalid("unpaired surrogate")
                        }
                        position += 2
                        let low = try parseHex4()
                        guard low >= 0xDC00 && low <= 0xDFFF else {
                            throw invalid("unpaired surrogate")
                        }
                        code = 0x10000 + ((code - 0xD800) << 10) + (low - 0xDC00)
                    } else if code >= 0xDC00 && code <= 0xDFFF {
                        throw invalid("unpaired surrogate")
                    }
                    guard let scalar = Unicode.Scalar(code) else {
                        throw invalid("invalid unicode escape")
                    }
                    output.append(contentsOf: String(scalar).utf8)
                default:
                    throw invalid("invalid escape sequence")
                }
                continue
            }
            if byte < 0x20 { throw invalid("unescaped control character") }
            output.append(byte)
        }
        throw invalid("unterminated string")
    }

    mutating func parseNumber() throws -> Any {
        let start = position
        if bytes[position] == 45 { position += 1 }
        guard position < bytes.count else { throw invalid("invalid number") }
        if bytes[position] == 48 {
            position += 1
            if position < bytes.count, bytes[position] >= 48, bytes[position] <= 57 {
                throw invalid("invalid number")
            }
        } else if bytes[position] >= 49 && bytes[position] <= 57 {
            position += 1
            while position < bytes.count, bytes[position] >= 48, bytes[position] <= 57 {
                position += 1
            }
        } else {
            throw invalid("invalid number")
        }
        var isFloat = false
        if position < bytes.count && bytes[position] == 46 {
            isFloat = true
            position += 1
            guard position < bytes.count, bytes[position] >= 48, bytes[position] <= 57 else {
                throw invalid("invalid fraction")
            }
            while position < bytes.count, bytes[position] >= 48, bytes[position] <= 57 {
                position += 1
            }
        }
        if position < bytes.count && (bytes[position] == 101 || bytes[position] == 69) {
            isFloat = true
            position += 1
            if position < bytes.count && (bytes[position] == 43 || bytes[position] == 45) {
                position += 1
            }
            guard position < bytes.count, bytes[position] >= 48, bytes[position] <= 57 else {
                throw invalid("invalid exponent")
            }
            while position < bytes.count, bytes[position] >= 48, bytes[position] <= 57 {
                position += 1
            }
        }
        let token = String(decoding: bytes[start..<position], as: UTF8.self)
        if !isFloat {
            guard let integer = Int(token),
                  integer >= -9007199254740991, integer <= 9007199254740991 else {
                throw invalid("integer exceeds exact JSON range")
            }
            return integer
        }
        guard let value = Double(token), value.isFinite else {
            throw invalid("non-finite number is not allowed")
        }
        return value
    }
}

public enum Contract04Sha256 {
    private static let k: [UInt32] = [
        0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5,
        0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
        0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3,
        0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
        0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc,
        0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
        0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7,
        0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
        0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13,
        0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
        0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3,
        0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
        0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5,
        0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
        0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208,
        0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
    ]

    private static func rotr(_ value: UInt32, _ bits: UInt32) -> UInt32 {
        (value >> bits) | (value << (32 - bits))
    }

    public static func hex(_ bytes: [UInt8]) -> String {
        var padded = bytes
        padded.append(0x80)
        while padded.count % 64 != 56 {
            padded.append(0)
        }
        let bitLength = UInt64(bytes.count) * 8
        for shift in stride(from: 56, through: 0, by: -8) {
            padded.append(UInt8((bitLength >> UInt64(shift)) & 0xFF))
        }
        var state: [UInt32] = [
            0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
            0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19,
        ]
        var w = [UInt32](repeating: 0, count: 64)
        var offset = 0
        while offset < padded.count {
            for index in 0..<16 {
                let base = offset + index * 4
                w[index] = (UInt32(padded[base]) << 24) |
                    (UInt32(padded[base + 1]) << 16) |
                    (UInt32(padded[base + 2]) << 8) |
                    UInt32(padded[base + 3])
            }
            for index in 16..<64 {
                let s0 = rotr(w[index - 15], 7) ^ rotr(w[index - 15], 18) ^ (w[index - 15] >> 3)
                let s1 = rotr(w[index - 2], 17) ^ rotr(w[index - 2], 19) ^ (w[index - 2] >> 10)
                w[index] = w[index - 16] &+ s0 &+ w[index - 7] &+ s1
            }
            var a = state[0]
            var b = state[1]
            var c = state[2]
            var d = state[3]
            var e = state[4]
            var f = state[5]
            var g = state[6]
            var h = state[7]
            for index in 0..<64 {
                let s1 = rotr(e, 6) ^ rotr(e, 11) ^ rotr(e, 25)
                let ch = (e & f) ^ ((~e) & g)
                let temp1 = h &+ s1 &+ ch &+ k[index] &+ w[index]
                let s0 = rotr(a, 2) ^ rotr(a, 13) ^ rotr(a, 22)
                let maj = (a & b) ^ (a & c) ^ (b & c)
                let temp2 = s0 &+ maj
                h = g
                g = f
                f = e
                e = d &+ temp1
                d = c
                c = b
                b = a
                a = temp1 &+ temp2
            }
            state[0] = state[0] &+ a
            state[1] = state[1] &+ b
            state[2] = state[2] &+ c
            state[3] = state[3] &+ d
            state[4] = state[4] &+ e
            state[5] = state[5] &+ f
            state[6] = state[6] &+ g
            state[7] = state[7] &+ h
            offset += 64
        }
        return state.map { String(format: "%08x", $0) }.joined()
    }

    public static func hex(_ string: String) -> String {
        hex(Array(string.utf8))
    }
}
