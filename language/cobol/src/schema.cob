       >>source format free
identification division.
program-id. praxo-jsonschema recursive.
environment division.
configuration section.
repository. function all intrinsic.
data division.
local-storage section.
01 visit-request.
   05 visit-schema pic x(32768).
   05 visit-schema-length binary-long.
   05 visit-data pic x(32768).
   05 visit-data-length binary-long.
   05 visit-path pic x(256).
   05 visit-path-length binary-long.
copy "json.cpy".
01 shape-stack occurs 512 binary-long.
01 shape-top binary-long.
01 shape-node binary-long.
01 shape-value binary-long.
01 shape-map binary-long.
01 shape-scan binary-long.
01 shape-child binary-long.
01 shape-key pic x(32).
01 shape-key-length binary-long.
01 shape-number usage comp-2.
linkage section.
copy "schema.cpy".
procedure division using px-schema-request px-schema-result.
    initialize px-schema-result
    if px-sch-schema-length < 1 or > 32768
        or px-sch-data-length < 1 or > 32768
        move "INVALID_REQUEST" to px-sch-error
        goback
    end-if
    perform validate-schema-shape
    if px-sch-error not = spaces goback end-if
    move px-sch-schema(1:px-sch-schema-length) to visit-schema
    move px-sch-schema-length to visit-schema-length
    move px-sch-data(1:px-sch-data-length) to visit-data
    move px-sch-data-length to visit-data-length
    move "$" to visit-path
    move 1 to visit-path-length
    call "praxo-schema-visit" using visit-request px-schema-result
    goback.
