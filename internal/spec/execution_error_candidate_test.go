package spec

import (
	"fmt"
	"path/filepath"
	"sort"
	"testing"
)

type executionErrorCode struct {
	Code       string   `json:"code"`
	Category   string   `json:"category"`
	Operations []string `json:"operations"`
	Origin     string   `json:"origin"`
}

type executionErrorBoundary struct {
	Boundary  string `json:"boundary"`
	Operation string `json:"operation"`
	Code      string `json:"code"`
}

type executionErrorCatalog struct {
	Codes      []executionErrorCode     `json:"codes"`
	Boundaries []executionErrorBoundary `json:"boundaries"`
	Projection struct {
		DefaultFields []string `json:"defaultFields"`
		LocalOnly     []string `json:"localOnly"`
	} `json:"projection"`
}

type executionErrorInput struct {
	Failure                      string                `json:"failure"`
	Boundary                     string                `json:"boundary"`
	Operation                    string                `json:"operation"`
	KnownCode                    string                `json:"knownCode"`
	LegacyAbort                  bool                  `json:"legacyAbort"`
	ExecutionAcceptsCancellation bool                  `json:"executionAcceptsCancellation"`
	DeadlineOwnedByExecution     bool                  `json:"deadlineOwnedByExecution"`
	Primary                      *executionErrorInput  `json:"primary"`
	Secondary                    []executionErrorInput `json:"secondary"`
}

type executionErrorVector struct {
	ID       string              `json:"id"`
	Coverage []string            `json:"coverage"`
	Input    executionErrorInput `json:"input"`
	Expect   map[string]string   `json:"expect"`
}

type executionErrorFixture struct {
	Status           string                 `json:"status"`
	BaseSpecVersion  string                 `json:"baseSpecVersion"`
	Kind             string                 `json:"kind"`
	RequiredCoverage []string               `json:"requiredCoverage"`
	Vectors          []executionErrorVector `json:"vectors"`
}

type executionClassification struct {
	Code      string
	Category  string
	Operation string
}

func TestExecutionErrorCandidateVectors(t *testing.T) {
	root := repoRoot(t)
	var catalog executionErrorCatalog
	readJSONFile(t, filepath.Join(root, "spec", "proposals", "execution-errors.json"), &catalog)
	var fixture executionErrorFixture
	readJSONFile(t, filepath.Join(root, "spec", "proposals", "execution-error-vectors.json"), &fixture)
	if fixture.Status != "proposed" || fixture.BaseSpecVersion != "0.2.0" || fixture.Kind != "execution-error-vectors" {
		t.Fatalf("unexpected fixture header: %+v", fixture)
	}
	if len(fixture.Vectors) == 0 {
		t.Fatal("no execution error vectors")
	}
	for _, vector := range fixture.Vectors {
		t.Run(vector.ID, func(t *testing.T) {
			got, err := classifyExecutionError(catalog, vector.Input)
			if err != nil {
				t.Fatalf("classify: %v", err)
			}
			want := executionClassification{
				Code:      vector.Expect["code"],
				Category:  vector.Expect["category"],
				Operation: vector.Expect["operation"],
			}
			if got != want {
				t.Fatalf("classification = %+v, want %+v", got, want)
			}
		})
	}
}

func TestExecutionErrorCandidateCoverage(t *testing.T) {
	root := repoRoot(t)
	var fixture executionErrorFixture
	readJSONFile(t, filepath.Join(root, "spec", "proposals", "execution-error-vectors.json"), &fixture)
	required := map[string]bool{}
	for _, tag := range fixture.RequiredCoverage {
		required[tag] = true
	}
	observed := map[string]bool{}
	for _, vector := range fixture.Vectors {
		for _, tag := range vector.Coverage {
			observed[tag] = true
		}
	}
	if len(required) == 0 {
		t.Fatal("no required coverage")
	}
	for tag := range required {
		if !observed[tag] {
			t.Errorf("missing coverage %q", tag)
		}
	}
	for tag := range observed {
		if !required[tag] {
			t.Errorf("unexpected coverage %q", tag)
		}
	}
}

func TestExecutionErrorCandidateBoundaryCoverage(t *testing.T) {
	root := repoRoot(t)
	var catalog executionErrorCatalog
	readJSONFile(t, filepath.Join(root, "spec", "proposals", "execution-errors.json"), &catalog)
	if len(catalog.Boundaries) == 0 {
		t.Fatal("no boundaries")
	}
	for _, boundary := range catalog.Boundaries {
		t.Run(boundary.Boundary, func(t *testing.T) {
			got, err := classifyExecutionError(catalog, executionErrorInput{
				Failure:  "unclassified",
				Boundary: boundary.Boundary,
			})
			if boundary.Boundary == "cancel" || boundary.Boundary == "deadline" || boundary.Boundary == "abort" {
				if err == nil {
					t.Fatal("context-dependent identity inferred from boundary")
				}
				return
			}
			if err != nil {
				t.Fatal(err)
			}
			if got.Code != boundary.Code || got.Operation != boundary.Operation {
				t.Fatalf("classification = %+v, want %s/%s", got, boundary.Code, boundary.Operation)
			}
		})
	}
}

