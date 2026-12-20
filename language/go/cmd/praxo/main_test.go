package main

import (
	"bytes"
	"os"
	"path/filepath"
	"runtime"
	"testing"
)

func fixture(name string) string {
	_, file, _, ok := runtime.Caller(0)
	if !ok {
		panic("runtime.Caller failed")
	}
	dir := filepath.Dir(file)
	for {
		candidate := filepath.Join(dir, "spec", "proposals", "portable-config")
		if info, err := os.Stat(candidate); err == nil && info.IsDir() {
			return filepath.Join(candidate, filepath.FromSlash(name))
		}
		parent := filepath.Dir(dir)
		if parent == dir {
			panic("portable-config fixtures not found")
		}
		dir = parent
	}
}

func runCLI(t *testing.T, args ...string) (int, string) {
	t.Helper()
	var stdout, stderr bytes.Buffer
	code := run(args, &stdout, &stderr)
	if code == 2 {
		t.Fatalf("usage error: %s", stderr.String())
	}
	return code, stdout.String()
}

func TestConfigValidateValid(t *testing.T) {
	code, output := runCLI(t, "config", "validate", "--file", fixture("example.catalog-read.json"), "--json")
	if code != 0 {
		t.Fatalf("code = %d, output = %s", code, output)
	}
	if !bytes.Contains([]byte(output), []byte(`"valid":true`)) {
		t.Fatalf("output = %s", output)
	}
}

func TestConfigValidateInvalid(t *testing.T) {
	code, output := runCLI(t, "config", "validate", "--file", fixture("parse/not-object.json"), "--json")
	if code != 1 {
		t.Fatalf("code = %d, output = %s", code, output)
	}
	if !bytes.Contains([]byte(output), []byte("CONFIG_JSON_NOT_OBJECT")) {
		t.Fatalf("output = %s", output)
	}
}

func TestConfigCheckSupported(t *testing.T) {
	code, output := runCLI(t, "config", "check", "--file", fixture("example.catalog-read.json"), "--implementation", "go")
	if code != 0 {
		t.Fatalf("code = %d, output = %s", code, output)
	}
}

func TestConfigCheckRejectsRequiredExtension(t *testing.T) {
	code, output := runCLI(t, "config", "check", "--file", fixture("valid/with-extensions.json"), "--implementation", "go")
	if code != 1 {
		t.Fatalf("code = %d, output = %s", code, output)
	}
	if !bytes.Contains([]byte(output), []byte("required extension")) {
		t.Fatalf("output = %s", output)
	}
}

func TestConfigCheckUnknownImplementation(t *testing.T) {
	code, output := runCLI(t, "config", "check", "--file", fixture("example.catalog-read.json"), "--implementation", "ruby")
	if code != 1 {
		t.Fatalf("code = %d, output = %s", code, output)
	}
}
