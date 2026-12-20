package portableconfigtest

import (
	"context"
	"encoding/json"
	"os"
	"os/exec"
	"path/filepath"
	"reflect"
	"strings"
	"testing"
	"time"

	"github.com/axisvela/praxo-core-go/v2/tests/portable-config/scenario"
)

var scenarios = []string{"named-allow", "policy-deny", "late-registration"}

func findPython() string {
	for _, name := range []string{"python3", "python"} {
		if path, err := exec.LookPath(name); err == nil {
			return path
		}
	}
	return ""
}

func TestTranscriptsMatchPython(t *testing.T) {
	root, err := scenario.RepoRoot()
	if err != nil {
		t.Fatal(err)
	}
	python := findPython()
	if python == "" {
		t.Skip("python not available for cross-language comparison")
	}
	if _, err := os.Stat(filepath.Join(root, "language", "python")); err != nil {
		t.Skip("python Core checkout not present for cross-language comparison")
	}
	script := filepath.Join(root, "tests", "portable-config", "python-transcript.py")
	if _, err := os.Stat(script); err != nil {
		script = filepath.Join(root, "language", "go", "tests", "portable-config", "python-transcript.py")
	}
	for _, name := range scenarios {
		t.Run(name, func(t *testing.T) {
			want, err := scenario.Run(name, root)
			if err != nil {
				t.Fatal(err)
			}
			ctx, cancel := context.WithTimeout(context.Background(), 120*time.Second)
			defer cancel()
			command := exec.CommandContext(ctx, python, script, name)
			output, err := command.Output()
			if err != nil {
				if exit, ok := err.(*exec.ExitError); ok {
					t.Fatalf("python transcript failed: %s", exit.Stderr)
				}
				t.Fatalf("python transcript failed: %v", err)
			}
			lines := strings.Split(strings.TrimSpace(string(output)), "\n")
			var got scenario.Transcript
			if err := json.Unmarshal([]byte(lines[len(lines)-1]), &got); err != nil {
				t.Fatalf("decode python transcript: %v", err)
			}
			if !reflect.DeepEqual(got, want) {
				t.Fatalf("transcript mismatch:\n go: %+v\n py: %+v", want, got)
			}
		})
	}
}
