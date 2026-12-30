package delegation

import (
	"context"
	"errors"
	"time"

	"github.com/axisvela/praxo-core-go/v2/pkg/model"
)

type SubagentMode string

const (
	SubagentIsolated SubagentMode = "isolated"
	SubagentFork     SubagentMode = "fork"
)

type SubagentStatus string

const (
	SubagentQueued    SubagentStatus = "queued"
	SubagentRunning   SubagentStatus = "running"
	SubagentCompleted SubagentStatus = "completed"
	SubagentFailed    SubagentStatus = "failed"
	SubagentCanceled  SubagentStatus = "canceled"
)

type SubagentRequest struct {
	ParentSessionID string
	AgentID         string
	TaskID          string
	Prompt          string
	Context         map[string]any
	Mode            SubagentMode
	History         []model.Message
}

type SubagentResult struct {
	TaskID  string
	AgentID string
	Output  string
	Usage   model.Usage
}

type SubagentRunner interface {
	Run(ctx context.Context, req SubagentRequest) (SubagentResult, error)
}

type ControllableRunner interface {
	SubagentRunner
	Update(ctx context.Context, taskID, prompt string) error
}

type SubagentTask struct {
	ID              string         `json:"id"`
	ParentSessionID string         `json:"parentSessionId"`
	AgentID         string         `json:"agentId"`
	Mode            SubagentMode   `json:"mode"`
	Status          SubagentStatus `json:"status"`
	Output          string         `json:"output,omitempty"`
	Error           string         `json:"error,omitempty"`
	CreatedAt       time.Time      `json:"createdAt"`
	UpdatedAt       time.Time      `json:"updatedAt"`
}

var ErrSubagentUpdateUnsupported = errors.New("agent: subagent update unsupported")
