package com.axisvela.praxo.conformance;

import com.axisvela.praxo.util.Json;

import java.lang.reflect.Modifier;
import java.net.URLClassLoader;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.TreeSet;

public final class ApiSignatures {
    private ApiSignatures() {
    }

    public static void main(String[] args) throws Exception {
        boolean write = false;
        boolean candidate = false;
        Path classes = Path.of("target", "classes");
        for (String arg : args) {
            if (arg.equals("--write")) {
                write = true;
            } else if (arg.equals("--contract04")) {
                candidate = true;
            } else if (!arg.equals("--check")) {
                if (arg.startsWith("--")) {
                    throw new IllegalArgumentException("unknown option: " + arg);
                }
                classes = Path.of(arg);
            }
        }
        Path target = ConformanceUtil.repoRoot().resolve("language/java/api")
                .resolve(candidate ? "contract04.signatures.txt" : "signatures.txt");
        String content = snapshot(classes, candidate);
        if (write) {
            Files.writeString(target, content, StandardCharsets.UTF_8);
            System.out.println("wrote " + target);
        } else if (!ConformanceUtil.snapshotMatches(target, content)) {
            throw new IllegalStateException("API signatures are stale: " + target);
        } else {
            System.out.println("API signatures are current: " + target);
        }
    }

    static String snapshot(Path classes) throws Exception {
        return snapshot(classes, false);
    }

    static String snapshot(Path classes, boolean candidate) throws Exception {
        if (!Files.isDirectory(classes)) {
            throw new IllegalArgumentException("compiled classes directory missing: " + classes);
        }
        TreeSet<String> lines = new TreeSet<>();
        try (var paths = Files.walk(classes);
                var loader = new URLClassLoader(new java.net.URL[]{classes.toUri().toURL()},
                        ClassLoader.getPlatformClassLoader())) {
            for (Path file : paths.filter(path -> path.toString().endsWith(".class")).toList()) {
                String name = classes.relativize(file).toString().replace('\\', '.')
                        .replace('/', '.').replaceAll("\\.class$", "");
                if (!name.startsWith("com.axisvela.praxo.")
                        || name.startsWith("com.axisvela.praxo.conformance.")
                        || (name.startsWith("com.axisvela.praxo.portableconfig.Contract04") != candidate)) {
                    continue;
                }
                Class<?> type = Class.forName(name, false, loader);
                if (visible(type)) {
                    lines.addAll(describe(type));
                }
            }
        }
        if (lines.isEmpty()) {
            throw new IllegalArgumentException("no public SDK classes found: " + classes);
        }
        String header = candidate
                ? "# Unreleased contract04 surface; not a published release claim\n"
                : "";
        return header + "# PRAXO-CORE Java current API signatures\n\n" + String.join("\n", lines) + "\n";
    }

    private static boolean visible(Class<?> type) {
        for (Class<?> current = type; current != null; current = current.getEnclosingClass()) {
            if (!exported(current.getModifiers())) {
                return false;
            }
        }
        return true;
    }

    private static boolean exported(int modifiers) {
        return Modifier.isPublic(modifiers) || Modifier.isProtected(modifiers);
    }

    static TreeSet<String> describe(Class<?> type) throws Exception {
        TreeSet<String> lines = new TreeSet<>();
        String prefix = type.getName() + " :: ";
        lines.add(prefix + type.toGenericString());
        if (type.getGenericSuperclass() != null) {
            lines.add(prefix + "extends " + type.getGenericSuperclass().getTypeName());
        }
        for (var parent : type.getGenericInterfaces()) {
            lines.add(prefix + "implements " + parent.getTypeName());
        }
        if (type.isSealed()) {
            for (var child : type.getPermittedSubclasses()) {
                lines.add(prefix + "permits " + child.getName());
            }
        }
        for (var constructor : type.getDeclaredConstructors()) {
            if (exported(constructor.getModifiers()) && !constructor.isSynthetic()) {
                lines.add(prefix + constructor.toGenericString());
            }
        }
        for (var method : type.getDeclaredMethods()) {
            if (exported(method.getModifiers()) && !method.isSynthetic() && !method.isBridge()) {
                lines.add(prefix + method.toGenericString());
            }
        }
        for (var field : type.getDeclaredFields()) {
            int modifiers = field.getModifiers();
            if (exported(modifiers) && !field.isSynthetic()) {
                String value = "";
                if (Modifier.isPublic(modifiers) && Modifier.isStatic(modifiers)
                        && Modifier.isFinal(modifiers)
                        && (field.getType().isPrimitive() || field.getType() == String.class)) {
                    value = " = " + Json.stringify(field.get(null));
                }
                lines.add(prefix + field.toGenericString() + value);
            }
        }
        return lines;
    }
}
