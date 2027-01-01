module spec05.run;

import std.conv : to;
import std.stdio : stdout, writeln;

import spec05.support;
import spec05.vectors;
import spec05.cor;
import lifecycle_tests : runLifecycleTests;

int runSpec05All(string specRoot = "", bool optional = false, bool verbose = true) {
    const string root = findSpec05Root(specRoot);
    if (root.length == 0) {
        if (optional) {
            if (verbose) writeln("SPEC05 fixtures unavailable; skipped");
            return 0;
        }
        throw new Exception("contract-0.5.0 fixtures not found");
    }
    int vectorTotal = 0;
    foreach (name; ["correlation.json", "propagation.json", "mapping.json"]) {
        auto fixture = readFixture05(root, name);
        vectorTotal += runVectorFixture(fixture, name, verbose);
    }
    check05(vectorTotal == 56, "expected 56 vectors, got " ~ to!string(vectorTotal));
    auto corFixture = readFixture05(root, "cor.json");
    const int corTotal = runCorFixture(corFixture, "cor.json", verbose);
    check05(corTotal == 24, "expected 24 cor scenarios, got " ~ to!string(corTotal));
    runLifecycleTests();
    if (verbose) {
        writeln("SPEC05-D-PASS vectors=", vectorTotal, " cor=", corTotal,
            " token=spec05-d-all-suites-passed");
        stdout.flush();
    }
    return vectorTotal + corTotal;
}
