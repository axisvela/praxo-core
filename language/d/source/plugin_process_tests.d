module plugin_process_tests;

import core.time : Duration, MonoTime, seconds;
import std.algorithm : canFind;
import std.stdio : writeln;
import praxo.plugin_process;

void main() {
    string python = "C:\\Python314\\python.exe";
    version (Posix)
        python = "python3";
    auto host = new ProcessHost(ProcessConfig(
        "com.example.echo",
        python,
        ["tests/fixtures/process_plugin.py"],
        "",
        Duration.zero,
        2.seconds,
    ));
    host.start();
    scope (exit) host.stop();
    auto response = host.invoke("tool.provider", "echo", "{\"text\":\"hi\"}");
    assert(cast(string) response == "{\"text\":\"hi\"}");
    assert(cast(string) host.invoke("tool.provider", "env", "PATH") == "");
    assert(host.invoke("tool.provider", "env", "PRAXOVELA_PLUGIN_TOKEN").length > 0);
    auto started = MonoTime.currTime;
    bool timedOut = false;
    try {
        host.invoke("tool.provider", "block", "");
    } catch (Exception error) {
        timedOut = error.msg.canFind("timed out");
    }
    assert(timedOut, "d plugin process timeout");
    assert(MonoTime.currTime - started < 5.seconds, "d timeout bound");
    writeln("d plugin process tests passed");
}
