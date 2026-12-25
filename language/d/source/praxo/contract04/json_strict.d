module praxo.contract04.json_strict;

import std.conv : to;
import std.math : isFinite;
import std.string : indexOf;

import praxo.json : JSONType, JSONValue, equals;

enum size_t CONTRACT04_MAX_INPUT_BYTES = 1_048_576;
enum int CONTRACT04_MAX_JSON_DEPTH = 128;

class Contract04JsonException : Exception {
    string code;

    this(string code, string message) {
        super(message);
        this.code = code;
    }
}

bool isValidUtf8Bytes(const(ubyte)[] text) {
    size_t i = 0;
    while (i < text.length) {
        const ubyte first = text[i];
        if (first < 0x80) {
            i++;
            continue;
        }
        int extra;
        uint code;
        if ((first & 0xE0) == 0xC0) {
            extra = 1;
            code = first & 0x1F;
        } else if ((first & 0xF0) == 0xE0) {
            extra = 2;
            code = first & 0x0F;
        } else if ((first & 0xF8) == 0xF0) {
            extra = 3;
            code = first & 0x07;
        } else {
            return false;
        }
        i++;
        foreach (step; 0 .. extra) {
            if (i >= text.length || (text[i] & 0xC0) != 0x80) return false;
            code = (code << 6) | (text[i] & 0x3F);
            i++;
        }
        if ((extra == 1 && code < 0x80) || (extra == 2 && code < 0x800) ||
                (extra == 3 && code < 0x10000) || code > 0x10FFFF ||
                (code >= 0xD800 && code <= 0xDFFF)) {
            return false;
        }
    }
    return true;
}

JSONValue emptyJsonObject() {
    JSONValue[string] map;
    return JSONValue(map);
}

JSONValue copyContractJson(JSONValue value) {
    switch (value.type) {
        case JSONType.null_:
            return JSONValue(null);
        case JSONType.string:
            return JSONValue(value.str);
        case JSONType.integer:
            return JSONValue(value.integer);
        case JSONType.uinteger:
            return JSONValue(value.uinteger);
        case JSONType.float_:
            return JSONValue(value.floating);
        case JSONType.true_:
            return JSONValue(true);
        case JSONType.false_:
            return JSONValue(false);
        case JSONType.array:
            JSONValue[] items;
            foreach (item; value.array) items ~= copyContractJson(item);
            return JSONValue(items);
        case JSONType.object:
            JSONValue[string] result;
            foreach (key, item; value.object) result[key] = copyContractJson(item);
            return JSONValue(result);
        default:
            return JSONValue(null);
    }
}

bool contractJsonEquals(JSONValue left, JSONValue right) {
    return equals(left, right);
}

void mergeJsonObject(ref JSONValue target, JSONValue patch) {
    if (target.type != JSONType.object || patch.type != JSONType.object) return;
    foreach (key, value; patch.object) {
        if (value.type == JSONType.object && key in target.object &&
                target.object[key].type == JSONType.object) {
            auto child = target.object[key];
            mergeJsonObject(child, value);
            target.object[key] = child;
        } else {
            target.object[key] = copyContractJson(value);
        }
    }
}

private void appendUtf8(ref char[] outBuf, uint code) {
    if (code <= 0x7F) {
        outBuf ~= cast(char) code;
    } else if (code <= 0x7FF) {
        outBuf ~= cast(char)(0xC0 | (code >> 6));
        outBuf ~= cast(char)(0x80 | (code & 0x3F));
    } else if (code <= 0xFFFF) {
        outBuf ~= cast(char)(0xE0 | (code >> 12));
        outBuf ~= cast(char)(0x80 | ((code >> 6) & 0x3F));
        outBuf ~= cast(char)(0x80 | (code & 0x3F));
    } else {
        outBuf ~= cast(char)(0xF0 | (code >> 18));
        outBuf ~= cast(char)(0x80 | ((code >> 12) & 0x3F));
        outBuf ~= cast(char)(0x80 | ((code >> 6) & 0x3F));
        outBuf ~= cast(char)(0x80 | (code & 0x3F));
    }
}

private struct StrictByteParser {
    const(ubyte)[] b;
    size_t pos;

    private void invalid(string message = "configuration is not valid JSON") {
        throw new Contract04JsonException("CONFIG_JSON_INVALID", message);
    }

