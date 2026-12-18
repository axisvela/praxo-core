package.path = table.concat({ "language/lua/?.lua", "language/lua/?/init.lua", "./?.lua", package.path }, ";")

local support = require("tests.http_support")
local http = support.http
local check = support.check
local run = support.run
local contains = support.contains
local with_fakes = support.with_fakes
local expect_error = support.expect_error
local check_cleaned = support.check_cleaned

run("HTTP-10 popen exception cleans up", function()
  with_fakes({
    popen = function() error("popen threw") end,
  }, function(state)
    local ok, failure = pcall(http.request, {
      url = "http://127.0.0.1/",
      body = "payload",
      capture_status = true,
    })
    check(not ok and contains(failure, "popen threw"), "popen exception: " .. tostring(failure))
    check(state.tmp_calls == 3, "expected all temp files")
    check_cleaned(state)
  end)
end)

run("HTTP-11 pipe read failure closes process and cleans up", function()
  with_fakes({
    pipe = { read_error = "read failed" },
  }, function(state)
    local ok, failure = pcall(http.request, {
      url = "http://127.0.0.1/",
      body = "payload",
    })
    check(not ok and contains(failure, "cannot read curl output")
      and contains(failure, "read failed"), "read failure: " .. tostring(failure))
    check(state.pipe.closed == 1, "pipe not closed after read error")
    check_cleaned(state)
  end)
  with_fakes({
    pipe = { read_throw = "read threw" },
  }, function(state)
    local ok, failure = pcall(http.request, {
      url = "http://127.0.0.1/",
      body = "payload",
    })
    check(not ok and contains(failure, "cannot read curl output")
      and contains(failure, "read threw"), "read exception: " .. tostring(failure))
    check(state.pipe.closed == 1, "pipe not closed after read exception")
    check_cleaned(state)
  end)
end)

run("HTTP-12 pipe close failures are distinguished", function()
  local body, ok = with_fakes({
    pipe = { close_error = "exit" },
  }, function(state)
    local result_body, result_ok = http.request({
      url = "http://127.0.0.1/",
      body = "payload",
    })
    check(state.pipe.closed == 1, "pipe close count")
    check_cleaned(state)
    return result_body, result_ok
  end)
  check(body == "" and ok == false, "curl failure result")
  with_fakes({
    pipe = { close_throw = "close threw" },
  }, function(state)
    local call_ok, failure = pcall(http.request, {
      url = "http://127.0.0.1/",
      body = "payload",
    })
    check(not call_ok and contains(failure, "cannot close curl process")
      and contains(failure, "close threw"), "close exception: " .. tostring(failure))
    check_cleaned(state)
  end)
end)

run("HTTP-13 captured response read failures are reported", function()
  expect_error({
    pipe = { read_value = "200" },
    open = function(path, mode)
      if mode == "rb" then return nil, "missing output" end
    end,
  }, {
    url = "http://127.0.0.1/",
    body = "payload",
    capture_status = true,
  }, "cannot open response file")

  expect_error({
    pipe = { read_value = "200" },
    read_handle = function() return { read_error = "read failed" } end,
  }, {
    url = "http://127.0.0.1/",
    body = "payload",
    capture_status = true,
  }, "cannot read response file")

  expect_error({
    pipe = { read_value = "200" },
    read_handle = function() return { close_error = "close failed" } end,
  }, {
    url = "http://127.0.0.1/",
    body = "payload",
    capture_status = true,
  }, "cannot close response file")

  with_fakes({
    pipe = { read_value = "200" },
    read_handle = function() return { read_throw = "read threw" } end,
  }, function(state)
    local ok, failure = pcall(http.request, {
      url = "http://127.0.0.1/",
      body = "payload",
      capture_status = true,
    })
    check(not ok and contains(failure, "cannot read response file")
      and contains(failure, "read threw"), "read exception: " .. tostring(failure))
    local handle = state.handles[state.temp_paths[2]]
    check(handle.closed == 1, "response handle not closed after read exception")
    check_cleaned(state)
  end)
end)

run("HTTP-14 failed curl with absent status file is not an error", function()
  local body, ok, status = with_fakes({
    pipe = { read_value = "000", close_error = "exit" },
    open = function(path, mode)
      if mode == "rb" then return nil, "missing output" end
    end,
  }, function(state)
    local result_body, result_ok, result_status = http.request({
      url = "http://127.0.0.1/",
      body = "payload",
      capture_status = true,
    })
    check_cleaned(state)
    return result_body, result_ok, result_status
  end)
  check(body == "" and ok == false and status == 0, "failed curl status result")
end)

run("HTTP-15 oversized responses fail closed and clean up", function()
  local body, ok, status = with_fakes({
    temp_names = { "praxo-http-config.tmp" },
    pipe = { read_value = "123456" },
  }, function(state)
    local result_body, result_ok, result_status = http.request({
      url = "http://127.0.0.1/",
      max_bytes = 5,
    })
    check_cleaned(state)
    return result_body, result_ok, result_status
  end)
  check(body == "" and ok == false and status == nil, "oversized stream body")

  local captured_body, captured_ok, captured_status = with_fakes({
    out_body = "abcdef",
    pipe = { read_value = "200" },
  }, function(state)
    local result_body, result_ok, result_status = http.request({
      url = "http://127.0.0.1/",
      capture_status = true,
      max_bytes = 5,
    })
    check_cleaned(state)
    return result_body, result_ok, result_status
  end)
  check(captured_body == "" and captured_ok == false and captured_status == 200,
    "oversized captured body")
end)

run("HTTP-16 cleanup failures do not mask the primary error", function()
  with_fakes({
    remove_error = function(path) return path == "praxo-http-body.tmp" end,
    write_handle = function(path)
      if path == "praxo-http-config.tmp" then return { write_error = "write failed" } end
    end,
  }, function(state)
    local ok, failure = pcall(http.request, {
      url = "http://127.0.0.1/",
      body = "payload",
      capture_status = true,
    })
    check(not ok and contains(failure, "write failed"), "primary error: " .. tostring(failure))
    check(not contains(failure, "remove failed"), "cleanup error masked primary")
    local attempted = {}
    for _, path in ipairs(state.removed) do attempted[path] = true end
    for _, path in ipairs(state.temp_paths) do
      check(attempted[path], "cleanup stopped before removing: " .. path)
    end
  end)
end)

if package.config:sub(1, 1) == "\\" then
  run("HTTP-17 invalid temporary path cleans up on Windows", function()
    with_fakes({
      temp_names = { "bad%path.tmp" },
    }, function(state)
      local ok, failure = pcall(http.request, { url = "http://127.0.0.1/" })
      check(not ok and contains(failure, "invalid temporary path"),
        "invalid temp path: " .. tostring(failure))
      check(state.temp_paths[1] == "bad%path.tmp", "temp path created")
      check_cleaned(state)
    end)
  end)
end