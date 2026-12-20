package openaicompat

import (
	"bytes"
	"errors"
	"io"
	"testing"
)

func TestStreamBudgetReaderAcceptsExactLimit(t *testing.T) {
	reader := &streamBudgetReader{
		reader: bytes.NewReader([]byte("abcd")),
	}
	reader.read = streamBudgetLimit - 4
	got, err := io.ReadAll(reader)
	if err != nil {
		t.Fatalf("read exact limit: %v", err)
	}
	if !bytes.Equal(got, []byte("abcd")) {
		t.Fatalf("got %q, want abcd", got)
	}
}

func TestStreamBudgetReaderRejectsOneByteBeyondLimit(t *testing.T) {
	reader := &streamBudgetReader{
		reader: bytes.NewReader([]byte("abcde")),
	}
	reader.read = streamBudgetLimit - 4
	_, err := io.ReadAll(reader)
	if !errors.Is(err, errStreamTooLarge) {
		t.Fatalf("got %v, want errStreamTooLarge", err)
	}
}
