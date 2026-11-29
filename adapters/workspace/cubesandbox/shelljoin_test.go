package cubesandbox

import "testing"

func TestShellJoinQuotesArguments(t *testing.T) {
	got := shellJoin([]string{"echo", "#value", "~"})
	want := "'echo' '#value' '~'"
	if got != want {
		t.Fatalf("shellJoin = %q, want %q", got, want)
	}
}