    private bool isSpace(ubyte ch) {
        return ch == 32 || ch == 9 || ch == 10 || ch == 13;
    }

    private bool isDigit(ubyte ch) {
        return ch >= 48 && ch <= 57;
    }

    private void skipSpace() {
        while (pos < b.length && isSpace(b[pos])) pos++;
    }

    JSONValue parseRoot() {
        skipSpace();
        auto value = parseValue(0);
        skipSpace();
        if (pos != b.length) {
            throw new Contract04JsonException("CONFIG_JSON_TRAILING",
                "trailing data after JSON value");
        }
        return value;
    }

    private JSONValue parseValue(int depth) {
        if (depth > CONTRACT04_MAX_JSON_DEPTH) invalid("maximum nesting depth exceeded");
        skipSpace();
        if (pos >= b.length) invalid("unexpected end of input");
        const ch = b[pos];
        if (ch == '{') return parseObject(depth + 1);
        if (ch == '[') return parseArray(depth + 1);
        if (ch == '"') return JSONValue(parseString());
        if (ch == 't') return parseLiteral("true", JSONValue(true));
        if (ch == 'f') return parseLiteral("false", JSONValue(false));
        if (ch == 'n') return parseLiteral("null", JSONValue(null));
        if (ch == '-' || isDigit(ch)) return parseNumber();
        invalid("unexpected character in JSON input");
        return JSONValue(null);
    }

    private JSONValue parseLiteral(string literal, JSONValue value) {
        foreach (ch; cast(const(ubyte)[]) literal) {
            if (pos >= b.length || b[pos] != ch) invalid("invalid literal");
            pos++;
        }
        return value;
    }

    private JSONValue parseObject(int depth) {
        pos++;
        JSONValue[string] outObj;
        bool[string] seen;
        skipSpace();
        if (pos < b.length && b[pos] == '}') {
            pos++;
            return JSONValue(outObj);
        }
        while (true) {
            skipSpace();
            if (pos >= b.length || b[pos] != '"') invalid("object key must be a string");
            auto key = parseString();
            if (key in seen) {
                throw new Contract04JsonException("CONFIG_JSON_DUPLICATE_KEY",
                    "duplicate JSON object key");
            }
            seen[key] = true;
            skipSpace();
            if (pos >= b.length || b[pos] != ':') invalid("expected colon after object key");
            pos++;
            outObj[key] = parseValue(depth);
            skipSpace();
            if (pos >= b.length) invalid("unterminated object");
            const sep = b[pos++];
            if (sep == '}') return JSONValue(outObj);
            if (sep != ',') invalid("expected comma or object end");
        }
    }

    private JSONValue parseArray(int depth) {
        pos++;
        JSONValue[] outArr;
        skipSpace();
        if (pos < b.length && b[pos] == ']') {
            pos++;
            return JSONValue(outArr);
        }
        while (true) {
            outArr ~= parseValue(depth);
            skipSpace();
            if (pos >= b.length) invalid("unterminated array");
            const sep = b[pos++];
            if (sep == ']') return JSONValue(outArr);
            if (sep != ',') invalid("expected comma or array end");
        }
    }

    private uint hex4() {
        if (pos + 4 > b.length) invalid("invalid unicode escape");
        uint value = 0;
        foreach (index; 0 .. 4) {
            const ch = b[pos++];
            uint digit;
            if (ch >= 48 && ch <= 57) digit = ch - 48;
            else if (ch >= 65 && ch <= 70) digit = ch - 65 + 10;
            else if (ch >= 97 && ch <= 102) digit = ch - 97 + 10;
            else {
                invalid("invalid unicode escape");
                return 0;
            }
            value = value * 16 + digit;
        }
        return value;
    }

