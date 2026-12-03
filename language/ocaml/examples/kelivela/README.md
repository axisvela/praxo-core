# KELIVELA Sandbox

This example wires `Praxo_kelivela` to a deterministic in-memory transport and
runs the sandbox-backed `fs.read`, `fs.write`, `fs.list`, `fs.delete`, and
`fs.execute` tools. It does not contact a live KELIVELA service.

From the repository root:

```bash
python language/ocaml/run-tests.py
ocamlc -I language/ocaml/build unix.cma language/ocaml/build/praxo_core.cma language/ocaml/examples/kelivela/kelivela.ml -o build/praxo-ocaml-kelivela
ocamlrun build/praxo-ocaml-kelivela
```

Expected output:

```text
OCaml KELIVELA example passed
```

The transport returns fixed responses for the create, wait, file, operation, and
close calls. Replace it with a real HTTP transport to use a KELIVELA endpoint;
the adapter owns no HTTP client, retry policy, or live-provider evidence.
