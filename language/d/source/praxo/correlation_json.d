module praxo.correlation_json;

import std.algorithm : sort;
import std.conv : to;

import praxo.json : JSONType, JSONValue;

package bool isJsonNull(JSONValue value) {
    return value.type == JSONType.null_;
}

package bool isJsonObject(JSONValue value) {
    return value.type == JSONType.object;
}

package bool isJsonArray(JSONValue value) {
    return value.type == JSONType.array;
}

package bool isJsonString(JSONValue value) {
    return value.type == JSONType.string;
}

package bool isJsonBool(JSONValue value) {
    return value.type == JSONType.true_ || value.type == JSONType.false_;
}

package bool jsonBoolValue(JSONValue value) {
    return value.type == JSONType.true_;
}

package bool isJsonInteger(JSONValue value) {
    return value.type == JSONType.integer || value.type == JSONType.uinteger;
}

package bool jsonIntegerValue(JSONValue value, out long result) {
    if (value.type == JSONType.integer) {
        result = value.integer;
        return true;
    }
    if (value.type == JSONType.uinteger) {
        result = cast(long) value.uinteger;
        return true;
    }
    return false;
}

package bool jsonHasKey(JSONValue node, string key) {
    return node.type == JSONType.object && key in node.object;
}

package JSONValue jsonGet(JSONValue node, string key) {
    if (node.type == JSONType.object && key in node.object) {
        return node.object[key];
    }
    return JSONValue(null);
}

package JSONValue jsonGetOr(JSONValue node, string key, JSONValue fallback) {
    if (node.type == JSONType.object && key in node.object) {
        return node.object[key];
    }
    return fallback;
}

package JSONValue jsonGetWithFallbackKey(JSONValue node, string primary, string fallback) {
    if (node.type == JSONType.object) {
        if (primary in node.object) return node.object[primary];
        if (fallback in node.object) return node.object[fallback];
    }
    return JSONValue(null);
}

package JSONValue jsonEmptyArray() {
    JSONValue[] items = new JSONValue[0];
    return JSONValue(items);
}

package JSONValue jsonEmptyObject() {
    JSONValue[string] values;
    return JSONValue(values);
}

package JSONValue copyJson(JSONValue value) {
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
            foreach (item; value.array) items ~= copyJson(item);
            return JSONValue(items);
        case JSONType.object:
            JSONValue[string] result;
            foreach (key, item; value.object) result[key] = copyJson(item);
            return JSONValue(result);
        default:
            return JSONValue(null);
    }
}

package bool hasControl(string text) {
    foreach (ubyte ch; cast(const(ubyte)[]) text) {
        if (ch < 32 || ch == 127) return true;
    }
    return false;
}

package bool pyTruthy(JSONValue value) {
    switch (value.type) {
        case JSONType.null_:
            return false;
        case JSONType.true_:
            return true;
        case JSONType.false_:
            return false;
        case JSONType.integer:
            return value.integer != 0;
        case JSONType.uinteger:
            return value.uinteger != 0;
        case JSONType.float_:
            return value.floating != 0.0;
        case JSONType.string:
            return value.str.length > 0;
        case JSONType.array:
            return value.array.length > 0;
        case JSONType.object:
            return value.object.length > 0;
        default:
            return false;
    }
}

package JSONValue pyOr(JSONValue left, JSONValue right) {
    if (pyTruthy(left)) return left;
    return right;
}

private void appendEscapedString(ref char[] outBuf, string text) {
    outBuf ~= '"';
    static immutable char[16] hexDigits = "0123456789abcdef";
    foreach (char raw; text) {
        const ubyte ch = cast(ubyte) raw;
        if (ch == '"') {
            outBuf ~= '\\';
            outBuf ~= '"';
        } else if (ch == '\\') {
            outBuf ~= '\\';
            outBuf ~= '\\';
        } else if (ch == 0x08) {
            outBuf ~= '\\';
            outBuf ~= 'b';
        } else if (ch == 0x0C) {
            outBuf ~= '\\';
            outBuf ~= 'f';
        } else if (ch == 0x0A) {
            outBuf ~= '\\';
            outBuf ~= 'n';
        } else if (ch == 0x0D) {
            outBuf ~= '\\';
            outBuf ~= 'r';
        } else if (ch == 0x09) {
            outBuf ~= '\\';
            outBuf ~= 't';
        } else if (ch < 0x20) {
            outBuf ~= '\\';
            outBuf ~= 'u';
            outBuf ~= '0';
            outBuf ~= '0';
            outBuf ~= hexDigits[ch >> 4];
            outBuf ~= hexDigits[ch & 0x0F];
        } else {
            outBuf ~= raw;
        }
    }
    outBuf ~= '"';
}

private void appendCanonical(ref char[] outBuf, JSONValue value) {
    switch (value.type) {
        case JSONType.null_:
            outBuf ~= "null";
            break;
        case JSONType.true_:
            outBuf ~= "true";
            break;
        case JSONType.false_:
            outBuf ~= "false";
            break;
        case JSONType.string:
            appendEscapedString(outBuf, value.str);
            break;
        case JSONType.integer:
            outBuf ~= to!string(value.integer);
            break;
        case JSONType.uinteger:
            outBuf ~= to!string(value.uinteger);
            break;
        case JSONType.float_:
            outBuf ~= to!string(value.floating);
            break;
        case JSONType.array:
            outBuf ~= '[';
            foreach (index, item; value.array) {
                if (index > 0) outBuf ~= ',';
                appendCanonical(outBuf, item);
            }
            outBuf ~= ']';
            break;
        case JSONType.object:
            outBuf ~= '{';
            string[] keys;
            foreach (key; value.object.keys) keys ~= key;
            keys.sort();
            foreach (index, key; keys) {
                if (index > 0) outBuf ~= ',';
                appendEscapedString(outBuf, key);
                outBuf ~= ':';
                appendCanonical(outBuf, value.object[key]);
            }
            outBuf ~= '}';
            break;
        default:
            outBuf ~= "null";
            break;
    }
}

package string canonicalJson(JSONValue value) {
    char[] outBuf;
    appendCanonical(outBuf, value);
    return cast(string) outBuf.idup;
}

package size_t byteLenJson(JSONValue value) {
    if (value.type == JSONType.string) {
        return (cast(const(ubyte)[]) value.str).length;
    }
    return (cast(const(ubyte)[]) canonicalJson(value)).length;
}

package size_t byteLenText(string text) {
    return (cast(const(ubyte)[]) text).length;
}

package size_t utf8CodepointLength(string text) {
    size_t count = 0;
    foreach (ubyte ch; cast(const(ubyte)[]) text) {
        if ((ch & 0xC0) != 0x80) count++;
    }
    return count;
}

package string trimPy(string text) {
    import std.string : strip;
    return strip(text);
}

package bool isTrimmed(string text) {
    return text == trimPy(text);
}
