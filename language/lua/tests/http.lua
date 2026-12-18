package.path = table.concat({ "language/lua/?.lua", "language/lua/?/init.lua", "./?.lua", package.path }, ";")

local support = require("tests.http_support")
local http = support.http
local check = support.check
local run = support.run
local contains = support.contains
local with_fakes = support.with_fakes
local expect_error = support.expect_error
local check_cleaned = support.check_cleaned

run("HTTP-01 request validation happens before temporary files", function()
  with_fakes({}, function(state)
    local function rejected(opts)
      local ok = pcall(http.request, opts)
      check(not ok, "invalid options accepted")
    end
    rejected(nil)
    rejected({ url = "http://127.0.0.1/", method = "POST; bad" })
    rejected({ url = "http://127.0.0.1/", max_bytes = 0 })
    rejected({ url = "http://127.0.0.1/", connect_timeout = 0 })
    rejected({ url = "http://127.0.0.1/", connect_timeout = -1 })
    rejected({ url = "http://127.0.0.1/", connect_timeout = "1" })
    rejected({ url = "http://127.0.0.1/", connect_timeout = math.huge })
    rejected({ url = "http://127.0.0.1/", connect_timeout = 0 / 0 })
    rejected({ url = "http://127.0.0.1/", max_time = 0 })
    rejected({ url = "http://127.0.0.1/", max_time = "5" })
    rejected({ url = "http://127.0.0.1/", max_time = math.huge })
    rejected({ url = "http://127.0.0.1/", max_time = 0 / 0 })
    local ok, failure = pcall(http.request, {
      url = "http://127.0.0.1/",
      headers = { { "X-Test", "bad\r\nInjected: yes" } },
    })
    check(not ok and contains(failure, "control character"), "header control accepted")
    check(state.tmp_calls == 0, "temporary file created before validation")
  end)
end)

run("HTTP-02 default timeouts, body, headers, status and cleanup", function()
  local body, ok, status = with_fakes({
    pipe = { read_value = "201" },
    out_body = "captured body",
  }, function(state)
    local result_body, result_ok, result_status = http.request({
      url = "http://127.0.0.1:1/request",
      headers = { { "X-Test", "value" } },
      body = "payload",
      capture_status = true,
    })
    check(state.tmp_calls == 3, "expected body, output and config files")
    local command = state.commands[1].command
    check(state.commands[1].mode == "r", "popen mode")
    check(contains(command, "--connect-timeout 10"), "default connect timeout")
    check(contains(command, "--max-time 60"), "default max time")
    check(contains(command, "--max-filesize 16777216"), "default size limit")
    check(contains(command, "-K "), "curl config flag")
    check(state.handles[state.temp_paths[1]].writes[1] == "payload", "body content")
    local config = state.handles[state.temp_paths[3]].writes[1]
    check(contains(config, 'url = "http://127.0.0.1:1/request"'), "config url")
    check(contains(config, 'header = "X-Test: value"'), "config header")
    check(contains(config, 'request = "POST"'), "config method")
    check(contains(config, 'data-binary = "@' .. state.temp_paths[1] .. '"'),
      "config body file")
    check(contains(config, 'output = "' .. state.temp_paths[2] .. '"'),
      "config output file")
    check(contains(config, 'write-out = "%{http_code}"'), "config status output")
    check(state.handles[state.temp_paths[1]].closed == 1, "body close")
    check(state.handles[state.temp_paths[2]].closed == 1, "response close")
    check(state.handles[state.temp_paths[3]].closed == 1, "config close")
    check(state.pipe.closed == 1, "pipe close")
    check_cleaned(state)
    return result_body, result_ok, result_status
  end)
  check(body == "captured body", "captured body")
  check(ok == true, "request ok")
  check(status == 201, "captured status")
end)

