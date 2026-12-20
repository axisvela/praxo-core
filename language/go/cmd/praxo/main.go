package main

import (
	"encoding/json"
	"flag"
	"fmt"
	"io"
	"os"

	"github.com/axisvela/praxo-core-go/v2/internal/portableconfig"
)

var implementationContracts = map[string]string{
	"go":     "0.3.0",
	"python": "0.3.0",
}

var implementationCapabilities = map[string]map[string]struct{}{
	"go":     {"final-tool-reauthorization": {}},
	"python": {"final-tool-reauthorization": {}},
}

var implementationExtensions = map[string]map[string]struct{}{
	"go":     {},
	"python": {},
}

type checkReport struct {
	File              string                      `json:"file"`
	Implementation    string                      `json:"implementation"`
	ContractVersion   string                      `json:"contractVersion"`
	Supported         bool                        `json:"supported"`
	Capabilities      []string                    `json:"capabilities"`
	Extensions        []string                    `json:"extensions"`
	SkippedExtensions []string                    `json:"skippedExtensions"`
	BindingResolution string                      `json:"bindingResolution"`
	Reason            string                      `json:"reason,omitempty"`
	Diagnostics       []portableconfig.Diagnostic `json:"diagnostics"`
}

func main() {
	os.Exit(run(os.Args[1:], os.Stdout, os.Stderr))
}

func run(args []string, stdout, stderr io.Writer) int {
	if len(args) < 2 || args[0] != "config" {
		usage(stderr)
		return 2
	}
	switch args[1] {
	case "validate":
		return runValidate(args[2:], stdout, stderr)
	case "check":
		return runCheck(args[2:], stdout, stderr)
	default:
		usage(stderr)
		return 2
	}
}

func usage(w io.Writer) {
	fmt.Fprintln(w, "usage: praxo config validate --file FILE [--json] [--allow-no-policy]")
	fmt.Fprintln(w, "       praxo config check --file FILE --implementation go|python [--json] [--allow-no-policy]")
	fmt.Fprintln(w, "       praxo run is not implemented in this prototype")
}

func runValidate(args []string, stdout, stderr io.Writer) int {
	flags := flag.NewFlagSet("validate", flag.ContinueOnError)
	flags.SetOutput(stderr)
	file := flags.String("file", "", "configuration file")
	jsonOut := flags.Bool("json", false, "JSON output")
	allowNoPolicy := flags.Bool("allow-no-policy", false, "trusted host permits no-policy mode")
	if err := flags.Parse(args); err != nil {
		return 2
	}
	if *file == "" {
		usage(stderr)
		return 2
	}
	data, err := os.ReadFile(*file)
	if err != nil {
		fmt.Fprintf(stderr, "read config: %v\n", err)
		return 2
	}
	_, diagnostics := portableconfig.Validate(data, *allowNoPolicy)
	if *jsonOut {
		_ = json.NewEncoder(stdout).Encode(map[string]any{
			"valid":       len(diagnostics) == 0,
			"diagnostics": diagnostics,
		})
	} else if len(diagnostics) == 0 {
		fmt.Fprintln(stdout, "valid")
	} else {
		for _, item := range diagnostics {
			fmt.Fprintf(stdout, "%s %s %v: %s\n", item.Stage, item.Code, item.Path, item.Message)
		}
	}
	if len(diagnostics) > 0 {
		return 1
	}
	return 0
}

func runCheck(args []string, stdout, stderr io.Writer) int {
	flags := flag.NewFlagSet("check", flag.ContinueOnError)
	flags.SetOutput(stderr)
	file := flags.String("file", "", "configuration file")
	implementation := flags.String("implementation", "", "target implementation")
	jsonOut := flags.Bool("json", false, "JSON output")
	allowNoPolicy := flags.Bool("allow-no-policy", false, "trusted host permits no-policy mode")
	if err := flags.Parse(args); err != nil {
		return 2
	}
	if *file == "" || *implementation == "" {
		usage(stderr)
		return 2
	}
	data, err := os.ReadFile(*file)
	if err != nil {
		fmt.Fprintf(stderr, "read config: %v\n", err)
		return 2
	}
	config, diagnostics := portableconfig.Validate(data, *allowNoPolicy)
	report := checkReport{
		File:              *file,
		Implementation:    *implementation,
		ContractVersion:   config.ContractVersion,
		Capabilities:      append([]string(nil), config.Agent.Requirements...),
		Extensions:        []string{},
		SkippedExtensions: []string{},
		BindingResolution: "host-required",
		Diagnostics:       diagnostics,
	}
	contract, known := implementationContracts[*implementation]
	declaredCapabilities := implementationCapabilities[*implementation]
	declaredExtensions := implementationExtensions[*implementation]
	switch {
	case len(diagnostics) > 0:
		report.Reason = "configuration is invalid"
	case !known:
		report.Reason = "unknown implementation; only go and python prototypes are declared"
	case config.ContractVersion != contract:
		report.Reason = "contract version is not supported by the selected implementation"
	default:
		for _, requirement := range config.Agent.Requirements {
			if _, ok := declaredCapabilities[requirement]; !ok {
				report.Reason = fmt.Sprintf("unsupported mandatory capability %q", requirement)
				break
			}
		}
		if report.Reason == "" {
			for _, extension := range config.Extensions {
				if _, ok := declaredExtensions[extension.ID]; ok {
					report.Extensions = append(report.Extensions, extension.ID)
					continue
				}
				if extension.IsRequired() {
					report.Reason = fmt.Sprintf("required extension %q is not declared by %s", extension.ID, *implementation)
					break
				}
				report.SkippedExtensions = append(report.SkippedExtensions, extension.ID)
			}
		}
	}
	report.Supported = report.Reason == ""
	if *jsonOut {
		_ = json.NewEncoder(stdout).Encode(report)
	} else if report.Supported {
		fmt.Fprintf(stdout, "supported: %s (%s); binding resolution: host-required\n", *implementation, contract)
	} else {
		fmt.Fprintf(stdout, "unsupported: %s\n", report.Reason)
	}
	if !report.Supported {
		return 1
	}
	return 0
}
