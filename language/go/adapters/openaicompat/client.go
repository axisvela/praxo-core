// Package openaicompat adapts OpenAI-compatible chat completion endpoints to
// the PRAXO-CORE model seam.
package openaicompat

import (
	"bufio"
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"sort"
	"strings"
	"time"

	"github.com/axisvela/praxo-core-go/v2/pkg/model"
)

// ErrBaseURLRequired is returned when the adapter has no endpoint.
var ErrBaseURLRequired = errors.New("openaicompat: base URL is required")

const (
	// Stream budgets bound retained output so many small valid frames cannot
	// exhaust host memory.
	maxStreamTextBytes = 32 << 20
	maxStreamArgBytes  = 8 << 20
	maxStreamToolCalls = 1024
	maxToolNameBytes   = 4096
)

// Adapter implements model.Model for OpenAI-compatible endpoints.
type Adapter struct {
	BaseURL      string
	APIKey       string
	Model        string
	HTTP         *http.Client
	IncludeUsage bool
}

// client returns the caller-supplied client when present, otherwise a default
// client that refuses redirects leaving the configured origin so provider
// credentials and request bodies are not forwarded to another endpoint.
func (a Adapter) client() *http.Client {
	if a.HTTP == nil {
		return &http.Client{Timeout: 120 * time.Second, CheckRedirect: rejectCrossOriginRedirect}
	}
	clone := *a.HTTP
	previous := a.HTTP.CheckRedirect
	clone.CheckRedirect = func(req *http.Request, via []*http.Request) error {
		if previous != nil {
			if err := previous(req, via); err != nil {
				return err
			}
		}
		return rejectCrossOriginRedirect(req, via)
	}
	return &clone
}

// Generate sends one chat completion request.
func (a Adapter) Generate(ctx context.Context, req model.Request) (model.Response, error) {
	if a.BaseURL == "" {
		return model.Response{}, ErrBaseURLRequired
	}
	body, err := a.requestBody(req, false)
	if err != nil {
		return model.Response{}, err
	}
	raw, err := json.Marshal(body)
	if err != nil {
		return model.Response{}, err
	}
	url := strings.TrimRight(a.BaseURL, "/") + "/chat/completions"
	httpReq, err := http.NewRequestWithContext(ctx, http.MethodPost, url, bytes.NewReader(raw))
	if err != nil {
		return model.Response{}, err
	}
	httpReq.Header.Set("Content-Type", "application/json")
	if a.APIKey != "" {
		httpReq.Header.Set("Authorization", "Bearer "+a.APIKey)
	}
	client := a.client()
	resp, err := client.Do(httpReq)
	if err != nil {
		return model.Response{}, err
	}
	defer resp.Body.Close()
	payload, err := io.ReadAll(io.LimitReader(resp.Body, 1<<20))
	if err != nil {
		return model.Response{}, err
	}
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		return model.Response{}, fmt.Errorf("openaicompat: %s: %s", resp.Status, strings.TrimSpace(string(payload)))
	}
	var decoded apiResponse
	if err := json.Unmarshal(payload, &decoded); err != nil {
		return model.Response{}, err
	}
	if decoded.Error != nil {
		return model.Response{}, fmt.Errorf("openaicompat: %s", decoded.Error.Message)
	}
	if len(decoded.Choices) == 0 {
		return model.Response{}, fmt.Errorf("openaicompat: empty response")
	}
	choice := decoded.Choices[0]
	message := model.Message{Role: model.RoleAssistant, Content: choice.Message.Content}
	for _, call := range choice.Message.ToolCalls {
		arguments := map[string]any{}
		if call.Function.Arguments != "" {
			if err := json.Unmarshal([]byte(call.Function.Arguments), &arguments); err != nil {
				return model.Response{}, fmt.Errorf("openaicompat: tool %s arguments: %w", call.Function.Name, err)
			}
		}
		message.ToolCalls = append(message.ToolCalls, model.ToolCall{
			ID:        call.ID,
			Name:      call.Function.Name,
			Arguments: arguments,
		})
	}
	return model.Response{
		Message: message,
		Usage: model.Usage{
			InputTokens:  decoded.Usage.PromptTokens,
			OutputTokens: decoded.Usage.CompletionTokens,
			CachedTokens: decoded.Usage.PromptTokensDetails.CachedTokens,
		},
		FinishReason: choice.FinishReason,
	}, nil
}

