module github.com/axisvela/praxo-core/v2/language/go/examples/representative-chain

go 1.26.0

require (
	github.com/axisvela/praxo-core/adapters/harmovela v0.0.0
	github.com/axisvela/praxo-core/adapters/mcp v0.3.0
	github.com/axisvela/praxo-core/adapters/otel v0.0.0
	github.com/axisvela/praxo-core/v2 v2.16.0
	github.com/modelcontextprotocol/go-sdk v1.8.0
	go.opentelemetry.io/otel/sdk v1.47.0
)

require (
	github.com/cespare/xxhash/v2 v2.3.0 // indirect
	github.com/go-logr/logr v1.4.4 // indirect
	github.com/go-logr/stdr v1.2.2 // indirect
	github.com/google/jsonschema-go v0.4.3 // indirect
	github.com/google/uuid v1.6.0 // indirect
	github.com/segmentio/asm v1.1.3 // indirect
	github.com/segmentio/encoding v0.5.4 // indirect
	github.com/yosida95/uritemplate/v3 v3.0.2 // indirect
	go.opentelemetry.io/auto/sdk v1.2.1 // indirect
	go.opentelemetry.io/otel v1.47.0 // indirect
	go.opentelemetry.io/otel/log v1.47.0 // indirect
	go.opentelemetry.io/otel/metric v1.47.0 // indirect
	go.opentelemetry.io/otel/trace v1.47.0 // indirect
	golang.org/x/oauth2 v0.35.0 // indirect
	golang.org/x/sync v0.20.0 // indirect
	golang.org/x/sys v0.48.0 // indirect
	golang.org/x/time v0.15.0 // indirect
)

replace (
	github.com/axisvela/praxo-core/adapters/harmovela => ../../../../adapters/harmovela
	github.com/axisvela/praxo-core/adapters/mcp => ../../../../adapters/mcp
	github.com/axisvela/praxo-core/adapters/otel => ../../../../adapters/otel
	github.com/axisvela/praxo-core/v2 => ../../../..
)
