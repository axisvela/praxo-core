module spec05.support;

import std.conv : to;
import std.file : exists, getcwd, readText;
import std.path : dirName;
import std.process : environment;
import std.stdio : writeln;

import praxo.json : JSONType, JSONValue, equals, parse;
import praxo.correlation : CorrelationException;

private string spec05RootOverride;

void setSpec05RootOverride(string root) {
    spec05RootOverride = root;
}

void check05(bool condition, string message) {
    if (!condition) throw new Exception("SPEC05 check failed: " ~ message);
}

bool isSpec05Root(string path) {
    return path.length > 0 && exists(path ~ "/contract-0.5.0/correlation.json");
}

string findSpec05Root(string overrideRoot = "") {
    if (overrideRoot.length > 0) {
        if (isSpec05Root(overrideRoot)) return overrideRoot;
        if (isSpec05Root(overrideRoot ~ "/spec")) return overrideRoot ~ "/spec";
        throw new Exception("configured spec root missing contract-0.5.0: " ~ overrideRoot);
    }
    if (spec05RootOverride.length > 0) {
        if (isSpec05Root(spec05RootOverride)) return spec05RootOverride;
        if (isSpec05Root(spec05RootOverride ~ "/spec")) return spec05RootOverride ~ "/spec";
        throw new Exception("configured spec root missing contract-0.5.0: " ~ spec05RootOverride);
    }
    auto envRoot = environment.get("PRAXO_SPEC_ROOT", "");
    if (envRoot.length > 0) {
        if (isSpec05Root(envRoot)) return envRoot;
        if (isSpec05Root(envRoot ~ "/spec")) return envRoot ~ "/spec";
        return "";
    }
    string cur = getcwd();
    foreach (i; 0 .. 10) {
        if (isSpec05Root(cur ~ "/spec")) return cur ~ "/spec";
        if (isSpec05Root(cur)) return cur;
        auto parent = dirName(cur);
        if (parent == cur) break;
        cur = parent;
    }
    return "";
}

string contract05Dir(string specRoot) {
    return specRoot ~ "/contract-0.5.0";
}

JSONValue readFixture05(string specRoot, string name) {
    return parse(readText(contract05Dir(specRoot) ~ "/" ~ name));
}

bool isObject(JSONValue value) {
    return value.type == JSONType.object;
}

bool isArray(JSONValue value) {
    return value.type == JSONType.array;
}

bool isString(JSONValue value) {
    return value.type == JSONType.string;
}

bool isNull(JSONValue value) {
    return value.type == JSONType.null_;
}

bool isBool(JSONValue value) {
    return value.type == JSONType.true_ || value.type == JSONType.false_;
}

JSONValue field(JSONValue node, string key) {
    if (node.type == JSONType.object && key in node.object) return node.object[key];
    return JSONValue(null);
}

JSONValue fieldOr(JSONValue node, string key, JSONValue fallback) {
    if (node.type == JSONType.object && key in node.object) return node.object[key];
    return fallback;
}

bool hasField(JSONValue node, string key) {
    return node.type == JSONType.object && key in node.object;
}

bool boolField(JSONValue node, string key, bool fallback = false) {
    auto value = field(node, key);
    if (isBool(value)) return value.type == JSONType.true_;
    return fallback;
}

string stringField(JSONValue node, string key) {
    auto value = field(node, key);
    if (isString(value)) return value.str;
    throw new Exception("SPEC05 field is not a string: " ~ key);
}

string stringValue(JSONValue value) {
    if (!isString(value)) throw new Exception("SPEC05 value is not a string");
    return value.str;
}

JSONValue stringArray(const string[] values) {
    JSONValue[] items;
    foreach (value; values) items ~= JSONValue(value);
    return JSONValue(items);
}

JSONValue boolArray(const bool[] values) {
    JSONValue[] items;
    foreach (value; values) items ~= JSONValue(value);
    return JSONValue(items);
}

JSONValue intArray(const long[] values) {
    JSONValue[] items;
    foreach (value; values) items ~= JSONValue(value);
    return JSONValue(items);
}

JSONValue emptyObject() {
    JSONValue[string] values;
    return JSONValue(values);
}

JSONValue emptyArray() {
    JSONValue[] values = new JSONValue[0];
    return JSONValue(values);
}

JSONValue objectOf(JSONValue[string] values) {
    return JSONValue(values);
}

void appendArray(ref JSONValue[] items, JSONValue value) {
    items ~= value;
}

string jsonCode(void delegate() fn) {
    try {
        fn();
    } catch (Exception error) {
        auto correlation = cast(CorrelationException) error;
        if (correlation !is null) return correlation.code;
        throw error;
    }
    return "ok";
}

private void appendEscaped(ref char[] outBuf, string text) {
    outBuf ~= '"';
    static immutable char[16] hexDigits = "0123456789abcdef";
    foreach (char raw; text) {
        const ubyte ch = cast(ubyte) raw;
        if (ch == '"' || ch == '\\') {
            outBuf ~= '\\';
            outBuf ~= raw;
        } else if (ch == 0x08) {
            outBuf ~= "\\b";
        } else if (ch == 0x0C) {
            outBuf ~= "\\f";
        } else if (ch == 0x0A) {
            outBuf ~= "\\n";
        } else if (ch == 0x0D) {
            outBuf ~= "\\r";
        } else if (ch == 0x09) {
            outBuf ~= "\\t";
        } else if (ch < 0x20) {
            outBuf ~= "\\u00";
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
            appendEscaped(outBuf, value.str);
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
            import std.algorithm : sort;
            keys.sort();
            foreach (index, key; keys) {
                if (index > 0) outBuf ~= ',';
                appendEscaped(outBuf, key);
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

string canonicalJsonText(JSONValue value) {
    char[] outBuf;
    appendCanonical(outBuf, value);
    return cast(string) outBuf.idup;
}

private JSONValue refKey(JSONValue refValue) {
    JSONValue[] key;
    key ~= JSONValue(refValue.object["source"].str);
    key ~= JSONValue(refValue.object["type"].str);
    key ~= JSONValue(refValue.object["id"].str);
    if ("version" in refValue.object) key ~= refValue.object["version"];
    else key ~= JSONValue(null);
    return JSONValue(key);
}

bool refKeysEqual(JSONValue left, JSONValue right) {
    return equals(refKey(left), refKey(right));
}
