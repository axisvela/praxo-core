package remote

import (
	"context"
	"path"
	"sort"
	"strconv"
	"strings"
	"sync"
)

const maxListEntries = 1000

type FileEntry struct {
	Path    string `json:"path"`
	Name    string `json:"name"`
	IsDir   bool   `json:"isDir"`
	Size    int64  `json:"size"`
	Version string `json:"version,omitempty"`
}

type FileStore interface {
	Read(sessionID, target string) ([]byte, string, bool)
	Write(sessionID, target string, data []byte, expectedVersion string) (FileEntry, error)
	List(sessionID, root string) ([]FileEntry, bool, error)
	Delete(sessionID, target string, recursive bool) (bool, error)
	DeleteSession(sessionID string)
}

type storedFile struct {
	data    []byte
	version uint64
}

type MemoryFiles struct {
	mu      sync.Mutex
	data    map[string]map[string]storedFile
	counter map[string]uint64
}

func NewMemoryFiles() *MemoryFiles {
	return &MemoryFiles{
		data:    map[string]map[string]storedFile{},
		counter: map[string]uint64{},
	}
}

func (m *MemoryFiles) Read(sessionID, target string) ([]byte, string, bool) {
	m.mu.Lock()
	defer m.mu.Unlock()
	files := m.data[sessionID]
	if files == nil {
		return nil, "", false
	}
	file, ok := files[target]
	if !ok {
		return nil, "", false
	}
	return append([]byte(nil), file.data...), formatVersion(file.version), true
}

func (m *MemoryFiles) Write(sessionID, target string, data []byte, expectedVersion string) (FileEntry, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	files := m.data[sessionID]
	if files == nil {
		files = map[string]storedFile{}
		m.data[sessionID] = files
	}
	if expectedVersion != "" {
		current, ok := files[target]
		if !ok || formatVersion(current.version) != expectedVersion {
			return FileEntry{}, newError(CodeConflict, "file version conflict")
		}
	}
	m.counter[sessionID]++
	version := m.counter[sessionID]
	files[target] = storedFile{data: append([]byte(nil), data...), version: version}
	return FileEntry{Path: target, Name: path.Base(target), Size: int64(len(data)), Version: formatVersion(version)}, nil
}

func (m *MemoryFiles) List(sessionID, root string) ([]FileEntry, bool, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	files := m.data[sessionID]
	if len(files) == 0 {
		if root == "" {
			return []FileEntry{}, true, nil
		}
		return nil, false, nil
	}
	if root != "" {
		if _, ok := files[root]; ok {
			return nil, false, nil
		}
	}
	prefix := ""
	if root != "" {
		prefix = root + "/"
	}
	seen := map[string]FileEntry{}
	for name := range files {
		if root != "" && !strings.HasPrefix(name, prefix) {
			continue
		}
		rest := name
		if root != "" {
			rest = strings.TrimPrefix(name, prefix)
		}
		if rest == "" {
			continue
		}
		parts := strings.SplitN(rest, "/", 2)
		child := parts[0]
		if root != "" {
			child = path.Join(root, child)
		}
		if len(parts) == 1 {
			file := files[name]
			seen[child] = FileEntry{Path: child, Name: parts[0], Size: int64(len(file.data)), Version: formatVersion(file.version)}
		} else {
			seen[child] = FileEntry{Path: child, Name: parts[0], IsDir: true}
		}
	}
	if root != "" && len(seen) == 0 {
		return nil, false, nil
	}
	out := make([]FileEntry, 0, len(seen))
	for _, entry := range seen {
		out = append(out, entry)
	}
	sort.Slice(out, func(i, j int) bool { return out[i].Path < out[j].Path })
	if len(out) > maxListEntries {
		return nil, false, newError(CodeResourceExhausted, "listing exceeds %d entries", maxListEntries)
	}
	return out, true, nil
}

func (m *MemoryFiles) Delete(sessionID, target string, recursive bool) (bool, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	files := m.data[sessionID]
	if files == nil {
		return false, nil
	}
	if _, ok := files[target]; ok {
		delete(files, target)
		return true, nil
	}
	prefix := target + "/"
	found := false
	for name := range files {
		if strings.HasPrefix(name, prefix) {
			found = true
			break
		}
	}
	if !found {
		return false, nil
	}
	if !recursive {
		return false, newError(CodeConflict, "directory is not empty")
	}
	for name := range files {
		if strings.HasPrefix(name, prefix) {
			delete(files, name)
		}
	}
	return true, nil
}

func (m *MemoryFiles) DeleteSession(sessionID string) {
	m.mu.Lock()
	defer m.mu.Unlock()
	delete(m.data, sessionID)
}

