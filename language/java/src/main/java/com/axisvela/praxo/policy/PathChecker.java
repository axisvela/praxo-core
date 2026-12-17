package com.axisvela.praxo.policy;

import com.axisvela.praxo.PraxoException;

import java.io.File;
import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.LinkOption;
import java.nio.file.Path;
import java.nio.file.Paths;
import java.util.ArrayList;
import java.util.List;
import java.util.Locale;
import java.util.Set;

public final class PathChecker {
    public record Grant(String root, String access) {
    }

    private static final Set<String> ACCESS = Set.of("read", "write", "readwrite");
    private final List<Grant> grants;

    public PathChecker(List<Grant> grants) {
        List<Grant> resolved = new ArrayList<>();
        for (Grant grant : grants) {
            if (grant.root() == null || grant.root().isEmpty()) {
                throw PraxoException.policy("policy: path grant root is required");
            }
            if (!ACCESS.contains(grant.access())) {
                throw PraxoException.policy(
                        "policy: invalid grant access " + grant.access());
            }
            resolved.add(new Grant(resolve(grant.root()), grant.access()));
        }
        this.grants = List.copyOf(resolved);
    }

    public Decision check(String target, String need) {
        if (!ACCESS.contains(need)) {
            throw PraxoException.policy(
                    "policy: invalid requested access " + need);
        }
        if (grants.isEmpty()) {
            return Decision.deny("no allowed roots");
        }
        String resolved = resolve(target);
        String matched = "";
        for (Grant grant : grants) {
            if (!within(grant.root(), resolved)) {
                continue;
            }
            matched = grant.root();
            if (allows(grant.access(), need)) {
                return Decision.allow("path within " + grant.root());
            }
        }
        if (!matched.isEmpty()) {
            return Decision.deny(
                    "path within " + matched + " but the grant is insufficient");
        }
        return Decision.deny("path outside allowed roots");
    }

    public boolean allowed(String target, String need) {
        try {
            return check(target, need).allowed();
        } catch (PraxoException error) {
            return false;
        }
    }

    private static final int MAX_RESOLVE_STEPS = 256;

    // resolve walks the target the way the filesystem would: a symlink is
    // followed before a later ".." is applied, and a missing leaf is kept
    // literal. Resolving ".." lexically first (toAbsolutePath().normalize())
    // would collapse "link/.." using the link name instead of its target and
    // let a check pass for a path that actually opens outside the root.
    private static String resolve(String value) {
        Path raw;
        try {
            Path path = Paths.get(value);
            if (!path.isAbsolute() && path.getRoot() != null) {
                throw PraxoException.policy(
                        "policy: drive-relative path is not allowed");
            }
            raw = path.isAbsolute()
                    ? path
                    : Paths.get(System.getProperty("user.dir")).resolve(value);
        } catch (RuntimeException error) {
            throw PraxoException.policy(
                    "policy: resolve " + value + ": " + error);
        }
        return resolveComponents(raw, 0).toString();
    }

    private static Path resolveComponents(Path raw, int steps) {
        if (steps > MAX_RESOLVE_STEPS) {
            throw PraxoException.policy(
                    "policy: resolve " + raw + ": too many components");
        }
        Path resolved = raw.getRoot();
        int count = raw.getNameCount();
        for (int index = 0; index < count; index++) {
            Path name = raw.getName(index);
            String part = name.toString();
            if (part.isEmpty() || ".".equals(part)) {
                continue;
            }
            if ("..".equals(part)) {
                resolved = parentOf(resolved);
                continue;
            }
            Path candidate = resolved == null ? name : resolved.resolve(name);
            if (Files.isSymbolicLink(candidate)) {
                Path link;
                try {
                    link = Files.readSymbolicLink(candidate);
                } catch (IOException error) {
                    throw PraxoException.policy(
                            "policy: resolve " + candidate + ": " + error);
                }
                Path base = link.isAbsolute()
                        ? link
                        : parentOf(candidate).resolve(link);
                Path combined = base;
                for (int rest = index + 1; rest < count; rest++) {
                    combined = combined.resolve(raw.getName(rest));
                }
                return resolveComponents(combined, steps + 1);
            }
            if (Files.exists(candidate, LinkOption.NOFOLLOW_LINKS)) {
                try {
                    resolved = candidate.toRealPath();
                } catch (IOException error) {
                    throw PraxoException.policy(
                            "policy: resolve " + candidate + ": " + error);
                }
            } else {
                resolved = candidate;
            }
        }
        return resolved == null ? raw : resolved;
    }

    private static Path parentOf(Path path) {
        if (path == null) {
            return null;
        }
        Path parent = path.getParent();
        return parent != null ? parent : path;
    }

    private static boolean within(String root, String target) {
        String rootValue = normalize(root);
        String targetValue = normalize(target);
        String prefix = rootValue.endsWith(File.separator)
                ? rootValue : rootValue + File.separator;
        return rootValue.equals(targetValue)
                || (targetValue.length() > rootValue.length()
                    && targetValue.startsWith(prefix));
    }

    private static String normalize(String value) {
        String normalized = Paths.get(value).normalize().toString();
        return System.getProperty("os.name").toLowerCase(Locale.ROOT)
                .contains("win")
                ? normalized.toLowerCase(Locale.ROOT)
                : normalized;
    }

    private static boolean allows(String grant, String need) {
        return switch (need) {
            case "read" -> grant.equals("read") || grant.equals("readwrite");
            case "write" -> grant.equals("write") || grant.equals("readwrite");
            default -> grant.equals("readwrite");
        };
    }
}
