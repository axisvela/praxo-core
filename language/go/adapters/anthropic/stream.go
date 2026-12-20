package anthropic

import (
	"bufio"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"sort"
	"strings"

	"github.com/axisvela/praxo-core-go/v2/pkg/model"
)

// GenerateStream streams text deltas and returns the complete response.
func (a Adapter) GenerateStream(ctx context.Context, req model.Request, onDelta func(string)) (model.Response, error) {
	if a.APIKey == "" {
		return model.Response{}, ErrAPIKeyRequired
	}
	if a.Model == "" {
		return model.Response{}, ErrModelRequired
	}
	body := a.request(req)
	httpReq, err := a.newRequest(ctx, body, true)
	if err != nil {
		return model.Response{}, err
	}
	resp, err := a.client().Do(httpReq)
	if err != nil {
		return model.Response{}, err
	}
	defer resp.Body.Close()
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		payload, _ := io.ReadAll(io.LimitReader(resp.Body, 1<<20))
		return model.Response{}, fmt.Errorf("anthropic: %s: %s", resp.Status, strings.TrimSpace(string(payload)))
	}

	type blockState struct {
		kind  string
		id    string
		name  string
		input map[string]any
		args  strings.Builder
	}
	blocks := map[int]*blockState{}
	var content strings.Builder
	var inputTokens, outputTokens, cachedTokens int64
	stopReason := ""
	stopped := false
	argBytes := 0
	metaBytes := 0

	scanner := bufio.NewScanner(newStreamBudgetReader(resp.Body))
	scanner.Buffer(make([]byte, 64*1024), 1<<20)
streamLoop:
	for scanner.Scan() {
		line := strings.TrimSpace(scanner.Text())
		if line == "" || strings.HasPrefix(line, ":") || !strings.HasPrefix(line, "data:") {
			continue
		}
		data := strings.TrimSpace(strings.TrimPrefix(line, "data:"))
		if data == "" || data == "[DONE]" {
			continue
		}
		var event apiStreamEvent
		if err := json.Unmarshal([]byte(data), &event); err != nil {
			return model.Response{}, err
		}
		if event.Error != nil {
			return model.Response{}, fmt.Errorf("anthropic: %s", event.Error.Message)
		}
		switch event.Type {
		case "message_start":
			if event.Message != nil {
				inputTokens = event.Message.Usage.InputTokens
				cachedTokens = event.Message.Usage.CacheReadInputTokens
			}
		case "content_block_start":
			if event.ContentBlock != nil {
				if _, exists := blocks[event.Index]; !exists &&
					len(blocks) >= maxStreamToolCalls {
					return model.Response{}, fmt.Errorf("anthropic: stream exceeds %d content blocks", maxStreamToolCalls)
				}
				if event.ContentBlock.Input != nil {
					raw, err := json.Marshal(event.ContentBlock.Input)
					if err != nil {
						return model.Response{}, fmt.Errorf("anthropic: tool arguments: %w", err)
					}
					if argBytes+len(raw) > maxStreamArgBytes {
						return model.Response{}, fmt.Errorf("anthropic: tool arguments exceed %d bytes", maxStreamArgBytes)
					}
					argBytes += len(raw)
				}
				metaSize := len(event.ContentBlock.Type) +
					len(event.ContentBlock.ID) + len(event.ContentBlock.Name)
				if metaBytes+metaSize > maxStreamMetaBytes {
					return model.Response{}, fmt.Errorf("anthropic: stream metadata exceeds %d bytes", maxStreamMetaBytes)
				}
				metaBytes += metaSize
				block := &blockState{
					kind:  event.ContentBlock.Type,
					id:    event.ContentBlock.ID,
					name:  event.ContentBlock.Name,
					input: event.ContentBlock.Input,
				}
				if event.ContentBlock.Text != "" {
					if content.Len()+len(event.ContentBlock.Text) > maxStreamTextBytes {
						return model.Response{}, fmt.Errorf("anthropic: stream text exceeds %d bytes", maxStreamTextBytes)
					}
					content.WriteString(event.ContentBlock.Text)
					if onDelta != nil {
						onDelta(event.ContentBlock.Text)
					}
				}
				blocks[event.Index] = block
			}
		case "content_block_delta":
			block := blocks[event.Index]
			if block == nil {
				if len(blocks) >= maxStreamToolCalls {
					return model.Response{}, fmt.Errorf("anthropic: stream exceeds %d content blocks", maxStreamToolCalls)
				}
				block = &blockState{}
				blocks[event.Index] = block
			}
			if event.Delta != nil {
				switch event.Delta.Type {
				case "text_delta":
					if content.Len()+len(event.Delta.Text) > maxStreamTextBytes {
						return model.Response{}, fmt.Errorf("anthropic: stream text exceeds %d bytes", maxStreamTextBytes)
					}
					content.WriteString(event.Delta.Text)
					if onDelta != nil {
						onDelta(event.Delta.Text)
					}
				case "input_json_delta":
					if argBytes+len(event.Delta.PartialJSON) > maxStreamArgBytes {
						return model.Response{}, fmt.Errorf("anthropic: tool arguments exceed %d bytes", maxStreamArgBytes)
					}
					argBytes += len(event.Delta.PartialJSON)
					block.args.WriteString(event.Delta.PartialJSON)
				}
			}
		case "message_delta":
			if event.Delta != nil && event.Delta.StopReason != "" {
				stopReason = event.Delta.StopReason
			}
			if event.Usage != nil {
				outputTokens = event.Usage.OutputTokens
				if event.Usage.InputTokens != 0 {
					inputTokens = event.Usage.InputTokens
				}
			}
		case "message_stop":
			stopped = true
			break streamLoop
		}
	}
	if err := scanner.Err(); err != nil {
		return model.Response{}, err
	}
	if !stopped {
		return model.Response{}, errors.New("anthropic: stream ended before message_stop")
	}

	indexes := make([]int, 0, len(blocks))
	for index := range blocks {
		indexes = append(indexes, index)
	}
	sort.Ints(indexes)
	calls := make([]model.ToolCall, 0, len(indexes))
	for _, index := range indexes {
		block := blocks[index]
		if block.kind != "tool_use" {
			continue
		}
		arguments := block.input
		if block.args.Len() > 0 {
			arguments = map[string]any{}
			if err := json.Unmarshal([]byte(block.args.String()), &arguments); err != nil {
				return model.Response{}, fmt.Errorf("anthropic: tool %s arguments: %w", block.name, err)
			}
		}
		if arguments == nil {
			arguments = map[string]any{}
		}
		calls = append(calls, model.ToolCall{
			ID:        block.id,
			Name:      block.name,
			Arguments: arguments,
		})
	}
	return model.Response{
		Message: model.Message{
			Role:      model.RoleAssistant,
			Content:   content.String(),
			ToolCalls: calls,
		},
		Usage: model.Usage{
			InputTokens:  inputTokens,
			OutputTokens: outputTokens,
			CachedTokens: cachedTokens,
		},
		FinishReason: stopReason,
	}, nil
}