    private string parseString() {
        pos++;
        char[] outBuf;
        while (pos < b.length) {
            const ch = b[pos++];
            if (ch == '"') return cast(string) outBuf.idup;
            if (ch == '\\') {
                if (pos >= b.length) invalid("unterminated escape");
                const esc = b[pos++];
                switch (esc) {
                    case '"': outBuf ~= '"'; break;
                    case '\\': outBuf ~= '\\'; break;
                    case '/': outBuf ~= '/'; break;
                    case 'b': outBuf ~= '\b'; break;
                    case 'f': outBuf ~= '\f'; break;
                    case 'n': outBuf ~= '\n'; break;
                    case 'r': outBuf ~= '\r'; break;
                    case 't': outBuf ~= '\t'; break;
                    case 'u':
                        uint code = hex4();
                        if (code >= 0xD800 && code <= 0xDBFF) {
                            if (pos + 2 > b.length || b[pos] != '\\' || b[pos + 1] != 'u') {
                                invalid("unpaired surrogate");
                            }
                            pos += 2;
                            uint low = hex4();
                            if (low < 0xDC00 || low > 0xDFFF) invalid("unpaired surrogate");
                            code = 0x10000 + ((code - 0xD800) << 10) + (low - 0xDC00);
                        } else if (code >= 0xDC00 && code <= 0xDFFF) {
                            invalid("unpaired surrogate");
                        }
                        appendUtf8(outBuf, code);
                        break;
                    default:
                        invalid("invalid escape sequence");
                }
                continue;
            }
            if (ch < 0x20) invalid("unescaped control character");
            outBuf ~= cast(char) ch;
        }
        invalid("unterminated string");
        return null;
    }

    private JSONValue parseNumber() {
        const start = pos;
        if (b[pos] == '-') pos++;
        if (pos >= b.length) invalid("invalid number");
        if (b[pos] == '0') {
            pos++;
        } else if (b[pos] >= '1' && b[pos] <= '9') {
            pos++;
            while (pos < b.length && isDigit(b[pos])) pos++;
        } else {
            invalid("invalid number");
        }
        bool isFloat = false;
        if (pos < b.length && b[pos] == '.') {
            isFloat = true;
            pos++;
            if (pos >= b.length || !isDigit(b[pos])) invalid("invalid fraction");
            while (pos < b.length && isDigit(b[pos])) pos++;
        }
        if (pos < b.length && (b[pos] == 'e' || b[pos] == 'E')) {
            isFloat = true;
            pos++;
            if (pos < b.length && (b[pos] == '+' || b[pos] == '-')) pos++;
            if (pos >= b.length || !isDigit(b[pos])) invalid("invalid exponent");
            while (pos < b.length && isDigit(b[pos])) pos++;
        }
        string token = (cast(const(char)[]) b[start .. pos]).idup;
        if (!isFloat) {
            long integer;
            try {
                integer = to!long(token);
            } catch (Exception) {
                invalid("integer exceeds exact JSON range");
            }
            if (integer < -9007199254740991L || integer > 9007199254740991L) {
                invalid("integer exceeds exact JSON range");
            }
            return JSONValue(integer);
        }
        double number;
        try {
            number = to!double(token);
        } catch (Exception) {
            invalid("non-finite number is not allowed");
        }
        if (!isFinite(number)) invalid("non-finite number is not allowed");
        return JSONValue(number);
    }
}

JSONValue parseStrictAnyBytes(const(ubyte)[] bytes) {
    if (bytes.length > CONTRACT04_MAX_INPUT_BYTES) {
        throw new Contract04JsonException("CONFIG_JSON_TOO_LARGE",
            "configuration exceeds the input limit");
    }
    if (!isValidUtf8Bytes(bytes)) {
        throw new Contract04JsonException("CONFIG_JSON_INVALID_UTF8",
            "input is not valid UTF-8");
    }
    StrictByteParser parser = StrictByteParser(bytes, 0);
    return parser.parseRoot();
}

JSONValue parseStrictDocumentBytes(const(ubyte)[] bytes) {
    auto value = parseStrictAnyBytes(bytes);
    if (value.type != JSONType.object) {
        throw new Contract04JsonException("CONFIG_JSON_NOT_OBJECT",
            "configuration must be a JSON object");
    }
    return value;
}

JSONValue parseStrictAny(string text) {
    return parseStrictAnyBytes(cast(const(ubyte)[]) text);
}

JSONValue parseStrictDocument(string text) {
    return parseStrictDocumentBytes(cast(const(ubyte)[]) text);
}

const(ubyte)[] replaceBytes(const(ubyte)[] data, const(ubyte)[] needle,
        const(ubyte)[] replacement) {
    if (needle.length == 0) return data.dup;
    ubyte[] result;
    size_t i = 0;
    while (i < data.length) {
        if (i + needle.length <= data.length && data[i .. i + needle.length] == needle[]) {
            result ~= replacement[];
            i += needle.length;
        } else {
            result ~= data[i];
            i++;
        }
    }
    return cast(const(ubyte)[]) result;
}
