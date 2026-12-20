#if canImport(CoreFoundation)
import CoreFoundation
#endif
import Foundation

public struct ValidationError {
    public let path: String
    public let message: String

    public init(path: String, message: String) {
        self.path = path
        self.message = message
    }
}

public enum JsonSchema {
    public static func validate(_ schema: Any?, _ data: Any?) -> [ValidationError] {
        if let message = schemaShapeError(schema, depth: 0) {
            return [ValidationError(path: "$", message: message)]
        }
        var errors: [ValidationError] = []
        visit(schema as? [String: Any] ?? [:], data, "$", &errors)
        return errors
    }

    private static func schemaShapeError(_ raw: Any?, depth: Int) -> String? {
        if raw == nil || raw is NSNull {
            return nil
        }
        if depth > 64 {
            return "schema nesting exceeds capacity"
        }
        guard let schema = raw as? [String: Any] else {
            return "schema must be an object"
        }
        for keyword in ["type", "pattern", "description"] {
            if let value = schema[keyword], !(value is NSNull), !(value is String) {
                return "invalid schema \(keyword)"
            }
        }
        if let properties = schema["properties"], !(properties is NSNull) {
            guard let children = properties as? [String: Any] else {
                return "invalid schema properties"
            }
            for (_, child) in children {
                if child is NSNull {
                    continue
                }
                if !(child is [String: Any]) {
                    return "invalid schema property"
                }
                if let message = schemaShapeError(child, depth: depth + 1) {
                    return message
                }
            }
        }
        if let items = schema["items"], !(items is NSNull) {
            guard items is [String: Any] else {
                return "invalid schema items"
            }
            if let message = schemaShapeError(items, depth: depth + 1) {
                return message
            }
        }
        if let required = schema["required"], !(required is NSNull) {
            guard let values = required as? [Any],
                  values.allSatisfy({ $0 is String }) else {
                return "invalid schema required"
            }
        }
        if let values = schema["enum"], !(values is NSNull), !(values is [Any]) {
            return "invalid schema enum"
        }
        for keyword in ["minLength", "maxLength"] {
            if let value = schema[keyword], !(value is NSNull) {
                guard let number = value as? NSNumber, !isBoolean(number),
                      number.doubleValue.isFinite,
                      number.doubleValue.truncatingRemainder(dividingBy: 1) == 0 else {
                    return "invalid schema \(keyword)"
                }
            }
        }
        for keyword in ["minimum", "maximum"] {
            if let value = schema[keyword], !(value is NSNull) {
                guard let number = value as? NSNumber, !isBoolean(number),
                      number.doubleValue.isFinite else {
                    return "invalid schema \(keyword)"
                }
            }
        }
        return nil
    }

    private static func visit(
        _ schema: [String: Any],
        _ data: Any?,
        _ path: String,
        _ errors: inout [ValidationError]
    ) {
        let kind = schema["type"] as? String ?? ""
        if data == nil || (data as? NSNull) != nil {
            if !kind.isEmpty {
                errors.append(ValidationError(path: path, message: "expected \(kind), got null"))
            } else {
                checkEnum(schema, data ?? NSNull(), path, &errors)
            }
            return
        }
        switch kind {
        case "object":
            visitObject(schema, data, path, &errors)
            checkEnum(schema, data, path, &errors)
        case "array":
            visitArray(schema, data, path, &errors)
            checkEnum(schema, data, path, &errors)
        case "string":
            visitString(schema, data, path, &errors)
        case "number", "integer":
            visitNumber(schema, kind, data, path, &errors)
        case "boolean":
            visitBoolean(schema, data, path, &errors)
        case "":
            checkEnum(schema, data, path, &errors)
        default:
            break
        }
    }

    private static func visitObject(
        _ schema: [String: Any],
        _ data: Any?,
        _ path: String,
        _ errors: inout [ValidationError]
    ) {
        guard let object = data as? [String: Any] else {
            errors.append(ValidationError(path: path, message: "expected object"))
            return
        }
        if let required = schema["required"] as? [Any] {
            for item in required {
                if let name = item as? String, object[name] == nil {
                    errors.append(ValidationError(
                        path: "\(path).\(name)",
                        message: "required field missing"
                    ))
                }
            }
        }
        if let properties = schema["properties"] as? [String: Any] {
            for (name, child) in properties {
                if let value = object[name], let child = child as? [String: Any] {
                    visit(child, value, "\(path).\(name)", &errors)
                }
            }
        }
    }

