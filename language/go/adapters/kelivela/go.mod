module github.com/axisvela/praxo-core-go/adapters/kelivela

go 1.25.0

require (
	github.com/axisvela/kelivela-open/sdk/go v0.1.0
	github.com/axisvela/praxo-core-go/adapters/workspace v0.1.0
)

require github.com/axisvela/praxo-core-go/v2 v2.16.0

replace github.com/axisvela/praxo-core-go/adapters/workspace => ../workspace

replace github.com/axisvela/praxo-core-go/v2 => ../..
