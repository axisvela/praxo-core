package agent

import (
	"context"
	"errors"
	"sync/atomic"
	"time"

	"github.com/axisvela/praxo-core-go/v2/pkg/event"
	"github.com/axisvela/praxo-core-go/v2/pkg/memory"
	"github.com/axisvela/praxo-core-go/v2/pkg/model"
	"github.com/axisvela/praxo-core-go/v2/pkg/policy"
	"github.com/axisvela/praxo-core-go/v2/pkg/tool"
)

var runSequence atomic.Uint64

// ErrMaxSteps is returned when the agent exceeds its step budget.
var ErrMaxSteps = errors.New("agent: max steps exceeded")

// ErrMaxTokens is returned when the agent exceeds its token budget.
var ErrMaxTokens = errors.New("agent: max tokens exceeded")

// ErrApprovalDenied is returned when an interrupt handler rejects a tool call.
var ErrApprovalDenied = errors.New("agent: tool call denied by approval")

// ErrPolicyDenied is returned when Policy denies an action.
var ErrPolicyDenied = errors.New("agent: policy denied")

var errPolicyFailed = errors.New("agent: policy authorization failed")

// ErrInterruptUnhandled is returned when a tool requires approval but no
// handler is configured.
var ErrInterruptUnhandled = errors.New("agent: approval handler not configured")

// Agent is a governed model/tool loop.
type Agent struct {
	Model           model.Model
	ModelMiddleware []ModelMiddleware
	Middleware      []Middleware
	SystemPrompt    string
	Tools           *tool.Registry
	Memory          memory.Store
	Skills          SkillProvider
	SkillsLimit     int
	SkillTrust      *SkillTrust
	Events          event.Sink
	Policy          policy.Hook
	ResponseFormat  *model.ResponseFormat
	InterruptOn     map[string]bool
	OnInterrupt     func(ctx context.Context, interrupt Interrupt) (bool, error)
	// OnInterruptDecision, when set, takes precedence over OnInterrupt and
	// supports approve/edit/reject/respond decisions.
	OnInterruptDecision InterruptHandler
	MaxSteps            int
	// MaxParallelTools bounds concurrent tool invocations within one step.
	// Values <= 1 run tools sequentially.
	MaxParallelTools int
	// MaxTokens stops the run once accumulated input+output tokens exceed it.
	MaxTokens int64
	// Context bounds the estimated prompt size before each model call.
	Context *ContextBudget
	// Compactor optionally summarizes or offloads older context before the
	// deterministic budget pass.
	Compactor ContextCompactor
	// Offloader stores large tool results outside the prompt when the result
	// exceeds OffloadThresholdBytes.
	Offloader             Offloader
	OffloadThresholdBytes int
	// PromptCache returns provider cache hints for the current prompt.
	PromptCache func([]model.Message) *model.CacheHint
	// StructuredOutput optionally binds a JSON schema to this agent.
	StructuredOutput *StructuredOutput
	// ToolChoice is forwarded to the model (auto, none, required).
	ToolChoice string
	// AllowedTools limits both advertised and invokable tools. Empty means all.
	AllowedTools []string
	// Recall injects matching memory records into the prompt.
	Recall      bool
	RecallLimit int
	Retry       RetryPolicy
	// ToolRetry optionally wraps each resolved tool with retry semantics.
	ToolRetry *tool.RetryPolicy
	Hooks     Hooks
	// OnStream receives typed run-stream projections.
	OnStream func(StreamPart) error
	// OnDelta receives streamed text fragments when Model implements
	// model.StreamingModel. It may be nil.
	OnDelta func(delta string)
	// Deadline bounds a run and propagates through the execution context.
	Deadline time.Duration
	// OutcomeLedger optionally records a bounded terminal outcome per run.
	OutcomeLedger OutcomeLedger
	// Lifecycle receives optional execution lifecycle observations.
	Lifecycle LifecycleObserver

	governed            bool
	governedTools       map[string]struct{}
	governedToolBinding map[string]tool.Tool
	allowNoPolicy       bool
	validated           bool
}
