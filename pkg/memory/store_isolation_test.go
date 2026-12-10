package memory

import (
	"context"
	"testing"
)

func TestMemoryStoreIsolatesMetadata(t *testing.T) {
	ctx := context.Background()
	store := NewMemoryStore()
	metadata := map[string]any{"source": "original"}
	if err := store.Put(ctx, "s1", Record{ID: "m1", Content: "x", Metadata: metadata}); err != nil {
		t.Fatal(err)
	}

	metadata["source"] = "mutated-after-put"
	got, err := store.Search(ctx, "s1", "", 1)
	if err != nil {
		t.Fatal(err)
	}
	if got[0].Metadata["source"] != "original" {
		t.Fatalf("stored metadata = %v, want original", got[0].Metadata["source"])
	}

	got[0].Metadata["source"] = "mutated-result"
	again, err := store.Search(ctx, "s1", "", 1)
	if err != nil {
		t.Fatal(err)
	}
	if again[0].Metadata["source"] != "original" {
		t.Fatalf("stored metadata changed through a search result: %v", again[0].Metadata["source"])
	}
}
