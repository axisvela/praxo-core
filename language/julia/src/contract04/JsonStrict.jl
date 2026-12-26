const MAX_INPUT_BYTES = 1 << 20
const MAX_NESTING_DEPTH = 64
const MAX_EXACT_INTEGER = 9_007_199_254_740_991

struct JsonParseException <: Exception
    code::String
    message::String
end

Base.showerror(io::IO, error::JsonParseException) =
    print(io, error.code, ": ", error.message)

mutable struct _StrictJsonParser
    bytes::Vector{UInt8}
    pos::Int
end

_StrictJsonParser(bytes::AbstractVector{UInt8}) =
    _StrictJsonParser(collect(UInt8, bytes), 1)

function _json_invalid(message::String="configuration is not valid JSON")
    throw(JsonParseException("CONFIG_JSON_INVALID", message))
end

function _json_throw(code::String, message::String)
    throw(JsonParseException(code, message))
end

function _skip_ws!(parser::_StrictJsonParser)
    bytes = parser.bytes
    limit = length(bytes)
    while parser.pos <= limit
        byte = bytes[parser.pos]
        (byte == 0x20 || byte == 0x09 || byte == 0x0a || byte == 0x0d) || break
        parser.pos += 1
    end
    nothing
end

function _parse_value!(parser::_StrictJsonParser, depth::Int)
    depth > MAX_NESTING_DEPTH &&
        _json_invalid("maximum nesting depth exceeded")
    _skip_ws!(parser)
    parser.pos > length(parser.bytes) &&
        _json_invalid("unexpected end of input")
    byte = parser.bytes[parser.pos]
    byte == UInt8('{') && return _parse_object!(parser, depth + 1)
    byte == UInt8('[') && return _parse_array!(parser, depth + 1)
    byte == UInt8('"') && return _parse_string!(parser)
    byte == UInt8('t') && return _parse_literal!(parser, "true", true)
    byte == UInt8('f') && return _parse_literal!(parser, "false", false)
    byte == UInt8('n') && return _parse_literal!(parser, "null", nothing)
    (byte == UInt8('-') || (UInt8('0') <= byte <= UInt8('9'))) &&
        return _parse_number!(parser)
    _json_invalid("unexpected character in JSON input")
end

function _parse_literal!(parser::_StrictJsonParser, literal::String, value)
    codes = collect(codeunits(literal))
    start = parser.pos
    start + length(codes) - 1 > length(parser.bytes) &&
        _json_invalid("invalid literal")
    for (offset, code) in enumerate(codes)
        parser.bytes[start + offset - 1] == code ||
            _json_invalid("invalid literal")
    end
    parser.pos = start + length(codes)
    value
end

function _parse_object!(parser::_StrictJsonParser, depth::Int)
    parser.pos += 1
    out = Dict{String,Any}()
    _skip_ws!(parser)
    if parser.pos <= length(parser.bytes) &&
       parser.bytes[parser.pos] == UInt8('}')
        parser.pos += 1
        return out
    end
    while true
        _skip_ws!(parser)
        (parser.pos <= length(parser.bytes) &&
         parser.bytes[parser.pos] == UInt8('"')) ||
            _json_invalid("object key must be a string")
        key = _parse_string!(parser)
        haskey(out, key) &&
            _json_throw("CONFIG_JSON_DUPLICATE_KEY", "duplicate JSON object key")
        _skip_ws!(parser)
        (parser.pos <= length(parser.bytes) &&
         parser.bytes[parser.pos] == UInt8(':')) ||
            _json_invalid("expected colon after object key")
        parser.pos += 1
        out[key] = _parse_value!(parser, depth)
        _skip_ws!(parser)
        parser.pos > length(parser.bytes) &&
            _json_invalid("unterminated object")
        separator = parser.bytes[parser.pos]
        parser.pos += 1
        separator == UInt8('}') && return out
        separator == UInt8(',') ||
            _json_invalid("expected comma or object end")
    end
end

function _parse_array!(parser::_StrictJsonParser, depth::Int)
    parser.pos += 1
    out = Any[]
    _skip_ws!(parser)
    if parser.pos <= length(parser.bytes) &&
       parser.bytes[parser.pos] == UInt8(']')
        parser.pos += 1
        return out
    end
    while true
        push!(out, _parse_value!(parser, depth))
        _skip_ws!(parser)
        parser.pos > length(parser.bytes) &&
            _json_invalid("unterminated array")
        separator = parser.bytes[parser.pos]
        parser.pos += 1
        separator == UInt8(']') && return out
        separator == UInt8(',') ||
            _json_invalid("expected comma or array end")
    end
end

function _hex_value(byte::UInt8)
    UInt8('0') <= byte <= UInt8('9') && return Int(byte - UInt8('0'))
    UInt8('a') <= byte <= UInt8('f') && return Int(byte - UInt8('a')) + 10
    UInt8('A') <= byte <= UInt8('F') && return Int(byte - UInt8('A')) + 10
    _json_invalid("invalid unicode escape")
end

function _read_hex4!(parser::_StrictJsonParser)
    parser.pos + 3 <= length(parser.bytes) || _json_invalid("invalid unicode escape")
    value = 0
    for _ in 1:4
        value = value * 16 + _hex_value(parser.bytes[parser.pos])
        parser.pos += 1
    end
    value
end

