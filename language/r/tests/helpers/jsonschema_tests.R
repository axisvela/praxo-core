schema_pattern_schema <- function(pattern) list(type = "string", pattern = pattern)

schema_pattern_valid <- function(pattern, data) {
  length(schema_validate(schema_pattern_schema(pattern), data)) == 0L
}

schema_pattern_miss <- function(pattern, data) {
  errors <- schema_validate(schema_pattern_schema(pattern), data)
  length(errors) == 1L &&
    identical(errors[[1L]]$message, paste0("pattern '", pattern, "' not matched"))
}

schema_pattern_invalid <- function(pattern, data = "a") {
  errors <- schema_validate(schema_pattern_schema(pattern), data)
  length(errors) == 1L &&
    identical(errors[[1L]]$path, "$") &&
    startsWith(errors[[1L]]$message, paste0("invalid pattern '", pattern, "'"))
}

schema_shape_error <- function(raw) {
  error <- tryCatch({
    schema_validate(json_parse(raw), NULL)
    NULL
  }, error = function(caught) caught)
  !is.null(error) && grepl("schema", conditionMessage(error), fixed = TRUE)
}

stopifnot(schema_pattern_valid("^a+$", "aaa"))
stopifnot(schema_pattern_miss("^a+$", "aaa\n"))
stopifnot(schema_pattern_miss("^a+$", "ba"))
stopifnot(schema_pattern_valid("^a$", "a"))
stopifnot(schema_pattern_miss("^a$", "a\n"))
stopifnot(schema_pattern_valid("a$", "ba"))
stopifnot(schema_pattern_miss("a$", "a\n"))
stopifnot(schema_pattern_valid("^a", "ab"))
stopifnot(schema_pattern_miss("^a", "ba"))
stopifnot(schema_pattern_valid("^.$", intToUtf8(0x1F600)))
stopifnot(schema_pattern_valid("^.$", "\r"))
stopifnot(schema_pattern_miss("^.$", "\n"))
stopifnot(schema_pattern_valid("^..$", paste0("e", intToUtf8(0x0301))))

stopifnot(schema_pattern_valid("^\\d+$", "123"))
stopifnot(schema_pattern_miss("^\\d+$", intToUtf8(0x0663)))
stopifnot(schema_pattern_valid("^\\D+$", paste0(intToUtf8(0x00E9), intToUtf8(0x4F60), "a")))
stopifnot(schema_pattern_miss("^\\D+$", "12"))
stopifnot(schema_pattern_valid("^\\w+$", "abc_1"))
stopifnot(schema_pattern_miss("^\\w+$", intToUtf8(0x00E9)))
stopifnot(schema_pattern_valid("^\\W+$", paste0(intToUtf8(0x00E9), intToUtf8(0x4F60))))
stopifnot(schema_pattern_miss("^\\W+$", "a"))
stopifnot(schema_pattern_valid("^\\s+$", " \t\n\f\r"))
stopifnot(schema_pattern_miss("^\\s$", intToUtf8(0x00A0)))
stopifnot(schema_pattern_valid("^\\S+$", intToUtf8(0x00E9)))
stopifnot(schema_pattern_miss("^\\S+$", " "))
stopifnot(schema_pattern_valid("^\\bword\\b$", "word"))
stopifnot(schema_pattern_miss("^\\bword\\b$", "xword"))
stopifnot(schema_pattern_miss("^\\bfoo\\b$", paste0(intToUtf8(0x00E9), "foo")))
stopifnot(schema_pattern_valid("^a\\Bb$", "ab"))
stopifnot(schema_pattern_miss("^a\\Bb$", "a b"))

