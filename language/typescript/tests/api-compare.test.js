const assert = require("node:assert/strict");
const test = require("node:test");

const { matches, normalize } = require("../api-compare");

test("CRLF snapshots match LF content", () => {
  assert.equal(normalize("a\r\nb\r\n"), "a\nb\n");
  assert.equal(matches("a\r\nb\r\n", "a\nb\n"), true);
});

test("actual content changes are not hidden", () => {
  assert.equal(matches("a\nb\n", "a\nc\n"), false);
});

test("missing final newline is not hidden", () => {
  assert.equal(matches("a\nb", "a\nb\n"), false);
});

test("bare CR is not treated as a line ending", () => {
  assert.equal(matches("a\rb", "a\nb"), false);
});
