package e2b

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"strconv"
	"strings"
	"time"

	"github.com/axisvela/praxo-core/adapters/workspace/contract"
	"github.com/axisvela/praxo-core/v2/pkg/vfs"
)

func (s *Session) platform(ctx context.Context, method, endpoint string, body, out any) error {
	var reader io.Reader
	if body != nil {
		raw, err := json.Marshal(body)
		if err != nil {
			return err
		}
		reader = bytes.NewReader(raw)
	}
	request, err := http.NewRequestWithContext(ctx, method, s.cfg.PlatformURL+endpoint, reader)
	if err != nil {
		return err
	}
	request.Header.Set("X-API-Key", s.cfg.APIKey)
	if body != nil {
		request.Header.Set("Content-Type", "application/json")
	}
	response, err := s.http.Do(request)
	if err != nil {
		return err
	}
	defer response.Body.Close()
	payload, err := io.ReadAll(io.LimitReader(response.Body, 1<<20))
	if err != nil {
		return err
	}
	if response.StatusCode == http.StatusNotFound {
		return contract.ErrNotFound
	}
	if response.StatusCode < 200 || response.StatusCode >= 300 {
		return fmt.Errorf("e2b: %s: %s", response.Status, strings.TrimSpace(string(payload)))
	}
	if out == nil || len(payload) == 0 {
		return nil
	}
	return json.Unmarshal(payload, out)
}

func (s *Session) envdJSON(ctx context.Context, endpoint string, body, out any) error {
	if s.closed.Load() {
		return contract.ErrClosed
	}
	raw, err := json.Marshal(body)
	if err != nil {
		return err
	}
	request, err := http.NewRequestWithContext(ctx, http.MethodPost, s.cfg.EnvdURL+endpoint, bytes.NewReader(raw))
	if err != nil {
		return err
	}
	request.Header = s.envdHeaders()
	request.Header.Set("Content-Type", "application/json")
	request.Header.Set("Connect-Protocol-Version", "1")
	response, err := s.http.Do(request)
	if err != nil {
		return err
	}
	defer response.Body.Close()
	payload, err := io.ReadAll(io.LimitReader(response.Body, 1<<20))
	if err != nil {
		return err
	}
	if response.StatusCode == http.StatusNotFound {
		return vfs.ErrNotFound
	}
	if response.StatusCode < 200 || response.StatusCode >= 300 {
		return fmt.Errorf("e2b: %s: %s", response.Status, strings.TrimSpace(string(payload)))
	}
	if out == nil || len(payload) == 0 {
		return nil
	}
	return json.Unmarshal(payload, out)
}

func (p *Provider) platform(ctx context.Context, method, endpoint string, body, out any) error {
	var reader io.Reader
	if body != nil {
		raw, err := json.Marshal(body)
		if err != nil {
			return err
		}
		reader = bytes.NewReader(raw)
	}
	request, err := http.NewRequestWithContext(ctx, method, p.cfg.PlatformURL+endpoint, reader)
	if err != nil {
		return err
	}
	request.Header.Set("X-API-Key", p.cfg.APIKey)
	if body != nil {
		request.Header.Set("Content-Type", "application/json")
	}
	response, err := p.http.Do(request)
	if err != nil {
		return err
	}
	defer response.Body.Close()
	payload, err := io.ReadAll(io.LimitReader(response.Body, 1<<20))
	if err != nil {
		return err
	}
	if response.StatusCode == http.StatusNotFound {
		return contract.ErrNotFound
	}
	if response.StatusCode < 200 || response.StatusCode >= 300 {
		return fmt.Errorf("e2b: %s: %s", response.Status, strings.TrimSpace(string(payload)))
	}
	if out == nil || len(payload) == 0 {
		return nil
	}
	return json.Unmarshal(payload, out)
}

type entryInfo struct {
	Name         string          `json:"name"`
	Path         string          `json:"path"`
	Type         string          `json:"type"`
	Size         json.RawMessage `json:"size"`
	ModifiedTime string          `json:"modifiedTime"`
}

func (e entryInfo) isDir() bool {
	return e.Type == "FILE_TYPE_DIRECTORY" || e.Type == "directory"
}

func (e entryInfo) entry(target string) vfs.Entry {
	if target == "" {
		target = e.Path
	}
	if target == "" {
		target = e.Name
	}
	size := int64(0)
	if len(e.Size) > 0 {
		var number json.Number
		if err := json.Unmarshal(e.Size, &number); err == nil {
			size, _ = number.Int64()
		} else {
			var text string
			if err := json.Unmarshal(e.Size, &text); err == nil {
				size, _ = strconv.ParseInt(text, 10, 64)
			}
		}
	}
	modTime := time.Time{}
	if e.ModifiedTime != "" {
		modTime, _ = time.Parse(time.RFC3339Nano, e.ModifiedTime)
	}
	return vfs.Entry{
		Path:    target,
		Name:    e.Name,
		Size:    size,
		IsDir:   e.isDir(),
		ModTime: modTime,
	}
}
