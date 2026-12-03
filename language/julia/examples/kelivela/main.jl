using PraxoCore
using Base64
import KelivelaOpen
include(joinpath(@__DIR__, "..", "..", "src", "adapters", "Kelivela.jl"))
using .KelivelaAdapter
using JSON

files = Dict{String,Vector{UInt8}}()
closed = Ref(false)

function transport(method, url, _headers, body)
    path = split(replace(url, r"^https?://[^/]+" => ""), '?')[1]
    parts = split(url, '?')
    query = length(parts) > 1 ? parts[2] : ""
    target = ""
    for item in split(query, '&')
        startswith(item, "path=") && (target = item[6:end])
    end
    send = (status, payload) -> (payload === nothing ? "" : JSON.json(payload), status)
    path == "/sandbox/v1/sandboxes" &&
        return send(202, Dict("id" => "sbx-demo", "state" => "creating"))
    path == "/sandbox/v1/sandboxes/sbx-demo" &&
        return send(200, Dict("id" => "sbx-demo",
            "state" => closed[] ? "closed" : "ready"))
    if endswith(path, "/files")
        if method == "PUT"
            files[target] = base64decode(JSON.parse(body)["contentBase64"])
            return send(200, Dict("path" => target, "name" => target,
                "size" => length(files[target])))
        elseif method == "DELETE"
            delete!(files, target)
            return send(204, nothing)
        end
        return send(200, Dict("path" => target, "name" => target,
            "contentBase64" => base64encode(files[target])))
    end
    endswith(path, "/entries") &&
        return send(200, Dict("entries" => [Dict("path" => name, "name" => name)
            for name in keys(files)]))
    endswith(path, "/operations") &&
        return send(202, Dict("id" => "op-demo", "sandboxId" => "sbx-demo",
            "kind" => "command", "state" => "queued"))
    startswith(path, "/sandbox/v1/operations/") &&
        return send(200, Dict("id" => "op-demo", "sandboxId" => "sbx-demo",
            "kind" => "command", "state" => "succeeded", "exitCode" => 0,
            "stdout" => "ok\n"))
    endswith(path, "/close") && (closed[] = true;
        return send(200, Dict("id" => "sbx-demo", "state" => "closed")))
    send(404, Dict("error" => Dict("code" => "NOT_FOUND")))
end

client = KelivelaOpen.Client("http://127.0.0.1:18080", "demo-token"; transport=transport)
session = KelivelaAdapter.KelivelaSession(
    client, Dict{String,Any}("id" => "sbx-demo"), "destroy")
tools = Dict(tool.name => tool for tool in KelivelaAdapter.kelivela_tools(session))
@assert sort(collect(keys(tools))) ==
        ["fs.delete", "fs.execute", "fs.list", "fs.read", "fs.write"]
tools["fs.write"].func(Dict("path" => "notes.txt", "content" => "hello from KELIVELA"))
@assert tools["fs.read"].func(Dict("path" => "notes.txt"))["content"] == "hello from KELIVELA"
@assert length(tools["fs.list"].func(Dict())) == 1
@assert tools["fs.execute"].func(Dict("command" => ["sh", "-c", "printf ok"]))["stdout"] == "ok\n"
KelivelaAdapter.kelivela_close(session)
@assert closed[]
println("kelivela example: ok")