func TestExecutionErrorCandidatePrivacyProjection(t *testing.T) {
	root := repoRoot(t)
	var catalog executionErrorCatalog
	readJSONFile(t, filepath.Join(root, "spec", "proposals", "execution-errors.json"), &catalog)
	values := map[string]string{
		"code":         "AGENT_MAX_STEPS",
		"category":     "resource",
		"operation":    "run.execute",
		"message":      "provider echoed a secret",
		"cause":        "context.DeadlineExceeded",
		"credentials":  "placeholder",
		"providerBody": "placeholder",
		"remoteCode":   "REMOTE-42",
	}
	projected := map[string]string{}
	for _, field := range catalog.Projection.DefaultFields {
		projected[field] = values[field]
	}
	var keys []string
	for key := range projected {
		keys = append(keys, key)
	}
	sort.Strings(keys)
	if fmt.Sprint(keys) != fmt.Sprint([]string{"category", "code", "operation"}) {
		t.Fatalf("projection keys = %v", keys)
	}
	for _, field := range catalog.Projection.LocalOnly {
		if _, ok := projected[field]; ok {
			t.Errorf("local-only field %q leaked into default projection", field)
		}
	}
}

func TestExecutionErrorCandidateRejectsMissingContext(t *testing.T) {
	root := repoRoot(t)
	var catalog executionErrorCatalog
	readJSONFile(t, filepath.Join(root, "spec", "proposals", "execution-errors.json"), &catalog)
	for _, input := range []executionErrorInput{
		{Failure: "native-cancellation", Boundary: "cancel"},
		{Failure: "native-deadline", Boundary: "deadline"},
		{Failure: "generic-timeout", Boundary: "deadline"},
		{Failure: "known-framework-code", KnownCode: "MODEL_RESPONSE"},
		{Failure: "known-framework-code", KnownCode: "UNKNOWN"},
	} {
		if _, err := classifyExecutionError(catalog, input); err == nil {
			t.Fatalf("missing context accepted: %+v", input)
		}
	}
}

func classifyExecutionError(catalog executionErrorCatalog, input executionErrorInput) (executionClassification, error) {
	if input.Primary != nil {
		return classifyExecutionError(catalog, *input.Primary)
	}
	codes := make(map[string]executionErrorCode, len(catalog.Codes))
	for _, code := range catalog.Codes {
		codes[code.Code] = code
	}
	boundaries := make(map[string]executionErrorBoundary, len(catalog.Boundaries))
	for _, boundary := range catalog.Boundaries {
		boundaries[boundary.Boundary] = boundary
	}
	fallback := func() (executionClassification, error) {
		if input.Boundary == "cancel" || input.Boundary == "deadline" || input.Boundary == "abort" {
			return executionClassification{}, fmt.Errorf("execution context or trusted classification required")
		}
		boundary, ok := boundaries[input.Boundary]
		if !ok {
			return executionClassification{}, fmt.Errorf("unknown boundary %q", input.Boundary)
		}
		operation := input.Operation
		if operation == "" {
			operation = boundary.Operation
		}
		return executionErrorResult(codes, boundary.Code, operation)
	}
	known := func() (executionClassification, error) {
		code, ok := codes[input.KnownCode]
		if !ok {
			return executionClassification{}, fmt.Errorf("unknown known code %q", input.KnownCode)
		}
		operation := input.Operation
		if operation == "" {
			if boundary, ok := boundaries[input.Boundary]; ok && boundary.Code == code.Code && containsString(code.Operations, boundary.Operation) {
				operation = boundary.Operation
			}
		}
		return executionErrorResult(codes, code.Code, operation)
	}
	cancellation := func() (executionClassification, error) {
		if input.LegacyAbort {
			return executionErrorResult(codes, "AGENT_ABORTED", input.Operation)
		}
		if !input.ExecutionAcceptsCancellation {
			return fallback()
		}
		return executionErrorResult(codes, "AGENT_CANCELLED", executionErrorBoundaryOperation(input, boundaries))
	}
	deadline := func() (executionClassification, error) {
		if !input.DeadlineOwnedByExecution {
			return fallback()
		}
		return executionErrorResult(codes, "AGENT_DEADLINE_EXCEEDED", executionErrorBoundaryOperation(input, boundaries))
	}
	switch input.Failure {
	case "known-framework-code", "middleware-forward":
		return known()
	case "unclassified", "callback-own", "generic-timeout":
		return fallback()
	case "native-cancellation":
		return cancellation()
	case "native-deadline":
		return deadline()
	case "unknown-remote-code":
		return executionErrorResult(codes, "EXECUTION_INTERNAL", "run.execute")
	default:
		return executionClassification{}, fmt.Errorf("unknown failure kind %q", input.Failure)
	}
}

func executionErrorBoundaryOperation(input executionErrorInput, boundaries map[string]executionErrorBoundary) string {
	if input.Operation != "" {
		return input.Operation
	}
	if boundary, ok := boundaries[input.Boundary]; ok {
		return boundary.Operation
	}
	return ""
}

func executionErrorResult(codes map[string]executionErrorCode, code, operation string) (executionClassification, error) {
	entry, ok := codes[code]
	if !ok {
		return executionClassification{}, fmt.Errorf("unknown code %q", code)
	}
	if operation == "" {
		if len(entry.Operations) != 1 {
			return executionClassification{}, fmt.Errorf("owning operation required for %q", code)
		}
		operation = entry.Operations[0]
	} else if !containsString(entry.Operations, operation) {
		return executionClassification{}, fmt.Errorf("operation %q not declared for %s", operation, code)
	}
	return executionClassification{Code: code, Category: entry.Category, Operation: operation}, nil
}

func containsString(values []string, want string) bool {
	for _, value := range values {
		if value == want {
			return true
		}
	}
	return false
}
