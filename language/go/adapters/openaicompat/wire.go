package openaicompat

import (
	"encoding/json"
	"errors"
	"fmt"

	"github.com/axisvela/praxo-core-go/v2/pkg/model"
)

type apiRequest struct {
	Model          string              `json:"model"`
	Stream         bool                `json:"stream,omitempty"`
	StreamOptions  *apiStreamOptions   `json:"stream_options,omitempty"`
	Messages       []apiRequestMessage `json:"messages"`
	Tools          []apiTool           `json:"tools,omitempty"`
	ToolChoice     string              `json:"tool_choice,omitempty"`
	Temperature    float64             `json:"temperature,omitempty"`
	ResponseFormat *apiResponseFormat  `json:"response_format,omitempty"`
}

type apiResponseFormat struct {
	Type       string         `json:"type"`
	JSONSchema *apiJSONSchema `json:"json_schema,omitempty"`
}

type apiJSONSchema struct {
	Name   string         `json:"name"`
	Schema map[string]any `json:"schema"`
}

func apiResponseFormatFor(format *model.ResponseFormat) (*apiResponseFormat, error) {
	if format == nil {
		return nil, nil
	}
	if format.Schema == nil {
		return nil, errors.New("openaicompat: response format requires a schema")
	}
	name := format.Name
	if name == "" {
		name = "response"
	}
	return &apiResponseFormat{
		Type: "json_schema",
		JSONSchema: &apiJSONSchema{
			Name:   name,
			Schema: format.Schema,
		},
	}, nil
}

type apiContentPart struct {
	Type     string       `json:"type"`
	Text     string       `json:"text,omitempty"`
	ImageURL *apiImageURL `json:"image_url,omitempty"`
}

type apiImageURL struct {
	URL string `json:"url"`
}

type apiStreamOptions struct {
	IncludeUsage bool `json:"include_usage"`
}

type apiUsage struct {
	PromptTokens        int64 `json:"prompt_tokens"`
	CompletionTokens    int64 `json:"completion_tokens"`
	PromptTokensDetails struct {
		CachedTokens int64 `json:"cached_tokens"`
	} `json:"prompt_tokens_details"`
}

type apiMessage struct {
	Role       string        `json:"role"`
	Content    string        `json:"content,omitempty"`
	ToolCalls  []apiToolCall `json:"tool_calls,omitempty"`
	ToolCallID string        `json:"tool_call_id,omitempty"`
}

type apiRequestMessage struct {
	Role       string        `json:"role"`
	Content    any           `json:"content,omitempty"`
	ToolCalls  []apiToolCall `json:"tool_calls,omitempty"`
	ToolCallID string        `json:"tool_call_id,omitempty"`
}

type apiToolCall struct {
	ID       string          `json:"id"`
	Type     string          `json:"type"`
	Function apiFunctionCall `json:"function"`
}

type apiFunctionCall struct {
	Name      string `json:"name"`
	Arguments string `json:"arguments"`
}

type apiTool struct {
	Type     string      `json:"type"`
	Function apiFunction `json:"function"`
}

type apiFunction struct {
	Name        string         `json:"name"`
	Description string         `json:"description"`
	Parameters  map[string]any `json:"parameters,omitempty"`
}

type apiResponse struct {
	Choices []struct {
		Message      apiMessage `json:"message"`
		FinishReason string     `json:"finish_reason"`
	} `json:"choices"`
	Usage apiUsage `json:"usage"`
	Error *struct {
		Message string `json:"message"`
	} `json:"error"`
}

type apiStreamChunk struct {
	Choices []struct {
		Delta struct {
			Content   string `json:"content"`
			ToolCalls []struct {
				Index    int    `json:"index"`
				ID       string `json:"id"`
				Function struct {
					Name      string `json:"name"`
					Arguments string `json:"arguments"`
				} `json:"function"`
			} `json:"tool_calls"`
		} `json:"delta"`
		FinishReason string `json:"finish_reason"`
	} `json:"choices"`
	Usage *apiUsage `json:"usage"`
	Error *struct {
		Message string `json:"message"`
	} `json:"error"`
}

func apiMessages(messages []model.Message) ([]apiRequestMessage, error) {
	out := make([]apiRequestMessage, 0, len(messages))
	for _, message := range messages {
		content, err := apiMessageContent(message)
		if err != nil {
			return nil, err
		}
		item := apiRequestMessage{
			Role:       message.Role,
			Content:    content,
			ToolCallID: message.ToolID,
		}
		for _, call := range message.ToolCalls {
			arguments, err := json.Marshal(call.Arguments)
			if err != nil {
				return nil, fmt.Errorf("openaicompat: tool %s arguments: %w", call.Name, err)
			}
			item.ToolCalls = append(item.ToolCalls, apiToolCall{
				ID:   call.ID,
				Type: "function",
				Function: apiFunctionCall{
					Name:      call.Name,
					Arguments: string(arguments),
				},
			})
		}
		out = append(out, item)
	}
	return out, nil
}

func apiMessageContent(message model.Message) (any, error) {
	if len(message.ContentBlocks) == 0 {
		if message.Content == "" {
			return nil, nil
		}
		return message.Content, nil
	}
	parts := make([]apiContentPart, 0, len(message.ContentBlocks)+1)
	if message.Content != "" {
		parts = append(parts, apiContentPart{Type: "text", Text: message.Content})
	}
	for _, block := range message.ContentBlocks {
		switch block.Type {
		case "text":
			if block.Text == "" {
				return nil, errors.New("openaicompat: text content block is empty")
			}
			parts = append(parts, apiContentPart{Type: "text", Text: block.Text})
		case "image_url":
			if block.ImageURL == "" {
				return nil, errors.New("openaicompat: image_url content block is empty")
			}
			parts = append(parts, apiContentPart{
				Type:     "image_url",
				ImageURL: &apiImageURL{URL: block.ImageURL},
			})
		default:
			return nil, fmt.Errorf("openaicompat: unsupported content block type %q", block.Type)
		}
	}
	if len(parts) == 0 {
		return nil, nil
	}
	if len(parts) == 1 && parts[0].Type == "text" {
		return parts[0].Text, nil
	}
	return parts, nil
}

func apiTools(specs []model.ToolSpec) []apiTool {
	out := make([]apiTool, 0, len(specs))
	for _, spec := range specs {
		out = append(out, apiTool{
			Type: "function",
			Function: apiFunction{
				Name:        spec.Name,
				Description: spec.Description,
				Parameters:  spec.Parameters,
			},
		})
	}
	return out
}
