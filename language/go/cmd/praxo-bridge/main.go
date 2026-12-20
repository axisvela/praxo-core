package main

import (
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"

	"github.com/axisvela/praxo-core-go/v2/cmd/praxo-bridge/internal/bridge"
)

const maxInputBytes = 16 << 20

// readInput bounds stdin before dispatch so a hostile or stuck stream cannot
// force unbounded allocation on input-free commands.
func readInput(reader io.Reader) ([]byte, error) {
	data, err := io.ReadAll(io.LimitReader(reader, maxInputBytes+1))
	if err != nil {
		return nil, err
	}
	if len(data) > maxInputBytes {
		return nil, fmt.Errorf("bridge: input exceeds %d bytes", maxInputBytes)
	}
	return data, nil
}

func main() {
	var input []byte
	var err error
	if len(os.Args) > 1 && os.Args[1] != "version" {
		input, err = readInput(os.Stdin)
		if err != nil {
			fail("BRIDGE_IO", err)
		}
	}
	emit := func(value any) {
		encoder := json.NewEncoder(os.Stdout)
		encoder.SetEscapeHTML(false)
		if err := encoder.Encode(value); err != nil {
			fmt.Fprintln(os.Stderr, err)
		}
	}
	result, err := bridge.RunWithEmitter(os.Args[1:], input, emit)
	if err != nil {
		var contract *bridge.ContractError
		if errors.As(err, &contract) {
			fail(contract.Code, err)
		}
		var usage *bridge.UsageError
		if errors.As(err, &usage) {
			fail("BRIDGE_USAGE", err)
		}
		fail("BRIDGE_COMMAND", err)
	}
	if result != nil {
		encoder := json.NewEncoder(os.Stdout)
		encoder.SetEscapeHTML(false)
		if err := encoder.Encode(result); err != nil {
			fmt.Fprintln(os.Stderr, err)
			os.Exit(1)
		}
	}
}

func fail(code string, err error) {
	encoder := json.NewEncoder(os.Stdout)
	encoder.SetEscapeHTML(false)
	_ = encoder.Encode(map[string]any{
		"error": map[string]any{
			"code":    code,
			"message": err.Error(),
		},
	})
	fmt.Fprintln(os.Stderr, err.Error())
	var usage *bridge.UsageError
	if errors.As(err, &usage) {
		os.Exit(2)
	}
	os.Exit(1)
}
