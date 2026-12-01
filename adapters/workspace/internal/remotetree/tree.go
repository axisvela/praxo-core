package remotetree

import (
	"context"
	"errors"
	"path"
	"strings"
)

const MaxNodes = 10000
const MaxDepth = 64

func Child(parent, target, name string) (string, error) {
	if target == "" {
		if name == "" || name == "." || name == ".." || strings.ContainsAny(name, "/\\\x00") {
			return "", errors.New("workspace: invalid child name")
		}
		target = path.Join(parent, name)
	}
	if strings.ContainsAny(target, "\\\x00") {
		return "", errors.New("workspace: invalid child path")
	}
	for _, part := range strings.Split(target, "/") {
		if part == ".." {
			return "", errors.New("workspace: child traversal is not allowed")
		}
	}
	clean := path.Clean(target)
	if clean == path.Clean(parent) || path.Dir(clean) != path.Clean(parent) {
		return "", errors.New("workspace: listing entry is not an immediate child")
	}
	return clean, nil
}

func Walk[T any](ctx context.Context, target string, list func(context.Context, string) ([]T, error), location func(T) string, directory func(T) bool, includeDirs bool) ([]T, error) {
	var out []T
	nodes := 0
	var visit func(string, int) error
	visit = func(parent string, depth int) error {
		if err := ctx.Err(); err != nil {
			return err
		}
		if depth > MaxDepth {
			return errors.New("workspace: traversal depth budget exceeded")
		}
		entries, err := list(ctx, parent)
		if err != nil {
			return err
		}
		if len(entries) > MaxNodes-nodes {
			return errors.New("workspace: traversal node budget exceeded")
		}
		nodes += len(entries)
		seen := make(map[string]bool, len(entries))
		for _, entry := range entries {
			if err := ctx.Err(); err != nil {
				return err
			}
			child, err := Child(parent, location(entry), "")
			if err != nil {
				return err
			}
			if seen[child] {
				return errors.New("workspace: duplicate listing entry")
			}
			seen[child] = true
			if directory(entry) {
				if err := visit(child, depth+1); err != nil {
					return err
				}
				if !includeDirs {
					continue
				}
			}
			out = append(out, entry)
		}
		return nil
	}
	if err := visit(target, 0); err != nil {
		return nil, err
	}
	return out, nil
}
