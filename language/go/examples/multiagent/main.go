package main

import (
	"context"
	"fmt"
	"log"
	"strings"
	"time"

	"github.com/axisvela/praxo-core-go/v2/pkg/agent/delegation"
	"github.com/axisvela/praxo-core-go/v2/pkg/agent/governeddelegation"
	"github.com/axisvela/praxo-core-go/v2/pkg/model"
	"github.com/axisvela/praxo-core-go/v2/pkg/policy"
)

func main() {
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	result, err := runSupervisor(ctx)
	if err != nil {
		log.Fatal(err)
	}
	fmt.Println("researcher:", result.Outputs["researcher"])
	fmt.Println("writer:", result.Outputs["writer"])
	fmt.Println("slow subagent canceled:", result.Canceled)
}

type outcome struct {
	Outputs  map[string]string
	Canceled bool
}

func runSupervisor(ctx context.Context) (outcome, error) {
	hook := policy.FuncHook(func(context.Context, policy.Action) (policy.Decision, error) {
		return policy.Decision{Allowed: true}, nil
	})
	root, err := governeddelegation.New(ctx, routerModel{}, nil, nil, nil, hook, governeddelegation.Limits{
		ChildRuns: 4, ModelCalls: 4, MaxDepth: 1,
	})
	if err != nil {
		return outcome{}, err
	}
	defer root.Cancel()
	manager, err := governeddelegation.NewManager(root, 2, 4)
	if err != nil {
		return outcome{}, err
	}
	defer func() {
		closeCtx, cancel := context.WithTimeout(context.Background(), time.Second)
		defer cancel()
		_ = manager.Close(closeCtx)
	}()

	type job struct {
		name   string
		prompt string
	}
	jobs := []job{
		{name: "researcher", prompt: "find the status"},
		{name: "writer", prompt: "write the report"},
	}
	handles := map[string]*governeddelegation.Handle{}
	for _, item := range jobs {
		handle, err := manager.Launch(manager.Root(), item.prompt, []string{}, nil)
		if err != nil {
			return outcome{}, err
		}
		handles[item.name] = handle
	}

	waitCtx, waitCancel := context.WithTimeout(ctx, 2*time.Second)
	defer waitCancel()
	outputs := map[string]string{}
	for _, item := range jobs {
		task, err := manager.Wait(waitCtx, handles[item.name])
		if err != nil {
			return outcome{}, fmt.Errorf("wait for %s: %w", item.name, err)
		}
		switch task.Status {
		case delegation.SubagentCompleted:
			outputs[item.name] = task.Output
		case delegation.SubagentFailed:
			return outcome{}, fmt.Errorf("%s failed: %s", item.name, task.Error)
		case delegation.SubagentCanceled:
			return outcome{}, fmt.Errorf("%s was canceled", item.name)
		default:
			return outcome{}, fmt.Errorf("%s returned status %s", item.name, task.Status)
		}
	}

	slow, err := manager.Launch(manager.Root(), "wait forever", []string{}, nil)
	if err != nil {
		return outcome{}, err
	}
	if err := manager.Cancel(slow); err != nil {
		return outcome{}, err
	}
	task, err := manager.Wait(ctx, slow)
	if err != nil {
		return outcome{}, err
	}
	return outcome{Outputs: outputs, Canceled: task.Status == delegation.SubagentCanceled}, nil
}

type routerModel struct{}

func (routerModel) Generate(ctx context.Context, req model.Request) (model.Response, error) {
	prompt := lastUserMessage(req.Messages)
	if prompt == "wait forever" {
		<-ctx.Done()
		return model.Response{}, ctx.Err()
	}
	label := "draft"
	if strings.Contains(prompt, "status") {
		label = "research"
	}
	return model.Response{Message: model.Message{
		Role:    model.RoleAssistant,
		Content: label + ": " + prompt,
	}}, nil
}

func lastUserMessage(messages []model.Message) string {
	for i := len(messages) - 1; i >= 0; i-- {
		if messages[i].Role == model.RoleUser {
			return messages[i].Content
		}
	}
	return ""
}
