package main

import (
	"strings"
	"testing"
)

func TestReadInputBounds(t *testing.T) {
	if _, err := readInput(strings.NewReader("{}")); err != nil {
		t.Fatalf("small input: %v", err)
	}

	exact := strings.Repeat("x", maxInputBytes)
	data, err := readInput(strings.NewReader(exact))
	if err != nil {
		t.Fatalf("exact limit: %v", err)
	}
	if len(data) != maxInputBytes {
		t.Fatalf("exact limit length = %d, want %d", len(data), maxInputBytes)
	}

	if _, err := readInput(strings.NewReader(strings.Repeat("x", maxInputBytes+1))); err == nil {
		t.Fatal("oversized input was accepted")
	}
}
