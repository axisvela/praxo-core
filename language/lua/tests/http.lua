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

run("HTTP-18 line callback streams incrementally and enforces bounds", function()
  local lines = { "first", "", "third" }
  local index = 0
  local seen = {}
  local body, ok = with_fakes({
    temp_names = { "praxo-http-config.tmp" },
    pipe = {
      read_hook = function()
        index = index + 1
        return lines[index]
      end,
    },
  }, function(state)
    local result_body, result_ok = http.request({
      url = "http://127.0.0.1/",
      stream = true,
      on_line = function(line) seen[#seen + 1] = line end,
    })
    check(state.tmp_calls == 1, "expected only config temp file")
    check(state.pipe.closed == 1, "pipe close")
    check_cleaned(state)
    return result_body, result_ok
  end)
  check(body == "first\n\nthird" and ok == true, "line stream body")
  check(#seen == 3 and seen[1] == "first" and seen[2] == "" and seen[3] == "third",
    "line callback order")

  local limited = { "123", "456" }
  local limited_index = 0
  local limited_body, limited_ok = with_fakes({
    temp_names = { "praxo-http-config.tmp" },
    pipe = {
      read_hook = function()
        limited_index = limited_index + 1
        return limited[limited_index]
      end,
    },
  }, function(state)
    local result_body, result_ok = http.request({
      url = "http://127.0.0.1/",
      max_bytes = 6,
      on_line = function() end,
    })
    check(state.pipe.closed == 1, "oversized pipe close")
    check_cleaned(state)
    return result_body, result_ok
  end)
  check(limited_body == "" and limited_ok == false, "line stream size budget")

  with_fakes({
    temp_names = { "praxo-http-config.tmp" },
    pipe = { read_value = "line" },
  }, function(state)
    local call_ok, failure = pcall(http.request, {
      url = "http://127.0.0.1/",
      on_line = function() error("callback failed") end,
    })
    check(not call_ok and contains(failure, "line callback failed")
      and contains(failure, "callback failed"), "callback failure: " .. tostring(failure))
    check(state.pipe.closed == 1, "failed callback closes pipe")
    check_cleaned(state)
  end)

  expect_error({}, { url = "http://127.0.0.1/", on_line = "bad" }, "invalid line callback")
  expect_error({}, {
    url = "http://127.0.0.1/",
    on_line = function() end,
    capture_status = true,
  }, "cannot be combined")
end)

run("HTTP-20 shell metacharacters stay in bounded curl config", function()
  local body, ok = with_fakes({
    temp_names = { "praxo-http-body.tmp", "praxo-http-out.tmp", "praxo-http-config.tmp" },
  }, function(state)
    local result_body, result_ok = http.request({
      url = "http://127.0.0.1:1/$(touch injected)",
      headers = {
        { "X-Test", 'value"; touch injected; echo "' },
      },
      body = '{"x":"$(touch injected)"}',
    })
    local command = state.commands[1].command
    check(not contains(command, "$(touch injected)"), "request value leaked into shell command")
    check(not contains(command, "touch injected"), "shell metacharacters leaked into command")
    check(contains(command, "-q "), "curl startup config not ignored")
    check(contains(command, "-K "), "config path missing")
    local config = state.handles[state.temp_paths[2]].writes[1]
    check(contains(config, 'url = "http://127.0.0.1:1/$(touch injected)"'),
      "url quoting changed")
    check(contains(config, 'header = "X-Test: value\\"; touch injected; echo \\""'),
      "header escaping changed")
    check_cleaned(state)
    return result_body, result_ok
  end)
  check(body == "" and ok == true, "configuration-only request result")
end)

run("HTTP-21 platform temporary path quoting rejects or escapes shell syntax", function()
  if package.config:sub(1, 1) == "\\" then
    with_fakes({ temp_names = { 'bad"path.tmp' } }, function(state)
      local call_ok, failure = pcall(http.request, { url = "http://127.0.0.1/" })
      check(not call_ok and contains(failure, "invalid temporary path"),
        "windows quote path accepted: " .. tostring(failure))
      check_cleaned(state)
    end)
    with_fakes({ temp_names = { "bad!path.tmp" } }, function(state)
      local call_ok, failure = pcall(http.request, { url = "http://127.0.0.1/" })
      check(not call_ok and contains(failure, "invalid temporary path"),
        "windows delayed-expansion path accepted: " .. tostring(failure))
      check_cleaned(state)
    end)
  else
    with_fakes({ temp_names = { "safe'; touch injected; '.tmp" } }, function(state)
      local call_ok, failure = pcall(http.request, { url = "http://127.0.0.1/" })
      check(call_ok, "posix quoted path rejected: " .. tostring(failure))
      local command = state.commands[1].command
      check(contains(command, "'safe'\\''; touch injected; '\\''.tmp'"),
        "posix single-quote escaping changed: " .. tostring(command))
      check_cleaned(state)
    end)
  end
end)

run("HTTP-19 default model adapters emit deltas as SSE lines arrive", function()
  local http_adapter = require("praxo.adapters.http")
  local errors = require("praxo.errors")
  local models = require("praxo.models")
  local openai = require("praxo.adapters.openai_compatible")
  local anthropic = require("praxo.adapters.anthropic")
  local gemini = require("praxo.adapters.gemini")
  local original = http_adapter.request
  local request = models.request({
    messages = { models.message_text(models.USER, "hi") },
  })
  local function verify(adapter, api_key, lines, expected_content)
    local deltas = {}
    local emitted_before_completion = false
    local body = table.concat(lines, "\n")
    http_adapter.request = function(opts)
      check(type(opts.on_line) == "function", "default transport missing on_line")
      for index, line in ipairs(lines) do
        opts.on_line(line)
        if index < #lines and #deltas > 0 then emitted_before_completion = true end
      end
      return body, true
    end
    local ok, result = pcall(adapter.stream, request, function(delta)
      deltas[#deltas + 1] = delta
    end)
    http_adapter.request = original
    if not ok then error(result, 0) end
    check(emitted_before_completion, "delta not emitted before stream completion")
    check(#deltas == 2 and deltas[1] == "he" and deltas[2] == "llo", "default stream deltas")
    check(result.message.content == expected_content, "default stream content")
  end
  local ok, failure = pcall(function()
    verify(openai.new({
      base_url = "http://example.test/v1",
      model = "test-model",
    }), nil, {
      'data: {"choices":[{"delta":{"content":"he"}}]}',
      "",
      'data: {"choices":[{"delta":{"content":"llo"}}]}',
      "",
      'data: {"choices":[{"delta":{},"finish_reason":"stop"}]}',
      "",
      "data: [DONE]",
    }, "hello")
    verify(anthropic.new({
      base_url = "http://example.test",
      model = "test-model",
      api_key = "key",
    }), "key", {
      'data: {"type":"message_start","message":{"usage":{"input_tokens":2}}}',
      "",
      'data: {"type":"content_block_start","index":0,"content_block":{"type":"text","text":""}}',
      "",
      'data: {"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"he"}}',
      "",
      'data: {"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"llo"}}',
      "",
      'data: {"type":"message_delta","delta":{"stop_reason":"end_turn"},"usage":{"output_tokens":2}}',
      "",
      'data: {"type":"message_stop"}',
    }, "hello")
    verify(gemini.new({
      base_url = "http://example.test",
      model = "test-model",
      api_key = "key",
    }), "key", {
      'data: {"candidates":[{"content":{"parts":[{"text":"he"}]}}]}',
      "",
      'data: {"candidates":[{"content":{"parts":[{"text":"llo"}]}}]}',
      "",
      'data: {"candidates":[{"content":{"parts":[]},"finishReason":"STOP"}]}',
    }, "hello")
  end)
  http_adapter.request = original
  if not ok then error(failure, 0) end
  check(errors ~= nil, "errors module loaded")
end)
