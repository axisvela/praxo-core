module github.com/axisvela/praxo-core-go/examples/kelivela

go 1.25.0

require github.com/axisvela/praxo-core-go/adapters/kelivela v0.0.0

require (
	github.com/axisvela/kelivela-open/sdk/go v0.1.0 // indirect
	github.com/axisvela/praxo-core-go/adapters/workspace v0.1.0 // indirect
	github.com/axisvela/praxo-core-go/v2 v2.20.0 // indirect
)

replace github.com/axisvela/praxo-core-go/adapters/kelivela => ../../adapters/kelivela

replace github.com/axisvela/praxo-core-go/adapters/workspace => ../../adapters/workspace

replace github.com/axisvela/praxo-core-go/v2 => ../..

replace github.com/axisvela/kelivela-open/sdk/go => ../../../../kelivela-open/sdk/go
