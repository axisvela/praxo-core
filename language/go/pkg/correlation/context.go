package correlation

import "context"

type snapshotKey struct{}

func WithSnapshot(ctx context.Context, snapshot Snapshot) (context.Context, error) {
	validated, err := ValidateSnapshot(snapshot)
	if err != nil {
		return nil, err
	}
	return context.WithValue(ctx, snapshotKey{}, cloneSnapshot(validated)), nil
}

func WithSnapshotUntrusted(ctx context.Context, snapshot Snapshot) (context.Context, error) {
	validated, err := ValidateSnapshotUntrusted(snapshot)
	if err != nil {
		return nil, err
	}
	return context.WithValue(ctx, snapshotKey{}, cloneSnapshot(validated)), nil
}

func FromContext(ctx context.Context) (Snapshot, bool) {
	if ctx == nil {
		return Snapshot{}, false
	}
	snapshot, ok := ctx.Value(snapshotKey{}).(Snapshot)
	if !ok {
		return Snapshot{}, false
	}
	return cloneSnapshot(snapshot), true
}
