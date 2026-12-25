module spec04.run;

import core.runtime : rt_init;
import core.thread : thread_attachThis;
import std.process : environment;
import std.stdio : stdout, writeln;

import spec04.support;
import spec04.governance : governanceSuite;
import spec04.configuration : configurationSuite;
import spec04.lifecycle : lifecycleSuite;
import spec04.delegation : delegationSuite;
import spec04.delegation_agent : delegationAgentSuite;

int runSpec04All(string specRoot = "") {
    if (specRoot.length > 0) setSpecRootOverride(specRoot);
    writeln("SPEC04 D module=", __FILE__, " specRoot=", specRoot04());
    stdout.flush();
    governanceSuite();
    stdout.flush();
    configurationSuite();
    stdout.flush();
    lifecycleSuite();
    stdout.flush();
    delegationSuite();
    stdout.flush();
    delegationAgentSuite();
    stdout.flush();
    writeln("SPEC04-D-PASS governance=11 manifest=40 scenarios=8 traces=17 realAgent=11 token=spec04-d-all-suites-passed");
    stdout.flush();
    return 0;
}

export extern(C) int praxo_d_spec04_run() {
    try {
        rt_init();
        thread_attachThis();
        auto specRoot = environment.get("PRAXO_SPEC_ROOT", "");
        return runSpec04All(specRoot);
    } catch (Throwable error) {
        import std.stdio : stderr;
        stderr.writeln("SPEC04 D suite failed: ", error.toString());
        stderr.flush();
        return 1;
    }
}