    private static func visitArray(
        _ schema: [String: Any],
        _ data: Any?,
        _ path: String,
        _ errors: inout [ValidationError]
    ) {
        guard let array = data as? [Any] else {
            errors.append(ValidationError(path: path, message: "expected array"))
            return
        }
        if let items = schema["items"] as? [String: Any] {
            for (index, value) in array.enumerated() {
                visit(items, value, "\(path)[\(index)]", &errors)
            }
        }
    }

    private static func visitString(
        _ schema: [String: Any],
        _ data: Any?,
        _ path: String,
        _ errors: inout [ValidationError]
    ) {
        guard let text = data as? String else {
            errors.append(ValidationError(path: path, message: "expected string"))
            return
        }
        let length = text.unicodeScalars.count
        let min = schemaNumber(schema, "minLength")?.intValue ?? 0
        let max = schemaNumber(schema, "maxLength")?.intValue ?? 0
        if min > 0 && length < min {
            errors.append(ValidationError(path: path, message: "min length \(min), got \(length)"))
        }
        if max > 0 && length > max {
            errors.append(ValidationError(path: path, message: "max length \(max), got \(length)"))
        }
        if let pattern = schema["pattern"] as? String {
            do {
                let matched = try PortablePattern.matches(pattern: pattern, text: text)
                if !matched {
                    errors.append(ValidationError(path: path, message: "pattern '\(pattern)' not matched"))
                }
            } catch {
                errors.append(ValidationError(path: path, message: "invalid pattern '\(pattern)'"))
            }
        }
        checkEnum(schema, data, path, &errors)
    }

    private static func visitNumber(
        _ schema: [String: Any],
        _ kind: String,
        _ data: Any?,
        _ path: String,
        _ errors: inout [ValidationError]
    ) {
        guard let number = data as? NSNumber, !isBoolean(number) else {
            errors.append(ValidationError(path: path, message: "expected number"))
            return
        }
        if kind == "integer" && number.doubleValue.truncatingRemainder(dividingBy: 1) != 0 {
            errors.append(ValidationError(path: path, message: "expected integer, got \(number)"))
            return
        }
        checkEnum(schema, data, path, &errors)
        if let minimum = schemaNumber(schema, "minimum"), minimum.doubleValue != 0,
           number.doubleValue < minimum.doubleValue {
            errors.append(ValidationError(path: path, message: "value below minimum"))
        }
        if let maximum = schemaNumber(schema, "maximum"), maximum.doubleValue != 0,
           number.doubleValue > maximum.doubleValue {
            errors.append(ValidationError(path: path, message: "value above maximum"))
        }
    }

    private static func visitBoolean(
        _ schema: [String: Any],
        _ data: Any?,
        _ path: String,
        _ errors: inout [ValidationError]
    ) {
        guard let number = data as? NSNumber, isBoolean(number) else {
            errors.append(ValidationError(path: path, message: "expected boolean"))
            return
        }
        checkEnum(schema, data, path, &errors)
    }

    private static func checkEnum(
        _ schema: [String: Any],
        _ data: Any?,
        _ path: String,
        _ errors: inout [ValidationError]
    ) {
        guard let values = schema["enum"] as? [Any], !values.isEmpty else {
            return
        }
        for value in values where Json.equals(value, data) {
            return
        }
        errors.append(ValidationError(path: path, message: "value not in enum"))
    }

    private static func schemaNumber(_ schema: [String: Any], _ key: String) -> NSNumber? {
        guard let number = schema[key] as? NSNumber, !isBoolean(number) else {
            return nil
        }
        return number
    }

    private static func isBoolean(_ number: NSNumber) -> Bool {
#if canImport(CoreFoundation)
        CFGetTypeID(number as CFTypeRef) == CFBooleanGetTypeID()
#else
        String(cString: number.objCType) == "c"
            && (number == NSNumber(value: true) || number == NSNumber(value: false))
#endif
    }
}