func (s *Service) ReadFile(_ context.Context, p Principal, sessionID, target string) ([]byte, FileEntry, error) {
	clean, err := cleanFilePath(target, false)
	if err != nil {
		return nil, FileEntry{}, err
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	session, err := s.sessionFor(p, sessionID)
	if err != nil {
		return nil, FileEntry{}, err
	}
	s.expire(session, s.now().UTC())
	if session.State != StateReady {
		return nil, FileEntry{}, newError(CodeConflict, "session is %s", session.State)
	}
	if err := requireCapability(session, CapabilityFilesRead); err != nil {
		return nil, FileEntry{}, err
	}
	data, version, ok := s.files.Read(sessionID, clean)
	if !ok {
		return nil, FileEntry{}, newError(CodeNotFound, "file not found")
	}
	return data, FileEntry{Path: clean, Name: path.Base(clean), Size: int64(len(data)), Version: version}, nil
}

func (s *Service) WriteFile(_ context.Context, p Principal, sessionID, target string, data []byte, expectedVersion string) (FileEntry, error) {
	clean, err := cleanFilePath(target, false)
	if err != nil {
		return FileEntry{}, err
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	session, err := s.sessionFor(p, sessionID)
	if err != nil {
		return FileEntry{}, err
	}
	s.expire(session, s.now().UTC())
	if session.State != StateReady {
		return FileEntry{}, newError(CodeConflict, "session is %s", session.State)
	}
	if err := requireCapability(session, CapabilityFilesWrite); err != nil {
		return FileEntry{}, err
	}
	if max := session.Limits.MaxFileBytes; max > 0 && int64(len(data)) > max {
		return FileEntry{}, newError(CodeResourceExhausted, "file exceeds %d bytes", max)
	}
	return s.files.Write(sessionID, clean, data, expectedVersion)
}

func formatVersion(version uint64) string {
	return strconv.FormatUint(version, 10)
}

func (s *Service) DeleteFile(_ context.Context, p Principal, sessionID, target string, recursive bool) error {
	clean, err := cleanFilePath(target, false)
	if err != nil {
		return err
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	session, err := s.sessionFor(p, sessionID)
	if err != nil {
		return err
	}
	s.expire(session, s.now().UTC())
	if session.State != StateReady {
		return newError(CodeConflict, "session is %s", session.State)
	}
	if err := requireCapability(session, CapabilityFilesWrite); err != nil {
		return err
	}
	deleted, err := s.files.Delete(sessionID, clean, recursive)
	if err != nil {
		return err
	}
	if !deleted {
		return newError(CodeNotFound, "path not found")
	}
	return nil
}

func (s *Service) ListEntries(_ context.Context, p Principal, sessionID, target string) ([]FileEntry, error) {
	clean, err := cleanFilePath(target, true)
	if err != nil {
		return nil, err
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	session, err := s.sessionFor(p, sessionID)
	if err != nil {
		return nil, err
	}
	s.expire(session, s.now().UTC())
	if session.State != StateReady {
		return nil, newError(CodeConflict, "session is %s", session.State)
	}
	if err := requireCapability(session, CapabilityFilesRead); err != nil {
		return nil, err
	}
	entries, ok, listErr := s.files.List(sessionID, clean)
	if listErr != nil {
		return nil, listErr
	}
	if !ok {
		return nil, newError(CodeNotFound, "directory not found")
	}
	return entries, nil
}

func cleanFilePath(target string, allowRoot bool) (string, error) {
	if target == "" {
		if allowRoot {
			return "", nil
		}
		return "", newError(CodeInvalidArgument, "path is required")
	}
	if strings.ContainsAny(target, "\\\x00") {
		return "", newError(CodeInvalidArgument, "path must be POSIX and must not contain NUL")
	}
	if strings.HasPrefix(target, "/") {
		return "", newError(CodeInvalidArgument, "absolute paths are not allowed")
	}
	if len(target) >= 2 && target[1] == ':' {
		return "", newError(CodeInvalidArgument, "drive-qualified paths are not allowed")
	}
	clean := path.Clean(target)
	if clean == "." {
		if allowRoot {
			return "", nil
		}
		return "", newError(CodeInvalidArgument, "path is required")
	}
	if clean == ".." || strings.HasPrefix(clean, "../") {
		return "", newError(CodeInvalidArgument, "path escapes the session root")
	}
	return clean, nil
}

func requireCapability(session *sessionRecord, capability string) error {
	for _, candidate := range session.Capabilities {
		if candidate == capability {
			return nil
		}
	}
	return newError(CodePermissionDenied, "session lacks capability %q", capability)
}
