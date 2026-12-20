module JsonSchema

using ..Json

include("PatternComplexity.jl")
include("PortablePattern.jl")

export ValidationError, validate

struct ValidationError
    path::String
    message::String
end

function validate(schema, data)
    validate_shape(schema, 0)
    errors = ValidationError[]
    visit(schema isa AbstractDict ? schema : Dict{String,Any}(), data, "\$", errors)
    return errors
end

function validate_shape(schema, depth::Int)
    schema === nothing && return
    depth > 64 && throw(ArgumentError("schema nesting exceeds capacity"))
    schema isa AbstractDict || throw(ArgumentError("schema must be an object"))
    for keyword in ("type", "pattern", "description")
        if haskey(schema, keyword) && schema[keyword] !== nothing
            schema[keyword] isa AbstractString ||
                throw(ArgumentError("invalid schema $(keyword)"))
        end
    end
    if haskey(schema, "properties") && schema["properties"] !== nothing
        properties = schema["properties"]
        properties isa AbstractDict ||
            throw(ArgumentError("invalid schema properties"))
        for (_, child) in properties
            if child !== nothing
                child isa AbstractDict ||
                    throw(ArgumentError("invalid schema property"))
                validate_shape(child, depth + 1)
            end
        end
    end
    if haskey(schema, "items") && schema["items"] !== nothing
        items = schema["items"]
        items isa AbstractDict || throw(ArgumentError("invalid schema items"))
        validate_shape(items, depth + 1)
    end
    if haskey(schema, "required") && schema["required"] !== nothing
        required = schema["required"]
        (required isa AbstractVector &&
         all(item -> item isa AbstractString, required)) ||
            throw(ArgumentError("invalid schema required"))
    end
    if haskey(schema, "enum") && schema["enum"] !== nothing
        schema["enum"] isa AbstractVector ||
            throw(ArgumentError("invalid schema enum"))
    end
    for keyword in ("minLength", "maxLength")
        if haskey(schema, keyword) && schema[keyword] !== nothing
            value = schema[keyword]
            valid = !(value isa Bool) &&
                (value isa Integer ||
                 (value isa AbstractFloat && isfinite(value) && isinteger(value)))
            valid || throw(ArgumentError("invalid schema $(keyword)"))
        end
    end
    for keyword in ("minimum", "maximum")
        if haskey(schema, keyword) && schema[keyword] !== nothing
            value = schema[keyword]
            valid = value isa Real && !(value isa Bool) && isfinite(value)
            valid || throw(ArgumentError("invalid schema $(keyword)"))
        end
    end
    return
end

function visit(schema, data, path::String, errors::Vector{ValidationError})
    kind = Json.getstring(schema, "type", "")
    if data === nothing
        if !isempty(kind)
            push!(errors, ValidationError(path, "expected $(kind), got null"))
        else
            check_enum(schema, data, path, errors)
        end
        return
    end
    if kind == "object"
        visit_object(schema, data, path, errors)
    elseif kind == "array"
        visit_array(schema, data, path, errors)
    elseif kind == "string"
        visit_string(schema, data, path, errors)
    elseif kind == "number" || kind == "integer"
        visit_number(schema, kind, data, path, errors)
    elseif kind == "boolean"
        visit_boolean(schema, data, path, errors)
    elseif isempty(kind)
        check_enum(schema, data, path, errors)
    end
end

function visit_object(schema, data, path::String, errors::Vector{ValidationError})
    if !(data isa AbstractDict)
        push!(errors, ValidationError(path, "expected object"))
        return
    end
    for name in Json.getarray(schema, "required")
        name isa AbstractString || continue
        if !haskey(data, name)
            push!(errors, ValidationError("$(path).$(name)", "required field missing"))
        end
    end
    properties = Json.getvalue(schema, "properties", nothing)
    if properties isa AbstractDict
        for (name, child) in properties
            if haskey(data, name) && child isa AbstractDict
                visit(child, data[name], "$(path).$(name)", errors)
            end
        end
    end
    check_enum(schema, data, path, errors)
end

function visit_array(schema, data, path::String, errors::Vector{ValidationError})
    if !(data isa AbstractVector)
        push!(errors, ValidationError(path, "expected array"))
        return
    end
    items = Json.getvalue(schema, "items", nothing)
    if items isa AbstractDict
        for (index, value) in enumerate(data)
            visit(items, value, "$(path)[$(index - 1)]", errors)
        end
    end
    check_enum(schema, data, path, errors)
end

function visit_string(schema, data, path::String, errors::Vector{ValidationError})
    if !(data isa AbstractString)
        push!(errors, ValidationError(path, "expected string"))
        return
    end
    count = length(data)
    minimum = Json.getint(schema, "minLength", 0)
    maximum = Json.getint(schema, "maxLength", 0)
    if minimum > 0 && count < minimum
        push!(errors, ValidationError(path, "min length $(minimum), got $(count)"))
    end
    if maximum > 0 && count > maximum
        push!(errors, ValidationError(path, "max length $(maximum), got $(count)"))
    end
    pattern = Json.getstring(schema, "pattern", nothing)
    if pattern !== nothing
        try
            if !match_portable_pattern(pattern, data)
                push!(errors, ValidationError(path, "pattern '$(pattern)' not matched"))
            end
        catch
            push!(errors, ValidationError(path, "invalid pattern '$(pattern)'"))
        end
    end
    check_enum(schema, data, path, errors)
end

function visit_number(schema, kind::String, data, path::String, errors::Vector{ValidationError})
    if !(data isa Number) || data isa Bool
        push!(errors, ValidationError(path, "expected number"))
        return
    end
    if kind == "integer" && !isinteger(data)
        push!(errors, ValidationError(path, "expected integer, got $(data)"))
        return
    end
    check_enum(schema, data, path, errors)
    minimum = Json.getvalue(schema, "minimum", nothing)
    maximum = Json.getvalue(schema, "maximum", nothing)
    if minimum isa Number && minimum != 0 && data < minimum
        push!(errors, ValidationError(path, "value below minimum"))
    end
    if maximum isa Number && maximum != 0 && data > maximum
        push!(errors, ValidationError(path, "value above maximum"))
    end
end

function visit_boolean(schema, data, path::String, errors::Vector{ValidationError})
    if !(data isa Bool)
        push!(errors, ValidationError(path, "expected boolean"))
        return
    end
    check_enum(schema, data, path, errors)
end

function check_enum(schema, data, path::String, errors::Vector{ValidationError})
    values = Json.getvalue(schema, "enum", nothing)
    values isa AbstractVector || return
    isempty(values) && return
    any(value -> Json.equals(value, data), values) && return
    push!(errors, ValidationError(path, "value not in enum"))
end

end
