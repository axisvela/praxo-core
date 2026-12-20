import Foundation

enum PortablePattern {
    static let profile = "praxo-re2-portable-v1"

    static func matches(pattern: String, text: String) throws -> Bool {
        let translated = try PortablePatternTranslator(pattern).run()
        let regex = try NSRegularExpression(pattern: translated)
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.firstMatch(in: text, range: range) != nil
    }
}
