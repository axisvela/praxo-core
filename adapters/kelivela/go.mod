module github.com/axisvela/praxo-core/adapters/kelivela

go 1.25.0

require (
	github.com/axisvela/kelivela-open/sdk/go v0.1.0
	github.com/axisvela/praxo-core/adapters/workspace v0.1.0
)

require github.com/axisvela/praxo-core/v2 v2.16.0

replace github.com/axisvela/praxo-core/adapters/workspace => ../workspace

replace github.com/axisvela/praxo-core/v2 => ../..