stopifnot(schema_pattern_valid(paste0("^", intToUtf8(0x00E9), "$"), intToUtf8(0x00E9)))
stopifnot(schema_pattern_miss(paste0("^", intToUtf8(0x00E9), "$"), "e"))
stopifnot(schema_pattern_valid(
  paste0("^[", intToUtf8(0x00E9), "-", intToUtf8(0x00EA), "]+$"),
  paste0(intToUtf8(0x00E9), intToUtf8(0x00EA))
))
stopifnot(schema_pattern_valid(
  paste0("^[", intToUtf8(0x4F60), "-", intToUtf8(0x597D), "]+$"),
  paste0(intToUtf8(0x4F60), intToUtf8(0x597D))
))
stopifnot(schema_pattern_valid(
  paste0("^[", intToUtf8(0x1F600), "-", intToUtf8(0x1F602), "]$"),
  intToUtf8(0x1F601)
))
stopifnot(schema_pattern_valid("^[\\]]$", "]"))
stopifnot(schema_pattern_valid("^[\\[]$", "["))
stopifnot(schema_pattern_valid("^[a\\-c]$", "-"))
stopifnot(schema_pattern_valid("^[\\^]$", "^"))
stopifnot(schema_pattern_valid("^[a^]$", "^"))
stopifnot(schema_pattern_valid("^[a-]$", "-"))
stopifnot(schema_pattern_valid("^[-a]$", "-"))
stopifnot(schema_pattern_valid("^[^a]$", "b"))
stopifnot(schema_pattern_miss("^[^a]$", "a"))
stopifnot(schema_pattern_valid("^[a-z\\d_]+$", "abc_123"))
stopifnot(schema_pattern_miss("^[a-z\\d_]+$", intToUtf8(0x00E9)))
stopifnot(schema_pattern_valid("^[^\\d]+$", "abc"))
stopifnot(schema_pattern_valid("^[^\\d]+$", intToUtf8(0x00E9)))
stopifnot(schema_pattern_valid("^\\x41\\n$", "A\n"))
stopifnot(schema_pattern_valid("^\\x41\\t\\r\\f$", "A\t\r\f"))
stopifnot(schema_pattern_valid("^A\n$", "A\n"))
stopifnot(schema_pattern_valid("^[\\x41-\\x5a]+$", "AZ"))
stopifnot(schema_pattern_valid("^(?:ab|cd)+$", "abcdab"))
stopifnot(schema_pattern_valid("(?:ab)+", "abab"))
stopifnot(schema_pattern_valid("^a{2,3}?$", "aaa"))
stopifnot(schema_pattern_valid("^a*?b$", "aaab"))
stopifnot(schema_pattern_valid("^\\{$", "{"))
stopifnot(schema_pattern_valid("^}$", "}"))
stopifnot(schema_pattern_valid("", "anything"))
stopifnot(schema_pattern_valid("^a{1000}$", strrep("a", 1000L)))
stopifnot(schema_pattern_valid("^a{1000,}$", strrep("a", 1000L)))
stopifnot(schema_pattern_valid("^a{0,1000}$", strrep("a", 1000L)))
stopifnot(schema_pattern_valid("^a+a+a+b$", "aaab"))
stopifnot(schema_pattern_valid("^a+a+a+b+a+$", "aaabaa"))
stopifnot(schema_pattern_valid("^(a|b)+$", "abba"))
stopifnot(schema_pattern_valid("^(ab|cd)+$", "abcdab"))
stopifnot(schema_pattern_valid("^(ab+)+$", "abbbab"))
stopifnot(schema_pattern_valid(paste0(strrep("(", 31L), "a", strrep(")", 31L)), "a"))

schema_real_world_patterns <- list(
  c("^[a-z][a-z0-9-]*(\\.[a-z0-9][a-z0-9-]*)+\\.[a-z][0-9]+$", "com.example.echo.v1"),
  c("^[0-9]+\\.[0-9]+\\.[0-9]+$", "1.2.3"),
  c("^[A-Za-z_][A-Za-z0-9_]*$", "API_KEY_1"),
  c("^[a-z0-9][a-z0-9.-]*$", "example.com"),
  c("^https?://", "https://example.com"),
  c("^(foo|bar)+$", "foobar"),
  c("^[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\\.[a-zA-Z]{2,}$", "a.b+tag@example.com"),
  c("^\\d{4}-\\d{2}-\\d{2}$", "2026-12-18"),
  c("^(ab+c)+$", "abbcabc"),
  c("^[a-z]+([0-9]+)?$", "abc123"),
  c("^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$",
    "123e4567-e89b-12d3-a456-426614174000"),
  c("^[A-Z][a-z]+(\\s[A-Z][a-z]+)?$", "Ada Lovelace")
)
for (schema_case in schema_real_world_patterns) {
  stopifnot(schema_pattern_valid(schema_case[[1L]], schema_case[[2L]]))
}

schema_pathological_patterns <- c(
  "(a+)+$", "(a*)*", "(a|a)+$", "(a|aa)+$", "(a?)+", "()+",
  "(\\w+|\\d+)+$", "a+a+a+a+b", "(a{2,3})+", "(a+b)+",
  paste0(strrep("(", 40L), "a", strrep(")", 40L)),
  paste0(strrep("(", 32L), "a", strrep(")", 32L))
)
for (schema_pattern in schema_pathological_patterns) {
  stopifnot(schema_pattern_invalid(schema_pattern, "aaaa"))
}