function _parse_string!(parser::_StrictJsonParser)
    parser.pos += 1
    buffer = IOBuffer()
    bytes = parser.bytes
    while parser.pos <= length(bytes)
        byte = bytes[parser.pos]
        parser.pos += 1
        if byte == UInt8('"')
            return String(take!(buffer))
        elseif byte == UInt8('\\')
            parser.pos <= length(bytes) || _json_invalid("unterminated escape")
            escape = bytes[parser.pos]
            parser.pos += 1
            escape == UInt8('"') && write(buffer, UInt8('"'))
            escape == UInt8('\\') && write(buffer, UInt8('\\'))
            escape == UInt8('/') && write(buffer, UInt8('/'))
            escape == UInt8('b') && write(buffer, UInt8('\b'))
            escape == UInt8('f') && write(buffer, UInt8('\f'))
            escape == UInt8('n') && write(buffer, UInt8('\n'))
            escape == UInt8('r') && write(buffer, UInt8('\r'))
            escape == UInt8('t') && write(buffer, UInt8('\t'))
            if escape == UInt8('u')
                code = _read_hex4!(parser)
                if 0xd800 <= code <= 0xdbff
                    (parser.pos + 1 <= length(bytes) &&
                     bytes[parser.pos] == UInt8('\\') &&
                     bytes[parser.pos + 1] == UInt8('u')) ||
                        _json_invalid("unpaired surrogate")
                    parser.pos += 2
                    low = _read_hex4!(parser)
                    (0xdc00 <= low <= 0xdfff) ||
                        _json_invalid("unpaired surrogate")
                    code = 0x10000 + ((code - 0xd800) << 10) + (low - 0xdc00)
                elseif 0xdc00 <= code <= 0xdfff
                    _json_invalid("unpaired surrogate")
                end
                write(buffer, string(Char(code)))
            elseif !(escape in (UInt8('"'), UInt8('\\'), UInt8('/'),
                                UInt8('b'), UInt8('f'), UInt8('n'),
                                UInt8('r'), UInt8('t')))
                _json_invalid("invalid escape sequence")
            end
        elseif byte < 0x20
            _json_invalid("unescaped control character in string")
        else
            write(buffer, byte)
        end
    end
    _json_invalid("unterminated string")
end

function _is_digit(byte::UInt8)
    UInt8('0') <= byte <= UInt8('9')
end

function _parse_number!(parser::_StrictJsonParser)
    bytes = parser.bytes
    start = parser.pos
    if bytes[parser.pos] == UInt8('-')
        parser.pos += 1
        parser.pos > length(bytes) && _json_invalid("invalid number")
    end
    if bytes[parser.pos] == UInt8('0')
        parser.pos += 1
    elseif UInt8('1') <= bytes[parser.pos] <= UInt8('9')
        parser.pos += 1
        while parser.pos <= length(bytes) && _is_digit(bytes[parser.pos])
            parser.pos += 1
        end
    else
        _json_invalid("invalid number")
    end
    is_float = false
    if parser.pos <= length(bytes) && bytes[parser.pos] == UInt8('.')
        is_float = true
        parser.pos += 1
        (parser.pos <= length(bytes) && _is_digit(bytes[parser.pos])) ||
            _json_invalid("invalid fraction")
        while parser.pos <= length(bytes) && _is_digit(bytes[parser.pos])
            parser.pos += 1
        end
    end
    if parser.pos <= length(bytes) &&
       (bytes[parser.pos] == UInt8('e') || bytes[parser.pos] == UInt8('E'))
        is_float = true
        parser.pos += 1
        if parser.pos <= length(bytes) &&
           (bytes[parser.pos] == UInt8('+') || bytes[parser.pos] == UInt8('-'))
            parser.pos += 1
        end
        (parser.pos <= length(bytes) && _is_digit(bytes[parser.pos])) ||
            _json_invalid("invalid exponent")
        while parser.pos <= length(bytes) && _is_digit(bytes[parser.pos])
            parser.pos += 1
        end
    end
    token = String(bytes[start:parser.pos - 1])
    if !is_float
        parsed = tryparse(Int, token)
        (parsed === nothing || abs(parsed) > MAX_EXACT_INTEGER) &&
            _json_invalid("integer exceeds exact JSON range")
        return parsed
    end
    value = tryparse(Float64, token)
    (value === nothing || !isfinite(value)) &&
        _json_invalid("non-finite or out-of-range numbers are not allowed")
    return value
end

function strict_parse_value(bytes::AbstractVector{UInt8})
    length(bytes) > MAX_INPUT_BYTES &&
        _json_throw("CONFIG_JSON_TOO_LARGE", "configuration exceeds the input limit")
    isvalid(String, bytes) ||
        _json_throw("CONFIG_JSON_INVALID_UTF8", "input is not valid UTF-8")
    parser = _StrictJsonParser(bytes)
    value = _parse_value!(parser, 0)
    _skip_ws!(parser)
    parser.pos <= length(parser.bytes) &&
        _json_throw("CONFIG_JSON_TRAILING", "trailing data after JSON value")
    value
end

function strict_parse_document(bytes::AbstractVector{UInt8})
    value = strict_parse_value(bytes)
    value isa AbstractDict ||
        _json_throw("CONFIG_JSON_NOT_OBJECT", "configuration must be a JSON object")
    value
end

function config_input_bytes(data)
    if data isa AbstractString
        return collect(codeunits(String(data)))
    elseif data isa AbstractVector
        all(value -> value isa Integer && !(value isa Bool) && 0 <= value <= 255, data) ||
            _json_invalid("configuration input must be string or UTF-8 bytes")
        return collect(UInt8, data)
    end
    _json_invalid("configuration input must be string or UTF-8 bytes")
end

function strict_parse_document(data)
    strict_parse_document(config_input_bytes(data))
end
