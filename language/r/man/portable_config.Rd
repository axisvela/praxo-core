\name{portable_load}
\alias{portable_load}
\alias{portable_api_version}
\alias{portable_binding_failure}
\alias{portable_binding_safe}
\alias{portable_config_error}
\alias{portable_diag}
\alias{portable_failure}
\alias{portable_has_nonfinite}
\alias{portable_has_null}
\alias{portable_int}
\alias{portable_max_depth}
\alias{portable_max_input_bytes}
\alias{portable_max_int}
\alias{portable_nonempty}
\alias{portable_parse}
\alias{portable_scan}
\alias{portable_schema}
\alias{portable_schema_add}
\alias{portable_semantic_add}
\alias{portable_semantics}
\alias{portable_stage_order}
\alias{portable_unknown}
\alias{portable_valid_utf8}
\alias{portable_validate}
\alias{portable_validate_file}
\title{Portable Configuration Parsing and Legacy 0.3.0 Assembly}
\description{
Shared native strict parsing, schema and semantic diagnostics for the
PRAXO-CORE (praxo-core, praxocore) R Framework Implementation.
}
\usage{
portable_load(data, bindings, allow_no_policy = FALSE,
              max_steps_ceiling = NULL)
portable_validate(data, allow_no_policy = FALSE)
portable_validate_file(path, allow_no_policy = FALSE)
portable_parse(text)
}
\arguments{
\item{data, text}{One bounded UTF-8 JSON object.}
\item{bindings}{Trusted model, tool, policy, capability, extension and MCP resolvers.}
\item{allow_no_policy}{Independent host permission for explicit no-policy mode.}
\item{max_steps_ceiling}{Optional upper bound on maxSteps.}
\item{path}{Configuration input file path.}
}
\value{
Validation returns structured diagnostics with stage, code, path and message.
Parsing returns an object or raises portable_config_error. The legacy loader
returns options and report and accepts only exact contractVersion 0.3.0.
}
\details{
Parsing is limited to 1048576 input bytes and 64 nesting levels. Duplicate
object keys, malformed UTF-8, trailing data, non-finite values and invalid
schema or semantic fields reject. Integer configuration fields use the
portable range through 2147483647.

The legacy loader preserves its historical optional-binding behavior and does
not implement contract 0.4.0 lifecycle ownership. Use config04_load for exact
0.4.0 assembly, optional-present mismatch rejection, pinned revisions and
owned-resource cleanup. The other portable symbols are shared diagnostic
and validation helpers and constants, not alternative assembly entry points.
}
