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

func TestMemoryStoreIsolatesNestedMetadata(t *testing.T) {
	ctx := context.Background()
	store := NewMemoryStore()
	metadata := map[string]any{
		"nested": map[string]any{"value": "original"},
		"list":   []any{"original", map[string]any{"value": "original"}},
	}
	if err := store.Put(ctx, "s1", Record{ID: "m1", Content: "x", Metadata: metadata}); err != nil {
		t.Fatal(err)
	}

	metadata["nested"].(map[string]any)["value"] = "mutated-map"
	metadata["list"].([]any)[1].(map[string]any)["value"] = "mutated-slice"

	got, err := store.Search(ctx, "s1", "", 1)
	if err != nil {
		t.Fatal(err)
	}
	if got[0].Metadata["nested"].(map[string]any)["value"] != "original" {
		t.Fatalf("nested map mutated through input: %v", got[0].Metadata)
	}
	if got[0].Metadata["list"].([]any)[1].(map[string]any)["value"] != "original" {
		t.Fatalf("nested slice mutated through input: %v", got[0].Metadata)
	}

	got[0].Metadata["nested"].(map[string]any)["value"] = "mutated-result-map"
	got[0].Metadata["list"].([]any)[1].(map[string]any)["value"] = "mutated-result-slice"
	again, err := store.Search(ctx, "s1", "", 1)
	if err != nil {
		t.Fatal(err)
	}
	if again[0].Metadata["nested"].(map[string]any)["value"] != "original" {
		t.Fatalf("stored nested map changed through result: %v", again[0].Metadata)
	}
	if again[0].Metadata["list"].([]any)[1].(map[string]any)["value"] != "original" {
		t.Fatalf("stored nested slice changed through result: %v", again[0].Metadata)
	}
}
