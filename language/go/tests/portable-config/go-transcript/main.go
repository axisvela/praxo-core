package main

import (
	"encoding/json"
	"flag"
	"fmt"
	"os"

	"github.com/axisvela/praxo-core-go/v2/tests/portable-config/scenario"
)

func main() {
	name := flag.String("scenario", "named-allow", "scenario name")
	flag.Parse()
	root, err := scenario.RepoRoot()
	if err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
	result, err := scenario.Run(*name, root)
	if err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
	encoded, err := json.Marshal(result)
	if err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
	fmt.Println(string(encoded))
}