// GenerateStream sends one streaming chat completion request and returns the
// complete response after forwarding text deltas to onDelta.
func (a Adapter) GenerateStream(ctx context.Context, req model.Request, onDelta func(string)) (model.Response, error) {
	if a.BaseURL == "" {
		return model.Response{}, ErrBaseURLRequired
	}
	body, err := a.requestBody(req, true)
	if err != nil {
		return model.Response{}, err
	}
	raw, err := json.Marshal(body)
	if err != nil {
		return model.Response{}, err
	}
	url := strings.TrimRight(a.BaseURL, "/") + "/chat/completions"
	httpReq, err := http.NewRequestWithContext(ctx, http.MethodPost, url, bytes.NewReader(raw))
	if err != nil {
		return model.Response{}, err
	}
	httpReq.Header.Set("Content-Type", "application/json")
	httpReq.Header.Set("Accept", "text/event-stream")
	if a.APIKey != "" {
		httpReq.Header.Set("Authorization", "Bearer "+a.APIKey)
	}
	client := a.client()
	resp, err := client.Do(httpReq)
	if err != nil {
		return model.Response{}, err
	}
	defer resp.Body.Close()
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		payload, _ := io.ReadAll(io.LimitReader(resp.Body, 1<<20))
		return model.Response{}, fmt.Errorf("openaicompat: %s: %s", resp.Status, strings.TrimSpace(string(payload)))
	}

	type callState struct {
		id   string
		name string
		args strings.Builder
	}
	calls := map[int]*callState{}
	var content strings.Builder
	var usage apiUsage
	finishReason := ""
	argBytes := 0
	done := false
	scanner := bufio.NewScanner(newStreamBudgetReader(resp.Body))
	scanner.Buffer(make([]byte, 64*1024), 1<<20)
	for scanner.Scan() {
		line := strings.TrimSpace(scanner.Text())
		if line == "" || strings.HasPrefix(line, ":") || !strings.HasPrefix(line, "data:") {
			continue
		}
		data := strings.TrimSpace(strings.TrimPrefix(line, "data:"))
		if data == "[DONE]" {
			done = true
			break
		}
		var chunk apiStreamChunk
		if err := json.Unmarshal([]byte(data), &chunk); err != nil {
			return model.Response{}, err
		}
		if chunk.Error != nil {
			return model.Response{}, fmt.Errorf("openaicompat: %s", chunk.Error.Message)
		}
		if chunk.Usage != nil {
			usage = *chunk.Usage
		}
		for _, choice := range chunk.Choices {
			if choice.Delta.Content != "" {
				if content.Len()+len(choice.Delta.Content) > maxStreamTextBytes {
					return model.Response{}, fmt.Errorf("openaicompat: stream text exceeds %d bytes", maxStreamTextBytes)
				}
				content.WriteString(choice.Delta.Content)
				if onDelta != nil {
					onDelta(choice.Delta.Content)
				}
			}
			for _, call := range choice.Delta.ToolCalls {
				state := calls[call.Index]
				if state == nil {
					if len(calls) >= maxStreamToolCalls {
						return model.Response{}, fmt.Errorf("openaicompat: stream exceeds %d tool calls", maxStreamToolCalls)
					}
					state = &callState{}
					calls[call.Index] = state
				}
				if call.ID != "" {
					if len(call.ID) > maxToolNameBytes {
						return model.Response{}, fmt.Errorf("openaicompat: tool id exceeds %d bytes", maxToolNameBytes)
					}
					state.id = call.ID
				}
				if call.Function.Name != "" {
					if len(state.name)+len(call.Function.Name) > maxToolNameBytes {
						return model.Response{}, fmt.Errorf("openaicompat: tool name exceeds %d bytes", maxToolNameBytes)
					}
					state.name += call.Function.Name
				}
				if argBytes+len(call.Function.Arguments) > maxStreamArgBytes {
					return model.Response{}, fmt.Errorf("openaicompat: tool arguments exceed %d bytes", maxStreamArgBytes)
				}
				argBytes += len(call.Function.Arguments)
				state.args.WriteString(call.Function.Arguments)
			}
			if choice.FinishReason != "" {
				finishReason = choice.FinishReason
			}
		}
	}
	if err := scanner.Err(); err != nil {
		return model.Response{}, err
	}
	if !done && finishReason == "" {
		return model.Response{}, errors.New("openaicompat: stream ended before completion")
	}

	message := model.Message{Role: model.RoleAssistant, Content: content.String()}
	indexes := make([]int, 0, len(calls))
	for index := range calls {
		indexes = append(indexes, index)
	}
	sort.Ints(indexes)
	for _, index := range indexes {
		state := calls[index]
		arguments := map[string]any{}
		if state.args.Len() > 0 {
			if err := json.Unmarshal([]byte(state.args.String()), &arguments); err != nil {
				return model.Response{}, fmt.Errorf("openaicompat: tool %s arguments: %w", state.name, err)
			}
		}
		message.ToolCalls = append(message.ToolCalls, model.ToolCall{
			ID:        state.id,
			Name:      state.name,
			Arguments: arguments,
		})
	}
	return model.Response{
		Message: message,
		Usage: model.Usage{
			InputTokens:  usage.PromptTokens,
			OutputTokens: usage.CompletionTokens,
			CachedTokens: usage.PromptTokensDetails.CachedTokens,
		},
		FinishReason: finishReason,
	}, nil
}

func (a Adapter) requestBody(req model.Request, stream bool) (apiRequest, error) {
	messages, err := apiMessages(req.Messages)
	if err != nil {
		return apiRequest{}, err
	}
	format, err := apiResponseFormatFor(req.ResponseFormat)
	if err != nil {
		return apiRequest{}, err
	}
	body := apiRequest{
		Model:          a.Model,
		Messages:       messages,
		Tools:          apiTools(req.Tools),
		ToolChoice:     req.ToolChoice,
		Temperature:    req.Temperature,
		Stream:         stream,
		ResponseFormat: format,
	}
	if stream && a.IncludeUsage {
		body.StreamOptions = &apiStreamOptions{IncludeUsage: true}
	}
	return body, nil
}
