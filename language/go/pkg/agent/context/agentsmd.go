package agentcontext

import (
	"fmt"
	"io"
	"os"
	"strings"
)

// MaxAgentsMDBytes bounds the combined always-loaded AGENTS.md context.
const MaxAgentsMDBytes = 64 << 10

// LoadAgentsMD reads AGENTS.md files in order and combines them into one
// system-prompt section. The result is bounded by MaxAgentsMDBytes.
func LoadAgentsMD(paths ...string) (string, error) {
	return loadAgentsMD(paths, openAgentsMD)
}

func openAgentsMD(p string) (io.ReadCloser, error) {
	info, err := os.Stat(p)
	if err != nil {
		return nil, err
	}
	if !info.Mode().IsRegular() {
		return nil, &os.PathError{Op: "read", Path: p, Err: fmt.Errorf("not a regular file")}
	}
	f, err := os.Open(p)
	if err != nil {
		return nil, err
	}
	info, err = f.Stat()
	if err == nil && !info.Mode().IsRegular() {
		err = &os.PathError{Op: "read", Path: p, Err: fmt.Errorf("not a regular file")}
	}
	if err != nil {
		f.Close()
		return nil, err
	}
	return f, nil
}

func loadAgentsMD(paths []string, open func(string) (io.ReadCloser, error)) (string, error) {
	var b strings.Builder
	budget := MaxAgentsMDBytes
	for _, p := range paths {
		if strings.TrimSpace(p) == "" {
			continue
		}
		f, err := open(p)
		if err != nil {
			return "", fmt.Errorf("agent: read AGENTS.md %s: %w", p, err)
		}
		raw, err := io.ReadAll(io.LimitReader(f, int64(budget)+1))
		f.Close()
		if err != nil {
			return "", fmt.Errorf("agent: read AGENTS.md %s: %w", p, err)
		}
		limited := len(raw) > budget
		if limited {
			raw = raw[:budget]
		}
		budget -= len(raw)
		text := strings.TrimSpace(string(raw))
		if text == "" {
			if limited {
				b.WriteString("\n[truncated]")
				break
			}
			continue
		}
		if b.Len() > 0 {
			b.WriteString("\n\n")
		}
		header := fmt.Sprintf("## AGENTS.md: %s\n", p)
		chunk := header + text
		if b.Len()+len(chunk) > MaxAgentsMDBytes {
			remaining := MaxAgentsMDBytes - b.Len()
			if remaining <= len(header) {
				break
			}
			b.WriteString(chunk[:remaining])
			b.WriteString("\n[truncated]")
			break
		}
		b.WriteString(chunk)
		if limited {
			b.WriteString("\n[truncated]")
			break
		}
	}
	return b.String(), nil
}
