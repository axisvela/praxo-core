package service

import (
	"context"
	"crypto/sha256"
	"os"
	"time"
)

// ReloadFile reads one file and applies it through the atomic Reload path.
func (s *Service) ReloadFile(path string) error {
	data, err := os.ReadFile(path)
	if err != nil {
		return err
	}
	return s.Reload(data)
}

// WatchFile polls a definition file and reloads on content change. It is a
// prototype polling watcher, not a filesystem-event production integration.
// Invalid replacements keep the previous agent and are retried on later reads.
func (s *Service) WatchFile(ctx context.Context, path string, interval time.Duration) error {
	if interval <= 0 {
		interval = 500 * time.Millisecond
	}
	data, err := os.ReadFile(path)
	if err != nil {
		return err
	}
	last := sha256.Sum256(data)
	ticker := time.NewTicker(interval)
	defer ticker.Stop()
	for {
		select {
		case <-ctx.Done():
			return ctx.Err()
		case <-ticker.C:
			next, err := os.ReadFile(path)
			if err != nil {
				continue
			}
			sum := sha256.Sum256(next)
			if sum == last {
				continue
			}
			if err := s.Reload(next); err == nil {
				last = sum
			}
		}
	}
}
