local agent = require("praxo.agent")
local json = require("praxo.json")
local kelivela = require("kelivela")

local M = {}

function M.open(endpoint, token, template_id, template_version, key)
  assert(key and key ~= "", "idempotencyKey is required")
  local client = kelivela.new(endpoint, token)
  local sandbox = client:create_sandbox(key, {
    templateId = template_id,
    templateVersion = template_version,
    ttlSeconds = 60,
    capabilities = { "files.read", "files.write", "commands.execute" },
    requirements = { network = "deny", isolation = "none" },
  })
  sandbox = client:wait_sandbox(sandbox.id, 30, false)
  return { client = client, sandbox = sandbox, cleanup = "destroy" }
end

function M.attach(endpoint, token, sandbox_id, cleanup)
  local client = kelivela.new(endpoint, token)
  return { client = client, sandbox = client:attach_sandbox(sandbox_id),
    cleanup = cleanup or "destroy" }
end

function M.tools(session)
  local client = session.client
  local id = session.sandbox.id
  return {
    agent.func_tool("fs.read", "Read a UTF-8 file from the remote sandbox.",
      function(args)
        local data = client:read_file(id, args.path)
        return { path = args.path, content = data }
      end),
    agent.func_tool("fs.write", "Write a UTF-8 file in the remote sandbox.",
      function(args)
        return client:write_file(id, args.path, args.content)
      end),
    agent.func_tool("fs.list", "List files in a remote sandbox directory.",
      function(args)
        return { entries = client:list_entries(id, args.path or "") }
      end),
    agent.func_tool("fs.delete", "Delete a file or directory in the remote sandbox.",
      function(args)
        client:delete_file(id, args.path, args.recursive == true)
        return { path = args.path, status = "deleted" }
      end),
    agent.func_tool("fs.execute", "Execute a command in the remote sandbox.",
      function(args)
        local operation = client:submit_operation(id, tostring(os.time()),
          { kind = "command", argv = args.command, timeoutMs = args.timeoutMs or 30000 })
        local result = client:wait_operation(operation.id, 35)
        return {
          exitCode = result.exitCode or 0,
          stdout = result.stdout or "",
          stderr = result.stderr or "",
        }
      end),
  }
end

function M.close(session)
  if session.cleanup == "detach" then return session.sandbox end
  session.client:close_sandbox(session.sandbox.id, tostring(os.time()))
  return session.client:wait_sandbox_closed(session.sandbox.id, 30)
end

return M
