# KELIVELA Sandbox

This example uses `R/kelivela.R` to write and read a UTF-8 file, list entries,
execute a command, expose the five `fs.*` tools, and close the sandbox.

The example supplies an in-process transport, so it runs without a KELIVELA
endpoint, credentials, or network access.

## Run the deterministic check

From `language/r`:

```bash
Rscript examples/kelivela/main.R
```

Expected output:

```text
kelivela example: ok
```
