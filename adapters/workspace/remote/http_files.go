package remote

import (
	"encoding/base64"
	"encoding/json"
	"net/http"
)

const maxFileBodyBytes = 8 << 20

type fileContent struct {
	Path          string `json:"path"`
	Name          string `json:"name"`
	Size          int64  `json:"size"`
	Version       string `json:"version,omitempty"`
	ContentBase64 string `json:"contentBase64"`
}

type fileWriteRequest struct {
	ContentBase64   string `json:"contentBase64"`
	ExpectedVersion string `json:"expectedVersion,omitempty"`
}

type fileListResponse struct {
	Entries []FileEntry `json:"entries"`
}

func (h *handler) readFile(w http.ResponseWriter, r *http.Request, principal Principal) {
	target := r.URL.Query().Get("path")
	data, entry, err := h.service.ReadFile(r.Context(), principal, r.PathValue("id"), target)
	if err != nil {
		writeError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, fileContent{
		Path:          entry.Path,
		Name:          entry.Name,
		Size:          entry.Size,
		Version:       entry.Version,
		ContentBase64: base64.StdEncoding.EncodeToString(data),
	})
}

func (h *handler) writeFile(w http.ResponseWriter, r *http.Request, principal Principal) {
	target := r.URL.Query().Get("path")
	r.Body = http.MaxBytesReader(w, r.Body, maxFileBodyBytes)
	var req fileWriteRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeError(w, newError(CodeInvalidArgument, "invalid file body"))
		return
	}
	data, err := base64.StdEncoding.DecodeString(req.ContentBase64)
	if err != nil {
		writeError(w, newError(CodeInvalidArgument, "contentBase64 is invalid"))
		return
	}
	entry, err := h.service.WriteFile(r.Context(), principal, r.PathValue("id"), target, data, req.ExpectedVersion)
	if err != nil {
		writeError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, entry)
}

func (h *handler) deleteFile(w http.ResponseWriter, r *http.Request, principal Principal) {
	recursive := r.URL.Query().Get("recursive") == "true"
	if err := h.service.DeleteFile(r.Context(), principal, r.PathValue("id"), r.URL.Query().Get("path"), recursive); err != nil {
		writeError(w, err)
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

func (h *handler) listEntries(w http.ResponseWriter, r *http.Request, principal Principal) {
	target := r.URL.Query().Get("path")
	entries, err := h.service.ListEntries(r.Context(), principal, r.PathValue("id"), target)
	if err != nil {
		writeError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, fileListResponse{Entries: entries})
}
