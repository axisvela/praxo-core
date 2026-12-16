module policy_link_tests;

import std.file : exists, getcwd, mkdirRecurse, remove, rmdir, rmdirRecurse,
    write;
import std.path : buildPath;
import std.process : execute;
import praxo.models : PathGrant;
import praxo.runtime : PathChecker;

version (Windows) {
    private void makeLink(string target, string link) {
        auto result = execute(["cmd", "/d", "/c", "mklink", "/J", link, target]);
        if (result.status != 0) {
            throw new Exception("mklink failed: " ~ result.output);
        }
    }

    private void removeLink(string link) {
        if (exists(link)) rmdir(link);
    }
} else {
    private void makeLink(string target, string link) {
        import std.file : symlink;
        symlink(target, link);
    }

    private void removeLink(string link) {
        if (exists(link)) remove(link);
    }
}

private void check(bool condition, string message) {
    if (!condition) throw new Exception(message);
}

void runPolicyLinkTests() {
    auto base = buildPath(getcwd(), "build", "policy-link-test");
    if (exists(base)) rmdirRecurse(base);
    auto root = buildPath(base, "root");
    auto outside = buildPath(base, "outside");
    mkdirRecurse(root);
    mkdirRecurse(outside);
    write(buildPath(root, "ok.txt"), "ok");
    write(buildPath(outside, "secret.txt"), "secret");
    auto link = buildPath(root, "escape");
    makeLink(outside, link);
    scope (exit) {
        removeLink(link);
        if (exists(base)) rmdirRecurse(base);
    }
    auto checker = new PathChecker([PathGrant(root, "read")]);
    check(checker.check(buildPath(root, "ok.txt"), "read").allowed,
        "policy link allow");
    check(!checker.check(buildPath(link, "secret.txt"), "read").allowed,
        "policy link escape denied");
}
