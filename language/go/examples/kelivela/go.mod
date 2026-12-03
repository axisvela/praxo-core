module github.com/axisvela/praxo-core/examples/kelivela

go 1.25.0

require github.com/axisvela/praxo-core/adapters/kelivela v0.0.0

require (
	github.com/axisvela/kelivela-open/sdk/go v0.1.0 // indirect
	github.com/axisvela/praxo-core/adapters/workspace v0.0.0 // indirect
	github.com/axisvela/praxo-core/v2 v2.4.0 // indirect
)

replace github.com/axisvela/praxo-core/adapters/kelivela => ../../../../adapters/kelivela

replace github.com/axisvela/praxo-core/adapters/workspace => ../../../../adapters/workspace

replace github.com/axisvela/praxo-core/v2 => ../../../..

replace github.com/axisvela/kelivela-open/sdk/go => ../../../../kelivela-open/sdk/go
