module KelivelaAdapter

import KelivelaOpen
using PraxoCore

export KelivelaConfig, KelivelaSession, kelivela_open, kelivela_attach

mutable struct KelivelaConfig
    endpoint::String
    token::String
    template_id::String
    template_version::String
    ttl_seconds::Int
    capabilities::Vector{String}
    network::String
    isolation::String
    cleanup::String
end

function KelivelaConfig(endpoint::AbstractString, token::AbstractString,
    template_id::AbstractString, template_version::AbstractString)
    KelivelaConfig(String(endpoint), String(token), String(template_id),
        String(template_version), 60,
        ["files.read", "files.write", "commands.execute"],
        "deny", "none", "destroy")
end

function validate(config::KelivelaConfig)
    startswith(config.endpoint, "https://") ||
        startswith(config.endpoint, "http://127.") ||
        startswith(config.endpoint, "http://localhost") ||
        error("endpoint must use https or loopback http")
    isempty(config.token) && error("token is required")
    (isempty(config.template_id) || isempty(config.template_version)) &&
        error("template id and version are required")
    config.cleanup in ["destroy", "detach"] ||
        error("cleanup must be destroy or detach")
end

mutable struct KelivelaSession
    client::KelivelaOpen.Client
    sandbox::Dict{String,Any}
    cleanup::String
end

kelivela_id(session::KelivelaSession) = session.sandbox["id"]

function kelivela_open(config::KelivelaConfig, key::AbstractString)
    validate(config)
    isempty(key) && error("idempotencyKey is required")
    client = KelivelaOpen.Client(config.endpoint, config.token)
    sandbox = KelivelaOpen.create_sandbox(client, key, Dict(
        "templateId" => config.template_id,
        "templateVersion" => config.template_version,
        "ttlSeconds" => config.ttl_seconds,
        "capabilities" => config.capabilities,
        "requirements" => Dict("network" => config.network,
                               "isolation" => config.isolation)))
    sandbox = KelivelaOpen.wait_sandbox(client, sandbox["id"], 30)
    sandbox["state"] == "ready" ||
        throw(KelivelaOpen.APIError(0, "UNAVAILABLE", "sandbox is $(sandbox["state"])", "", ""))
    KelivelaSession(client, sandbox, config.cleanup)
end

function kelivela_attach(config::KelivelaConfig, sandbox_id::AbstractString)
    validate(config)
    client = KelivelaOpen.Client(config.endpoint, config.token)
    KelivelaSession(client, KelivelaOpen.attach_sandbox(client, sandbox_id), config.cleanup)
end

function kelivela_read(session::KelivelaSession, path)
    KelivelaOpen.read_file(session.client, kelivela_id(session), path)[1]
end

function kelivela_write(session::KelivelaSession, path, data)
    KelivelaOpen.write_file(session.client, kelivela_id(session), path, data)
end

function kelivela_list(session::KelivelaSession, path)
    KelivelaOpen.list_entries(session.client, kelivela_id(session), path)
end

function kelivela_delete(session::KelivelaSession, path, recursive)
    KelivelaOpen.delete_file(session.client, kelivela_id(session), path; recursive=recursive)
end

function kelivela_execute(session::KelivelaSession, argv, cwd, timeout_ms)
    isempty(argv) && error("argv is required")
    body = Dict("kind" => "command", "argv" => argv, "timeoutMs" => timeout_ms)
    isempty(cwd) || (body["dir"] = cwd)
    operation = KelivelaOpen.submit_operation(session.client, kelivela_id(session),
        string(rand(UInt64); base=16), body)
    operation = KelivelaOpen.wait_operation(session.client, operation["id"],
        (timeout_ms + 5000) / 1000.0)
    operation["state"] == "succeeded" ||
        throw(KelivelaOpen.APIError(0,
            get(get(operation, "error", Dict()), "code", "UNAVAILABLE"),
            "operation ended $(operation["state"])", "", operation["id"]))
    operation
end

function kelivela_close(session::KelivelaSession)
    session.cleanup == "detach" && return session.sandbox
    KelivelaOpen.close_sandbox(session.client, kelivela_id(session),
        string(rand(UInt64); base=16))
    KelivelaOpen.wait_sandbox_closed(session.client, kelivela_id(session), 30)
end

function kelivela_tools(session::KelivelaSession)
    [
        FuncTool("fs.read", "Read a UTF-8 file from the remote sandbox.",
            args -> Dict("path" => args["path"],
                         "content" => String(kelivela_read(session, args["path"])))),
        FuncTool("fs.write", "Write a UTF-8 file in the remote sandbox.",
            args -> kelivela_write(session, args["path"], args["content"])),
        FuncTool("fs.list", "List files in a remote sandbox directory.",
            args -> Dict("entries" => kelivela_list(session, get(args, "path", "")))),
        FuncTool("fs.delete", "Delete a file or directory in the remote sandbox.",
            args -> begin
                kelivela_delete(session, args["path"], get(args, "recursive", false))
                Dict("path" => args["path"], "status" => "deleted")
            end),
        FuncTool("fs.execute", "Execute a command in the remote sandbox.",
            args -> begin
                operation = kelivela_execute(session, args["command"],
                    get(args, "cwd", ""), get(args, "timeoutMs", 30000))
                Dict("exitCode" => get(operation, "exitCode", 0),
                     "stdout" => get(operation, "stdout", ""),
                     "stderr" => get(operation, "stderr", ""))
            end),
    ]
end

end
