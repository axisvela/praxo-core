package agent

import (
	"errors"
	"maps"
	"reflect"
	"slices"

	"github.com/axisvela/praxo-core-go/v2/pkg/model"
	"github.com/axisvela/praxo-core-go/v2/pkg/tool"
)

func (a *Agent) snapshot() (*Agent, error) {
	run := *a
	if run.Model == nil {
		return nil, errors.New("agent: model is required")
	}
	if !run.validated {
		return nil, errors.New("agent: build with agent.New or agent.NewLegacy")
	}
	if run.governed && run.Policy == nil && !run.allowNoPolicy {
		return nil, errors.New("agent: policy required unless explicitly allowed absent")
	}
	run.Middleware = slices.Clone(run.Middleware)
	run.ModelMiddleware = slices.Clone(run.ModelMiddleware)
	run.AllowedTools = slices.Clone(run.AllowedTools)
	run.InterruptOn = maps.Clone(run.InterruptOn)
	run.SkillTrust = cloneSkillTrust(run.SkillTrust)
	run.governedTools = maps.Clone(run.governedTools)
	if run.governedToolBinding != nil {
		bindings := make(map[string]tool.Tool, len(run.governedToolBinding))
		for name, bound := range run.governedToolBinding {
			bindings[name] = bound
		}
		run.governedToolBinding = bindings
	}
	if run.Context != nil {
		budget := *run.Context
		run.Context = &budget
	}
	if run.ToolRetry != nil {
		retry := *run.ToolRetry
		run.ToolRetry = &retry
	}
	if run.ResponseFormat != nil {
		format := *run.ResponseFormat
		format.Schema = cloneArguments(format.Schema)
		run.ResponseFormat = &format
	}
	if run.StructuredOutput != nil {
		output := *run.StructuredOutput
		output.Schema = cloneArguments(output.Schema)
		run.StructuredOutput = &output
		for i, mw := range run.Middleware {
			if mw.Name == "structured-output" {
				run.Middleware[i] = output.Middleware()
				break
			}
		}
	}
	return &run, nil
}

func cloneToolCall(call model.ToolCall) model.ToolCall {
	call.Arguments = cloneArguments(call.Arguments)
	return call
}

func cloneArguments(args map[string]any) map[string]any {
	if args == nil {
		return nil
	}
	cloned, ok := cloneValue(args).(map[string]any)
	if !ok {
		return args
	}
	return cloned
}

func cloneValue(value any) any {
	if value == nil {
		return nil
	}
	return cloneReflect(reflect.ValueOf(value)).Interface()
}

func cloneReflect(v reflect.Value) reflect.Value {
	if !v.IsValid() {
		return v
	}
	switch v.Kind() {
	case reflect.Interface:
		if v.IsNil() {
			return reflect.Zero(v.Type())
		}
		out := reflect.New(v.Type()).Elem()
		out.Set(cloneReflect(v.Elem()))
		return out
	case reflect.Map:
		if v.IsNil() {
			return reflect.Zero(v.Type())
		}
		out := reflect.MakeMapWithSize(v.Type(), v.Len())
		iter := v.MapRange()
		for iter.Next() {
			out.SetMapIndex(cloneReflect(iter.Key()), cloneReflect(iter.Value()))
		}
		return out
	case reflect.Slice:
		if v.IsNil() {
			return reflect.Zero(v.Type())
		}
		out := reflect.MakeSlice(v.Type(), v.Len(), v.Len())
		for i := 0; i < v.Len(); i++ {
			out.Index(i).Set(cloneReflect(v.Index(i)))
		}
		return out
	case reflect.Array:
		out := reflect.New(v.Type()).Elem()
		for i := 0; i < v.Len(); i++ {
			out.Index(i).Set(cloneReflect(v.Index(i)))
		}
		return out
	case reflect.Ptr:
		if v.IsNil() {
			return reflect.Zero(v.Type())
		}
		out := reflect.New(v.Type().Elem())
		out.Elem().Set(cloneReflect(v.Elem()))
		return out
	default:
		return v
	}
}
