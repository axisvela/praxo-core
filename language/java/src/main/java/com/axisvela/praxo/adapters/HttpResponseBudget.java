package com.axisvela.praxo.adapters;

import com.axisvela.praxo.PraxoException;

import java.io.BufferedReader;
import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.InputStreamReader;
import java.io.UncheckedIOException;
import java.nio.charset.StandardCharsets;
import java.util.Iterator;
import java.util.NoSuchElementException;
import java.util.Spliterator;
import java.util.Spliterators;
import java.util.stream.Stream;
import java.util.stream.StreamSupport;

final class HttpResponseBudget {
    static final int DEFAULT_LIMIT = 16 * 1024 * 1024;
    static final int STREAM_LIMIT = 64 * 1024 * 1024;
    static final int ERROR_LIMIT = 64 * 1024;
    private static final int MAX_LINE = 8 * 1024 * 1024;

    private HttpResponseBudget() {
    }

    static String readString(InputStream input, int limit, String provider)
            throws IOException {
        return readString(input, limit, provider, "MODEL_HTTP");
    }

    static String readString(
            InputStream input, int limit, String provider, String errorCode)
            throws IOException {
        ByteArrayOutputStream output = new ByteArrayOutputStream();
        byte[] buffer = new byte[8192];
        int total = 0;
        while (true) {
            int count = input.read(buffer);
            if (count < 0) {
                break;
            }
            total += count;
            if (total > limit) {
                throw new PraxoException(
                        errorCode,
                        provider + ": response exceeds size limit");
            }
            output.write(buffer, 0, count);
        }
        return output.toString(StandardCharsets.UTF_8);
    }

    static long addStreamBytes(long total, int amount, String provider) {
        if (amount > STREAM_LIMIT - total) {
            throw new PraxoException(
                    "MODEL_STREAM",
                    provider + ": stream exceeds size limit");
        }
        return total + amount;
    }

    static Stream<String> boundedLines(InputStream input, String provider) {
        BoundedLines lines = new BoundedLines(
                new BufferedReader(new InputStreamReader(
                        input, StandardCharsets.UTF_8)),
                provider);
        return StreamSupport.stream(
                Spliterators.spliteratorUnknownSize(
                        lines, Spliterator.ORDERED | Spliterator.NONNULL),
                false).onClose(lines::close);
    }

    private static final class BoundedLines implements Iterator<String>, AutoCloseable {
        private final BufferedReader reader;
        private final String provider;
        private String next;
        private boolean loaded;
        private long total;

        BoundedLines(BufferedReader reader, String provider) {
            this.reader = reader;
            this.provider = provider;
        }

        @Override
        public boolean hasNext() {
            if (!loaded) {
                try {
                    next = readLine();
                } catch (IOException error) {
                    throw new UncheckedIOException(error);
                }
                loaded = true;
            }
            return next != null;
        }

        @Override
        public String next() {
            if (!hasNext()) {
                throw new NoSuchElementException();
            }
            loaded = false;
            return next;
        }

        private String readLine() throws IOException {
            StringBuilder builder = new StringBuilder();
            int value;
            boolean found = false;
            while ((value = reader.read()) >= 0) {
                found = true;
                if (value == '\n') {
                    break;
                }
                if (builder.length() >= MAX_LINE) {
                    throw new PraxoException(
                            "MODEL_STREAM",
                            provider + ": stream line exceeds limit");
                }
                builder.append((char) value);
            }
            if (!found && builder.length() == 0) {
                return null;
            }
            if (builder.length() > 0
                    && builder.charAt(builder.length() - 1) == '\r') {
                builder.setLength(builder.length() - 1);
            }
            String line = builder.toString();
            total = addStreamBytes(
                    total, line.getBytes(StandardCharsets.UTF_8).length + 1, provider);
            return line;
        }

        @Override
        public void close() {
            try {
                reader.close();
            } catch (IOException error) {
                throw new UncheckedIOException(error);
            }
        }
    }
}
