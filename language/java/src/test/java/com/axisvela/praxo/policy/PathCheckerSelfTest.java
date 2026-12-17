package com.axisvela.praxo.policy;

import com.axisvela.praxo.PraxoException;

import java.nio.file.Paths;
import java.util.List;
import java.util.Locale;

public final class PathCheckerSelfTest {
    private PathCheckerSelfTest() {
    }

    public static void main(String[] args) {
        expectPolicyError(() -> new PathChecker(
                List.of(new PathChecker.Grant("", "read"))));
        expectPolicyError(() -> new PathChecker(
                List.of(new PathChecker.Grant(".", "execute"))));
        PathChecker current = new PathChecker(
                List.of(new PathChecker.Grant(".", "read")));
        String inside = Paths.get("").toAbsolutePath()
                .resolve("inside-nonexistent").toString();
        require(current.check(inside, "read").allowed(),
                "current directory descendant denied");
        require(!current.check("/outside", "read").allowed(),
                "current directory absolute target allowed");
        require(!current.check("../outside", "read").allowed(),
                "current directory parent target allowed");
        String osName = System.getProperty("os.name", "").toLowerCase(Locale.ROOT);
        if (osName.contains("win")) {
            PathChecker drive = new PathChecker(
                    List.of(new PathChecker.Grant("C:/safe", "read")));
            expectPolicyError(() -> drive.check("C:safe/file", "read"));
        } else {
            PathChecker root = new PathChecker(
                    List.of(new PathChecker.Grant("/", "read")));
            require(root.check("/outside", "read").allowed(),
                    "filesystem root descendant denied");
        }
        System.out.println("path checker self-test passed");
    }

    private static void expectPolicyError(Runnable action) {
        try {
            action.run();
            throw new AssertionError("expected POLICY_ERROR");
        } catch (PraxoException error) {
            require("POLICY_ERROR".equals(error.code), "policy error code");
        }
    }

    private static void require(boolean condition, String message) {
        if (!condition) {
            throw new AssertionError(message);
        }
    }
}
