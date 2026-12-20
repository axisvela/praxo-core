import XCTest
@testable import PraxoCore

final class JsonSchemaPortableTests: XCTestCase {
    private func patternErrors(_ pattern: String, _ value: String) -> [ValidationError] {
        let schema: [String: Any] = ["type": "string", "pattern": pattern]
        return JsonSchema.validate(schema, value)
    }

    private func assertValid(_ pattern: String, _ value: String) {
        XCTAssertTrue(
            patternErrors(pattern, value).isEmpty,
            "expected match: pattern=\(pattern) value=\(value)"
        )
    }

    private func assertNotMatched(_ pattern: String, _ value: String) {
        let errors = patternErrors(pattern, value)
        XCTAssertEqual(errors.count, 1, "expected mismatch: pattern=\(pattern)")
        XCTAssertTrue(errors.first?.message.contains("not matched") ?? false)
    }

    private func assertInvalidPattern(_ pattern: String) {
        let errors = patternErrors(pattern, "aaaa")
        XCTAssertEqual(errors.count, 1, "expected invalid pattern: \(pattern)")
        XCTAssertEqual(errors.first?.path, "$")
        XCTAssertTrue(errors.first?.message.hasPrefix("invalid pattern") ?? false)
    }

    func testPortablePatternSemantics() {
        assertValid(#"^a+$"#, "aaa")
        assertNotMatched(#"^a+$"#, "b")
        assertNotMatched(#"^a+$"#, "aaa\n")
        assertValid(#"^a$"#, "a")
        assertNotMatched(#"^a$"#, "a\n")
        assertValid(#"a$"#, "ba")
        assertNotMatched(#"a$"#, "a\n")
        assertValid(#"^a"#, "ab")
        assertNotMatched(#"^a"#, "ba")

        assertValid(#"^.$"#, "\u{1F600}")
        assertNotMatched(#"^.$"#, "\n")
        assertValid(#"^..$"#, "\u{00E9}\u{4F60}")

        assertValid(#"^\d+$"#, "123")
        assertNotMatched(#"^\d+$"#, "\u{0663}")
        assertValid(#"^\w+$"#, "abc_1")
        assertNotMatched(#"^\w+$"#, "caf\u{00E9}")
        assertValid(#"^\W+$"#, "\u{00E9}\u{4F60}")
        assertNotMatched(#"^\W+$"#, "a")
        assertValid(#"^\s+$"#, " \t\n\u{0C}\r")
        assertNotMatched(#"^\s+$"#, "\u{00A0}")
        assertValid(#"^\bfoo\b$"#, "foo")
        assertNotMatched(#"^\bfoo\b$"#, "\u{00E9}foo")

        assertValid("^\u{00E9}$", "\u{00E9}")
        assertNotMatched("^\u{00E9}$", "e")
        assertValid("^[\u{00E9}]$", "\u{00E9}")
        assertValid("^[\u{03B1}-\u{03C9}]$", "\u{03B2}")
        assertValid("^[^a]$", "\u{00E9}")
        assertNotMatched("^[^a]$", "a")
        assertValid(#"^\x41$"#, "A")
        assertValid(#"^a\.b$"#, "a.b")
        assertNotMatched(#"^a\.b$"#, "axb")

        assertValid(#"^a+?$"#, "aaa")
        assertValid(#"^a{2,3}?$"#, "aa")
        assertNotMatched(#"^a{2,3}?$"#, "aaaa")
        assertValid(#"^a{2,}$"#, "aaaa")
        assertValid(#"^a{1,1000}$"#, String(repeating: "a", count: 1000))
        assertValid(#"^a+a+a+b$"#, "aaab")

        let accepted: [(String, String)] = [
            (#"^[a-z][a-z0-9-]*(\.[a-z0-9][a-z0-9-]*)+\.v[0-9]+$"#, "com.example.echo.v1"),
            (#"^[0-9]+\.[0-9]+\.[0-9]+$"#, "1.2.3"),
            (#"^[A-Za-z_][A-Za-z0-9_]*$"#, "API_KEY_1"),
            (#"^https?://"#, "https://example.com"),
            (#"^(foo|bar)+$"#, "foobar"),
            (#"^(ab+c)+$"#, "abbcabc"),
            (#"^[a-z]+([0-9]+)?$"#, "abc123"),
            (#"^[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}$"#, "a.b+tag@example.com"),
            (#"^\d{4}-\d{2}-\d{2}$"#, "2026-12-18"),
        ]
        for (pattern, value) in accepted {
            assertValid(pattern, value)
        }
    }

    func testPortablePatternRejections() {
        let pathological = [
            #"(a+)+$"#, #"(a*)*"#, #"(a|a)+$"#, #"(a|aa)+$"#, #"(a?)+"#,
            #"(\w+|\d+)+$"#, #"a+a+a+a+b"#, #"(a{2,3})+"#,
            String(repeating: "(", count: 40) + "a" +
                String(repeating: ")", count: 40),
        ]
        for pattern in pathological {
            assertInvalidPattern(pattern)
        }
        let unsupported = [
            #"a(?=b)"#, #"(?!a)"#, #"(?<=a)b"#, #"(?<!a)b"#, #"(a)\1"#,
            #"(?i)a"#, #"(?P<name>a)"#, #"[[:alpha:]]"#, #"a++"#, #"a*+"#,
            #"\q"#, #"\p{L}"#, #"\P{L}"#, #"\A"#, #"a\z"#, #"\v"#, #"\a"#,
            #"\x{41}"#, #"a{1001}"#, #"a**"#, #"(?:a"#, #"a)"#, #"[abc"#,
            #"[]"#, #"[^]"#, #"(a|"#, "\\", #"[\D]"#, #"[\b]"#, #"a{3,2}"#,
            #"a{,2}"#,
        ]
        for pattern in unsupported {
            assertInvalidPattern(pattern)
        }
    }

    func testSchemaShapeAndEdges() {
        let maxZero: [String: Any] = ["type": "number", "maximum": 0]
        XCTAssertTrue(JsonSchema.validate(maxZero, 5).isEmpty)
        let bareEnum: [String: Any] = ["enum": ["a"]]
        XCTAssertTrue(JsonSchema.validate(bareEnum, "a").isEmpty)
        XCTAssertEqual(JsonSchema.validate(bareEnum, "b").count, 1)
        let numericEnum: [String: Any] = ["enum": [1]]
        XCTAssertTrue(JsonSchema.validate(numericEnum, 1.0).isEmpty)
        XCTAssertEqual(JsonSchema.validate(numericEnum, true).count, 1)
        let unicodeLength: [String: Any] = [
            "type": "string", "minLength": 2, "maxLength": 2,
        ]
        XCTAssertTrue(JsonSchema.validate(unicodeLength, "\u{4F60}\u{597D}").isEmpty)
        XCTAssertEqual(JsonSchema.validate(unicodeLength, "\u{1F600}").count, 1)

        let invalidShapes: [(String, Any)] = [
            ("[]", [] as [Any]),
            ("type", ["type": 42]),
            ("required", ["required": true]),
            ("properties", ["properties": [Any]()]),
            ("items", ["items": false]),
            ("minimum", ["minimum": "x"]),
            ("minimum bool", ["minimum": true]),
            ("maxLength", ["maxLength": "x"]),
            ("minLength frac", ["minLength": 1.5]),
            ("enum", ["enum": [String: Any]()]),
            ("pattern", ["pattern": 42]),
            ("nested", ["properties": ["absent": ["type": 42]]]),
        ]
        for (label, schema) in invalidShapes {
            let errors = JsonSchema.validate(schema, NSNull())
            XCTAssertEqual(errors.count, 1, "malformed schema accepted: \(label)")
            XCTAssertEqual(errors.first?.path, "$")
            XCTAssertTrue(errors.first?.message.contains("schema") ?? false)
        }
    }
}