schema_unsupported_patterns <- c(
  "a(?=b)", "a(?!b)", "(?<=a)b", "(?<!a)b",
  "(a)\\1", "\\1", "(?i)a", "(?m)^a", "(?P<name>a)", "(?<name>a)",
  "[[:alpha:]]", "\\p{L}", "\\P{L}", "\\p{Han}", "\\A", "a\\z", "\\Z",
  "a*+", "a++", "a?+", "a{2}+", "\\q", "\\v", "\\a", "\\x{41}",
  "\\Qa\\E", "\\cA", "a{1001}", "a{0,1001}", "a{1001,}",
  "a{", "a{}", "a{,3}", "a{3,2}", "a{1,2", "a{1x}", "a**", "*a",
  "a*?+", "a*??", "(?:a", "a)", "[a", "a]", "[]", "[^]",
  "a\\", "\\x4", "\\xGG", "[\\D]", "[\\W]", "[\\S]", "[\\b]",
  "[\\d-a]", "[a-\\d]", "[z-a]", "()*", "()+"
)
for (schema_pattern in schema_unsupported_patterns) {
  stopifnot(schema_pattern_invalid(schema_pattern, "a"))
}

schema_shape_cases <- c(
  "[]", "\"x\"", "42", "true",
  "{\"type\":42}", "{\"pattern\":5}", "{\"description\":[]}",
  "{\"required\":true}", "{\"required\":[1]}",
  "{\"properties\":[]}", "{\"properties\":{\"a\":[]}}",
  "{\"items\":false}", "{\"items\":[]}",
  "{\"minimum\":\"x\"}", "{\"maximum\":true}",
  "{\"minLength\":1.5}", "{\"maxLength\":\"2\"}",
  "{\"minLength\":true}", "{\"enum\":{}}",
  "{\"properties\":{\"absent\":{\"type\":42}}}"
)
for (schema_raw in schema_shape_cases) {
  stopifnot(schema_shape_error(schema_raw))
}

stopifnot(length(schema_validate(json_parse("{\"type\":\"number\",\"minimum\":0}"), -5)) == 0L)
stopifnot(length(schema_validate(json_parse("{\"type\":\"number\",\"maximum\":0}"), 5)) == 0L)
stopifnot(length(schema_validate(json_parse("{\"type\":\"number\",\"maximum\":-2}"), 0)) == 1L)
stopifnot(length(schema_validate(json_parse("{\"type\":\"number\",\"minimum\":1.5}"), 1)) == 1L)
stopifnot(length(schema_validate(json_parse("{\"type\":\"string\",\"pattern\":null}"), "x")) == 0L)

schema_bare_enum <- json_parse("{\"enum\":[\"a\",null,{\"x\":1,\"y\":2},[1]]}")
stopifnot(length(schema_validate(schema_bare_enum, "a")) == 0L)
stopifnot(length(schema_validate(schema_bare_enum, json_parse("null"))) == 0L)
stopifnot(length(schema_validate(schema_bare_enum, json_parse("{\"y\":2.0,\"x\":1.0}"))) == 0L)
stopifnot(length(schema_validate(schema_bare_enum, json_parse("[1.0]"))) == 0L)
stopifnot(length(schema_validate(schema_bare_enum, "b")) == 1L)
stopifnot(length(schema_validate(schema_bare_enum, json_parse("{\"x\":true,\"y\":2}"))) == 1L)
stopifnot(length(schema_validate(json_parse("{\"enum\":[]}"), "b")) == 0L)
stopifnot(length(schema_validate(json_parse("{\"type\":\"string\",\"enum\":[\"a\",null]}"),
                                 json_parse("null"))) == 1L)
stopifnot(length(schema_validate(json_parse("{\"type\":\"number\",\"enum\":[1]}"), 1.0)) == 0L)
stopifnot(length(schema_validate(json_parse("{\"type\":\"number\",\"enum\":[1]}"), TRUE)) == 1L)
stopifnot(!json_equals(1, 1 + 1e-9))
stopifnot(json_equals(json_parse("{\"a\":1,\"b\":2}"), json_parse("{\"b\":2.0,\"a\":1.0}")))

schema_unicode <- json_parse("{\"type\":\"string\",\"minLength\":2,\"maxLength\":2}")
stopifnot(length(schema_validate(schema_unicode, "你好")) == 0L)
stopifnot(length(schema_validate(schema_unicode, "你")) == 1L)
stopifnot(length(schema_validate(schema_unicode, intToUtf8(0x1F600))) == 1L)
schema_emoji <- json_parse("{\"type\":\"string\",\"minLength\":1,\"maxLength\":1}")
stopifnot(length(schema_validate(schema_emoji, intToUtf8(0x1F600))) == 0L)
stopifnot(length(schema_validate(schema_emoji, "😀")) == 0L)
stopifnot(length(schema_validate(schema_emoji, "e\u0301")) == 1L)
stopifnot(length(schema_validate(schema_emoji, intToUtf8(0x00E9))) == 0L)
