include(joinpath(@__DIR__, "..", "src", "PraxoCore.jl"))

using .PraxoCore

python = Sys.iswindows() ? raw"C:\Python314\python.exe" : "python3"
fixture = joinpath(@__DIR__, "fixtures", "process_plugin.py")
ENV["PRAXO_TEST_PARENT_ONLY"] = "parent"
host = ProcessHost(ProcessConfig("com.example.echo", python; args=[fixture]))
start_plugin!(host)
try
    response = invoke_plugin(host, "tool.provider", "echo", "{\"text\":\"hi\"}")
    @assert String(response) == "{\"text\":\"hi\"}"
    parent = invoke_plugin(host, "tool.provider", "env", "PRAXO_TEST_PARENT_ONLY")
    @assert String(parent) == ""
    token = invoke_plugin(host, "tool.provider", "env", "PRAXOVELA_PLUGIN_TOKEN")
    @assert !isempty(token)
finally
    stop_plugin!(host)
end
slow = ProcessHost(ProcessConfig("com.example.echo", python;
    args=[fixture], invoke_timeout=0.2))
start_plugin!(slow)
try
    timed_out = false
    try
        invoke_plugin(slow, "tool.provider", "block", "")
    catch error
        timed_out = occursin("timed out", sprint(showerror, error))
    end
    @assert timed_out
    @assert !slow.active
    inactive = false
    try
        invoke_plugin(slow, "tool.provider", "echo", "")
    catch error
        inactive = occursin("not active", sprint(showerror, error))
    end
    @assert inactive
finally
    stop_plugin!(slow)
end
for method in ["wrong_id", "wrong_version"]
    wrong = ProcessHost(ProcessConfig("com.example.echo", python;
        args=[fixture], invoke_timeout=0.2))
    start_plugin!(wrong)
    try
        accepted = false
        try
            invoke_plugin(wrong, "tool.provider", method, "")
            accepted = true
        catch
        end
        @assert !accepted
        @assert !wrong.active
    finally
        stop_plugin!(wrong)
    end
end
println("julia plugin process tests passed")
