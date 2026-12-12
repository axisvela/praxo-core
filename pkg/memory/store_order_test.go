package memory

import (
	"context"
	"testing"
	"time"
)

func TestMemoryStoreStableOrderForEqualTimestamps(t *testing.T) {
	ctx := context.Background()
	store := NewMemoryStore()
	at := time.Unix(1700000000, 0).UTC()
	for _, id := range []string{"m1", "m2", "m3"} {
		if err := store.Put(ctx, "s1", Record{ID: id, Content: id, CreatedAt: at}); err != nil {
			t.Fatal(err)
		}
	}
	got, err := store.Search(ctx, "s1", "", 0)
	if err != nil {
		t.Fatal(err)
	}
	want := []string{"m1", "m2", "m3"}
	if len(got) != len(want) {
		t.Fatalf("records = %d, want %d", len(got), len(want))
	}
	for i, id := range want {
		if got[i].ID != id {
			t.Fatalf("order = %v, want %v", got, want)
		}
	}
}