validate-schema-shape.
    move px-sch-schema(1:px-sch-schema-length) to px-json-text
    move px-sch-schema-length to px-json-length
    call "praxo-json-parse" using px-json-input px-json-document
        px-json-error
    if px-json-error not = spaces
        move px-json-error to px-sch-error
        exit paragraph
    end-if
    if px-json-kind(1) = "Z" exit paragraph end-if
    if px-json-kind(1) not = "O"
        move "SCHEMA_INVALID" to px-sch-error
        exit paragraph
    end-if
    move 1 to shape-top
    move 1 to shape-stack(1)
    perform until shape-top = 0 or px-sch-error not = spaces
        move shape-stack(shape-top) to shape-node
        subtract 1 from shape-top
        move "type" to shape-key
        move 4 to shape-key-length
        perform shape-member
        if shape-value > 0
            and px-json-kind(shape-value) not = "S"
            and not = "Z"
            move "SCHEMA_INVALID" to px-sch-error
            exit perform
        end-if
        move "pattern" to shape-key
        move 7 to shape-key-length
        perform shape-member
        if shape-value > 0
            and px-json-kind(shape-value) not = "S"
            and not = "Z"
            move "SCHEMA_INVALID" to px-sch-error
            exit perform
        end-if
        move "description" to shape-key
        move 11 to shape-key-length
        perform shape-member
        if shape-value > 0
            and px-json-kind(shape-value) not = "S"
            and not = "Z"
            move "SCHEMA_INVALID" to px-sch-error
            exit perform
        end-if
        move "properties" to shape-key
        move 10 to shape-key-length
        perform shape-member
        if shape-value > 0
            if px-json-kind(shape-value) = "O"
                compute shape-map = shape-value
                compute shape-child = shape-map
                perform until shape-child >= px-json-count
                    add 1 to shape-child
                    if px-json-parent(shape-child) = shape-map
                        and px-json-kind(shape-child) = "K"
                        compute shape-value = shape-child + 1
                        if px-json-kind(shape-value) not = "O"
                            and not = "Z"
                            move "SCHEMA_INVALID" to px-sch-error
                            exit perform
                        end-if
                        if px-json-kind(shape-value) = "O"
                            if shape-top >= 512
                                move "SCHEMA_CAPACITY" to px-sch-error
                                exit perform
                            end-if
                            add 1 to shape-top
                            move shape-value to shape-stack(shape-top)
                        end-if
                    end-if
                end-perform
                if px-sch-error not = spaces exit perform end-if
            else
                if px-json-kind(shape-value) not = "Z"
                    move "SCHEMA_INVALID" to px-sch-error
                    exit perform
                end-if
            end-if
        end-if
        move "items" to shape-key
        move 5 to shape-key-length
        perform shape-member
        if shape-value > 0
            if px-json-kind(shape-value) = "O"
                if shape-top >= 512
                    move "SCHEMA_CAPACITY" to px-sch-error
                    exit perform
                end-if
                add 1 to shape-top
                move shape-value to shape-stack(shape-top)
            else
                if px-json-kind(shape-value) not = "Z"
                    move "SCHEMA_INVALID" to px-sch-error
                    exit perform
                end-if
            end-if
        end-if
        move "required" to shape-key
        move 8 to shape-key-length
        perform shape-member
        if shape-value > 0
            if px-json-kind(shape-value) = "A"
                compute shape-child = shape-value
                perform until shape-child >= px-json-count
                    add 1 to shape-child
                    if px-json-parent(shape-child) = shape-value
                        and px-json-kind(shape-child) not = "S"
                        move "SCHEMA_INVALID" to px-sch-error
                        exit perform
                    end-if
                end-perform
                if px-sch-error not = spaces exit perform end-if
            else
                if px-json-kind(shape-value) not = "Z"
                    move "SCHEMA_INVALID" to px-sch-error
                    exit perform
                end-if
            end-if
        end-if
        move "enum" to shape-key
        move 4 to shape-key-length
        perform shape-member
        if shape-value > 0
            if px-json-kind(shape-value) not = "A"
                and not = "Z"
                move "SCHEMA_INVALID" to px-sch-error
                exit perform
            end-if
        end-if
        move "minLength" to shape-key
        move 9 to shape-key-length
        perform shape-member
        if shape-value > 0 and px-json-kind(shape-value) not = "Z"
            if px-json-kind(shape-value) not = "N"
                move "SCHEMA_INVALID" to px-sch-error
                exit perform
            end-if
            compute shape-number = function numval-f(
                px-json-value(shape-value)(
                1:px-json-value-length(shape-value)))
            if shape-number not = function integer(shape-number)
                move "SCHEMA_INVALID" to px-sch-error
                exit perform
            end-if
        end-if
        move "maxLength" to shape-key
        move 9 to shape-key-length
        perform shape-member
        if shape-value > 0 and px-json-kind(shape-value) not = "Z"
            if px-json-kind(shape-value) not = "N"
                move "SCHEMA_INVALID" to px-sch-error
                exit perform
            end-if
            compute shape-number = function numval-f(
                px-json-value(shape-value)(
                1:px-json-value-length(shape-value)))
            if shape-number not = function integer(shape-number)
                move "SCHEMA_INVALID" to px-sch-error
                exit perform
            end-if
        end-if
        move "minimum" to shape-key
        move 7 to shape-key-length
        perform shape-member
        if shape-value > 0
            and px-json-kind(shape-value) not = "N"
            and not = "Z"
            move "SCHEMA_INVALID" to px-sch-error
            exit perform
        end-if
        move "maximum" to shape-key
        move 7 to shape-key-length
        perform shape-member
        if shape-value > 0
            and px-json-kind(shape-value) not = "N"
            and not = "Z"
            move "SCHEMA_INVALID" to px-sch-error
            exit perform
        end-if
    end-perform.
shape-member.
    move 0 to shape-value
    move 1 to shape-scan
    perform until shape-scan >= px-json-count - 1
        add 1 to shape-scan
        if px-json-parent(shape-scan) = shape-node
            and px-json-kind(shape-scan) = "K"
            and px-json-value-length(shape-scan) = shape-key-length
            and px-json-value(shape-scan)(1:shape-key-length)
                = shape-key(1:shape-key-length)
            compute shape-value = shape-scan + 1
        end-if
    end-perform.
end program praxo-jsonschema.