run("HTTP-03 custom timeouts and curl flags", function()
  local body, ok, status = with_fakes({
    temp_names = { "praxo-http-body.tmp", "praxo-http-config.tmp" },
    pipe = { read_value = "response" },
  }, function(state)
    local result_body, result_ok, result_status = http.request({
      url = "http://127.0.0.1:1/",
      body = "data",
      method = "PUT",
      stream = true,
      fail = true,
      max_bytes = 1024,
      connect_timeout = 0.25,
      max_time = 2.5,
    })
    local command = state.commands[1].command
    check(contains(command, "--connect-timeout 0.25"), "custom connect timeout")
    check(contains(command, "--max-time 2.5"), "custom max time")
    check(contains(command, "--max-filesize 1024"), "custom size limit")
    check(contains(command, " -N -f -K "), "stream and fail flags")
    check_cleaned(state)
    return result_body, result_ok, result_status
  end)
  check(body == "response" and ok == true and status == nil, "custom request result")
end)

run("HTTP-04 temporary open failure cleans up", function()
  expect_error({
    open = function(path, mode)
      if path == "praxo-http-body.tmp" and mode == "wb" then
        return nil, "disk unavailable"
      end
    end,
  }, {
    url = "http://127.0.0.1/",
    body = "payload",
    capture_status = true,
  }, "cannot open temporary file")
end)

run("HTTP-05 write failure closes handle and cleans up", function()
  with_fakes({
    write_handle = function(path)
      if path == "praxo-http-body.tmp" then return { write_error = "disk full" } end
    end,
  }, function(state)
    local ok, failure = pcall(http.request, {
      url = "http://127.0.0.1/",
      body = "payload",
      capture_status = true,
    })
    check(not ok and contains(failure, "cannot write temporary file")
      and contains(failure, "disk full"), "write failure: " .. tostring(failure))
    check(state.tmp_calls == 1, "expected only body temp file")
    check(state.handles[state.temp_paths[1]].closed == 1, "failed write handle not closed")
    check_cleaned(state)
  end)
end)

run("HTTP-06 write exception on config cleans up every stage", function()
  with_fakes({
    write_handle = function(path)
      if path == "praxo-http-config.tmp" then return { write_throw = "write threw" } end
    end,
  }, function(state)
    local ok, failure = pcall(http.request, {
      url = "http://127.0.0.1/",
      body = "payload",
      capture_status = true,
    })
    check(not ok and contains(failure, "cannot write temporary file")
      and contains(failure, "write threw"), "write exception: " .. tostring(failure))
    check(state.tmp_calls == 3, "expected all temp files before config write")
    check(state.handles[state.temp_paths[1]].closed >= 1, "body handle not closed")
    check(state.handles[state.temp_paths[3]].closed >= 1, "config handle not closed")
    check_cleaned(state)
  end)
end)

run("HTTP-07 close failure propagates and cleans up", function()
  with_fakes({
    write_handle = function(path)
      if path == "praxo-http-body.tmp" then return { close_error = "close failed" } end
    end,
  }, function(state)
    local ok, failure = pcall(http.request, {
      url = "http://127.0.0.1/",
      body = "payload",
      capture_status = true,
    })
    check(not ok and contains(failure, "cannot close temporary file")
      and contains(failure, "close failed"), "close failure: " .. tostring(failure))
    check(state.handles[state.temp_paths[1]].closed == 1, "close attempted")
    check_cleaned(state)
  end)
end)

run("HTTP-08 temporary name failure is reported", function()
  local ok, failure = with_fakes({ tmpname_error = "no temp names" }, function()
    return pcall(http.request, { url = "http://127.0.0.1/", body = "payload" })
  end)
  check(not ok and contains(failure, "cannot create temporary path")
    and contains(failure, "no temp names"), "tmpname failure: " .. tostring(failure))
  ok, failure = with_fakes({ tmpname_throw = "tmpname threw" }, function()
    return pcall(http.request, { url = "http://127.0.0.1/", body = "payload" })
  end)
  check(not ok and contains(failure, "tmpname threw"), "tmpname exception: " .. tostring(failure))
end)

run("HTTP-09 popen failure cleans up", function()
  expect_error({
    popen = function() return nil, "spawn failed" end,
  }, {
    url = "http://127.0.0.1/",
    body = "payload",
    capture_status = true,
  }, "cannot start curl")
end)
