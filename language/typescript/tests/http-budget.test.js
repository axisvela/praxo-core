const assert = require("node:assert/strict");
const test = require("node:test");

const {
  HTTP_ERROR_LIMIT,
  HTTP_STREAM_LIMIT,
  addStreamBytes,
  readBoundedBody,
} = require("../dist/adapters/httpBudget");

function response(body) {
  return new Response(body);
}

test("HTTP budget accepts exact response limit", async () => {
  assert.equal(await readBoundedBody(response("abcd"), "test", 4), "abcd");
});

test("HTTP budget rejects oversized response", async () => {
  await assert.rejects(
    readBoundedBody(response("abcde"), "test", 4),
    /response exceeds size limit/
  );
});

test("HTTP budget preserves transport error types", async () => {
  class TransportError extends Error {}
  const factory = (message) => new TransportError(message);
  await assert.rejects(
    readBoundedBody(response("abcde"), "test", 4, factory),
    (error) => error instanceof TransportError
  );
  assert.throws(
    () => addStreamBytes(HTTP_STREAM_LIMIT - 1, 2, "test", factory),
    (error) => error instanceof TransportError
  );
});

test("HTTP budget bounds error and stream bodies", async () => {
  await assert.rejects(
    readBoundedBody(
      response("x".repeat(HTTP_ERROR_LIMIT + 1)),
      "test",
      HTTP_ERROR_LIMIT
    ),
    /response exceeds size limit/
  );
  assert.equal(
    addStreamBytes(HTTP_STREAM_LIMIT - 1, 1, "test"),
    HTTP_STREAM_LIMIT
  );
  assert.throws(
    () => addStreamBytes(HTTP_STREAM_LIMIT - 1, 2, "test"),
    /stream exceeds size limit/
  );
});
