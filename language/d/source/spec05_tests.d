module spec05_tests;

import std.stdio : stderr;

import spec05.run : runSpec05All;

int main(string[] args) {
    try {
        runSpec05All(args.length > 1 ? args[1] : "", false, true);
        return 0;
    } catch (Exception error) {
        stderr.writeln("SPEC05 D tests failed: ", error.toString());
        stderr.flush();
        return 1;
    }
}
