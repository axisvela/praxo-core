package remote

import (
	"context"
	"encoding/base64"
	"net/http"
	"net/url"
)

func (c *Client) ReadFile(ctx context.Context, sessionID, target string) ([]byte, FileEntry, error) {
	query := url.Values{"path": {target}}
	var response fileContent
	if err := c.do(ctx, http.MethodGet, "/sessions/"+url.PathEscape(sessionID)+"/files", query, nil, &response); err != nil {
		return nil, FileEntry{}, err
	}
	data, err := base64.StdEncoding.DecodeString(response.ContentBase64)
	if err != nil {
		return nil, FileEntry{}, newError(CodeInvalidArgument, "contentBase64 is invalid")
	}
	entry := FileEntry{Path: response.Path, Name: response.Name, Size: response.Size, Version: response.Version}
	return data, entry, nil
}

func (c *Client) WriteFile(ctx context.Context, sessionID, target string, data []byte, expectedVersion string) (FileEntry, error) {
	query := url.Values{"path": {target}}
	body := fileWriteRequest{
		ContentBase64:   base64.StdEncoding.EncodeToString(data),
		ExpectedVersion: expectedVersion,
	}
	var entry FileEntry
	err := c.do(ctx, http.MethodPut, "/sessions/"+url.PathEscape(sessionID)+"/files", query, body, &entry)
	return entry, err
}

func (c *Client) DeleteFile(ctx context.Context, sessionID, target string, recursive bool) error {
	query := url.Values{"path": {target}}
	if recursive {
		query.Set("recursive", "true")
	}
	return c.do(ctx, http.MethodDelete, "/sessions/"+url.PathEscape(sessionID)+"/files", query, nil, nil)
}

func (c *Client) ListEntries(ctx context.Context, sessionID, target string) ([]FileEntry, error) {
	query := url.Values{"path": {target}}
	var response fileListResponse
	if err := c.do(ctx, http.MethodGet, "/sessions/"+url.PathEscape(sessionID)+"/entries", query, nil, &response); err != nil {
		return nil, err
	}
	return response.Entries, nil
}
