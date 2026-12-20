package main

import (
	"context"
	"flag"
	"fmt"
	"log"
	"os"
	"strings"
	"time"

	otelsink "github.com/axisvela/praxo-core-go/adapters/otel"
	"github.com/axisvela/praxo-core-go/v2/adapters/openaicompat"
	"github.com/axisvela/praxo-core-go/v2/pkg/agent"
	"github.com/axisvela/praxo-core-go/v2/pkg/event"
	"github.com/axisvela/praxo-core-go/v2/pkg/memory"
	"github.com/axisvela/praxo-core-go/v2/pkg/policy"
	"github.com/axisvela/praxo-core-go/v2/pkg/tool"
	"github.com/axisvela/praxo-core-go/v2/pkg/vfs/localfs"
	"github.com/axisvela/praxo-core-go/v2/pkg/vfs/vfstools"
	"go.opentelemetry.io/otel/exporters/otlp/otlptrace/otlptracehttp"
	"go.opentelemetry.io/otel/exporters/stdout/stdouttrace"
	sdktrace "go.opentelemetry.io/otel/sdk/trace"
)

func main() {
	if err := run(); err != nil {
		log.Fatal(err)
	}
}

func run() error {
	workspace := flag.String("workspace", "workspace", "local workspace directory")
	prompt := flag.String("prompt", "List the workspace, read any text files, and summarize them.", "request to send")
	baseURL := flag.String("base-url", envOr("PRAXO_BASE_URL", "http://localhost:11434/v1"), "OpenAI-compatible base URL")
	modelName := flag.String("model", envOr("PRAXO_MODEL", "llama3.2"), "model name")
	otelEnabled := flag.Bool("otel", false, "export event spans with OpenTelemetry")
	flag.Parse()

	backend, err := localfs.New(*workspace)
	if err != nil {
		return err
	}

	registry := tool.NewRegistry()
	for _, item := range vfstools.Tools(backend) {
		registry.Register(item)
	}

	var provider *sdktrace.TracerProvider
	if *otelEnabled {
		provider, err = newTracerProvider(context.Background())
		if err != nil {
			return err
		}
		defer func() {
			ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
			defer cancel()
			if err := provider.Shutdown(ctx); err != nil {
				log.Printf("shutdown OpenTelemetry provider: %v", err)
			}
		}()
	}

	ag, err := agent.New(agent.Options{
		Model: openaicompat.Adapter{
			BaseURL: *baseURL,
			APIKey:  os.Getenv("PRAXO_API_KEY"),
			Model:   *modelName,
		},
		SystemPrompt: "You are a workspace assistant. Use the fs.* tools to inspect and edit files. Keep all changes inside the workspace.",
		Tools:        registry,
		Memory:       memory.NewMemoryStore(),
		Recall:       true,
		MaxSteps:     8,
		Context:      &agent.ContextBudget{MaxTokens: 4000, KeepRecent: 8},
		Events:       newEventSink(provider),
		Policy:       policy.FuncHook(workspacePolicy),
	})
	if err != nil {
		return err
	}

	result, err := ag.Run(context.Background(), agent.Session{
		ID:          fmt.Sprintf("reference-%d", time.Now().Unix()),
		TenantID:    "local",
		WorkspaceID: *workspace,
	}, *prompt)
	if err != nil {
		return err
	}
	fmt.Println(result.Output)
	return nil
}

func newTracerProvider(ctx context.Context) (*sdktrace.TracerProvider, error) {
	exporterName := strings.ToLower(strings.TrimSpace(envOr("PRAXO_OTEL_EXPORTER", "stdout")))

	var exporter sdktrace.SpanExporter
	var err error
	switch exporterName {
	case "stdout":
		exporter, err = stdouttrace.New(stdouttrace.WithPrettyPrint())
	case "otlp":
		exporter, err = otlptracehttp.New(ctx)
	default:
		return nil, fmt.Errorf("unsupported PRAXO_OTEL_EXPORTER %q: use stdout or otlp", exporterName)
	}
	if err != nil {
		return nil, fmt.Errorf("create %s OpenTelemetry exporter: %w", exporterName, err)
	}

	return sdktrace.NewTracerProvider(sdktrace.WithBatcher(exporter)), nil
}

func newEventSink(provider *sdktrace.TracerProvider) event.Sink {
	sinks := event.MultiSink{
		event.FuncSink(func(_ context.Context, ev event.Event) error {
			fmt.Fprintln(os.Stderr, "event:", ev.Type)
			return nil
		}),
	}
	if provider != nil {
		otelSink := otelsink.New(provider)
		otelSink.IncludeCorrelationIDs = true
		sinks = append(sinks, otelSink)
	}
	return sinks
}

func envOr(key, fallback string) string {
	if value := os.Getenv(key); value != "" {
		return value
	}
	return fallback
}

func workspacePolicy(_ context.Context, action policy.Action) (policy.Decision, error) {
	if action.Kind == "model.generate" || strings.HasPrefix(action.ToolName, "fs.") {
		return policy.Decision{Allowed: true, Reason: "workspace policy"}, nil
	}
	return policy.Decision{Allowed: false, Reason: "action is not allowed"}, nil
}
