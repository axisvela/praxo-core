package com.axisvela.praxo.conformance;

import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.Comparator;
import java.util.List;
import javax.tools.ToolProvider;

public final class ApiSignaturesSelfTest {
    public static class Surface<T extends Number> implements AutoCloseable {
        public static final String VALUE = "value";
        public List<T> values;

        public Surface(String input) throws IOException {
        }

        protected Surface(int input) {
        }

        public T convert(String input) throws IOException {
            return null;
        }

        public T convert(int input) {
            return null;
        }

        protected void hook() {
        }

        private void hidden() {
        }

        public void close() {
        }
    }

    public static void main(String[] args) throws Exception {
        var lines = ApiSignatures.describe(Surface.class);
        check(lines.stream().anyMatch(line -> line.contains("<T extends java.lang.Number>")),
                "generic bounds missing");
        check(lines.stream().anyMatch(line -> line.contains("implements java.lang.AutoCloseable")),
                "interface missing");
        check(lines.stream().anyMatch(line -> line.contains("Surface(java.lang.String) throws java.io.IOException")),
                "constructor signature missing");
        check(lines.stream().filter(line -> line.contains(".convert(")).count() == 2,
                "overloads collapsed");
        check(lines.stream().anyMatch(line -> line.contains("public T ")
                && line.contains("throws java.io.IOException")), "generic return or throws missing");
        check(lines.stream().anyMatch(line -> line.contains("java.util.List<T>")),
                "generic field missing");
        check(lines.stream().anyMatch(line -> line.endsWith(" = \"value\"")), "constant missing");
        check(lines.stream().anyMatch(line -> line.contains("protected void") && line.contains(".hook()")),
                "protected method missing");
        check(lines.stream().noneMatch(line -> line.contains(".hidden()")), "private method exposed");
        var empty = Files.createTempDirectory("praxo-api-empty");
        try {
            try {
                ApiSignatures.snapshot(empty);
                throw new AssertionError("empty classes accepted");
            } catch (IllegalArgumentException expected) {
                check(expected.getMessage().contains("no public SDK classes"), "empty directory error");
            }
        } finally {
            Files.delete(empty);
        }
        detectsSignatureDrift();
        Path snapshot = Files.createTempFile("praxo-api-lines", ".txt");
        try {
            String content = "# API\npublic String value()\n";
            Files.writeString(snapshot, content);
            check(ConformanceUtil.snapshotMatches(snapshot, content), "LF snapshot rejected");
            Files.writeString(snapshot, content.replace("\n", "\r\n"));
            check(ConformanceUtil.snapshotMatches(snapshot, content), "CRLF snapshot rejected");
            check(!ConformanceUtil.snapshotMatches(snapshot, content.replace("String", "Number")),
                    "signature change hidden by newline normalization");
            check(!ConformanceUtil.snapshotMatches(snapshot, content.stripTrailing()),
                    "missing final newline silently accepted");
            Files.writeString(snapshot, content.replace("\n", "\r"));
            check(!ConformanceUtil.snapshotMatches(snapshot, content), "bare CR silently accepted");
        } finally {
            Files.delete(snapshot);
        }
        System.out.println("API signatures ok");
    }

    private static void detectsSignatureDrift() throws Exception {
        Path root = Files.createTempDirectory("praxo-signature-drift");
        String source = """
                package com.axisvela.praxo.fixture;
                public class Fixture<T extends Number> extends java.util.ArrayList<T>
                        implements AutoCloseable {
                    public static final int VALUE = 1;
                    public T field;
                    public Fixture(String arg) {}
                    public T convert(String arg) throws java.io.IOException { return null; }
                    public T convert(int arg) { return null; }
                    public void close() {}
                }
                """;
        try {
            String baseline = compileSnapshot(root, source);
            check(baseline.equals(compileSnapshot(root, source)), "snapshot is nondeterministic");
            try {
                ApiSignatures.main(new String[]{"--check", root.resolve("classes").toString()});
                throw new AssertionError("stale signatures passed the command-line gate");
            } catch (IllegalStateException expected) {
                check(expected.getMessage().contains("API signatures are stale"), "stale gate error");
            }
            for (String changed : List.of(
                    source.replace("T extends Number", "T extends java.io.Serializable"),
                    source.replace("java.util.ArrayList", "java.util.LinkedList"),
                    source.replace("VALUE = 1", "VALUE = 2"),
                    source.replace("public T field", "protected Number field"),
                    source.replace("Fixture(String arg)", "Fixture(int arg)"),
                    source.replace("convert(String arg)", "convert(CharSequence arg)"),
                    source.replace("public T convert(String", "public Number convert(String"),
                    source.replace("throws java.io.IOException", "throws ReflectiveOperationException"),
                    source.replace("public T convert(int arg) { return null; }", ""),
                    source.replace("public void close()", "public final void close()"))) {
                check(!baseline.equals(compileSnapshot(root, changed)), "API drift was not detected");
            }
            compileSnapshot(root, source.replace("extends java.util.ArrayList<T>", "extends Hidden")
                    + "\nclass Hidden {}\n");
            Files.delete(root.resolve("classes/com/axisvela/praxo/fixture/Hidden.class"));
            try {
                ApiSignatures.snapshot(root.resolve("classes"));
                throw new AssertionError("class loading failure silently skipped");
            } catch (LinkageError expected) {
            }
        } finally {
            try (var files = Files.walk(root)) {
                for (Path path : files.sorted(Comparator.reverseOrder()).toList()) {
                    Files.delete(path);
                }
            }
        }
    }

    private static String compileSnapshot(Path root, String source) throws Exception {
        Path input = root.resolve("Fixture.java");
        Path classes = Files.createDirectories(root.resolve("classes"));
        Files.writeString(input, source);
        var compiler = ToolProvider.getSystemJavaCompiler();
        check(compiler != null, "signature regression tests require a JDK");
        check(compiler.run(null, null, null, "--release", "21", "-d", classes.toString(),
                input.toString()) == 0, "fixture compilation failed");
        return ApiSignatures.snapshot(classes);
    }

    private static void check(boolean condition, String message) {
        if (!condition) {
            throw new AssertionError(message);
        }
    }
}
