\name{config04_load}
\alias{config04_load}
\alias{governed_delegation}
\alias{delegation04_submit}
\alias{delegation04_integer}
\alias{delegation04_require}
\alias{spec_version}
\alias{sdk_version}
\title{Native Execution Contract 0.4.0 Assembly and Governed Delegation}
\description{
PRAXO-CORE (praxo-core, praxocore) Framework Implementation entry points for
strict host-bound configuration and a root-owned single-thread delegation queue.
Governance uses \code{candidate_options}, \code{candidate_runner}, and
\code{candidate_run}.
}
\usage{
spec_version()
sdk_version()
config04_load(data, bindings, allow_no_policy = FALSE,
              max_steps_ceiling = NULL, installed_contract = spec_version())
governed_delegation(root, policy = NULL, max_queue = 64L)
delegation04_submit(manager, parent, request, options, prompt,
                    child_policy = NULL)
}
\arguments{
\item{data}{One bounded UTF-8 JSON object with exact contractVersion 0.4.0.
Duplicate keys, unknown fields and nested non-finite numbers reject.}
\item{bindings}{Trusted host resolvers: model(adapter, name), tool(name, binding),
policy(binding), supports_capability(id), supports_extension(id), and
mcp_server(id, binding). An extension planner plan_extension(id, config)
returns a zero-argument activation function; extension(id, config) is the
compatibility activation seam. Resolver calls perform preflight and must not
open resources. MCP bindings carry matching id, binding and capabilities;
owned bindings additionally provide open() and close(value), including cleanup
when a partially failed open returns no value. Borrowed bindings are host-owned.}
\item{allow_no_policy}{Independent trusted host opt-in for explicit no-policy mode.}
\item{max_steps_ceiling}{Optional trusted upper bound on maxSteps.}
\item{installed_contract}{Exact host contract binding; no automatic downgrade.}
\item{root}{Trusted settings: maxDepth, tools, ceiling, delegable, and explicit
limits named childRuns, modelCalls, toolCalls. Limits are integers from zero
through 2147483647; booleans, omitted limits, fractions and overflow reject.}
\item{policy}{Trusted inherited root policy function.}
\item{max_queue}{Positive bounded queue capacity.}
\item{manager}{A handle returned by governed_delegation.}
\item{parent}{The manager's opaque root handle or an admitted child handle.}
\item{request}{Child id and explicit tools subset. Attempts to inject policy,
depth, maxDepth, limits, ledger or allowNoPolicy reject before effects.}
\item{options}{Governed candidate_options for the real child Agent. Tool identities
are frozen; the child policy can only narrow inherited policy.}
\item{prompt}{Input for the real child Agent.}
\item{child_policy}{Additional trusted child policy, never a replacement.}
}
\value{
Version functions return strings. Configuration returns a handle with run,
release, report, revision and options. The run pins owned leases; release is
idempotent and closes resources only after active runs finish. Options are
informational copies, not mutable authority over an assembled revision.

The manager exposes root, launch, reserve, dispatch, release, call, cancel,
next_task, drain, context, status and snapshot. Admission returns reason and
an opaque handle. The submit entry composes a real Agent runner with inherited
policy, final tool reauthorization and shared accounting. Call manager$drain()
to execute queued tasks. A canceled queued runner is never entered.
}
\details{
Admission check-and-debit is atomic in one R event loop. Concurrent external
requests can feed that coordinator; parallel Agent execution and shared-memory
ledgers across R processes are not supported. Streaming Agent options reject
before admission rather than silently downgrading. Admission and started model/tool
calls are never refunded. Cancellation does not imply remote rollback.

MCP uses the existing caller-supplied transport client, not native persistent
stdio or socket HTTP. Optional absent servers record a skip; present identity
or capability mismatches reject even if optional. Cleanup preserves the primary
failure and uses a one-second cooperative R elapsed-time limit; arbitrary
blocking foreign cleanup cannot be forcibly preempted.

The legacy portable_load accepts only contract 0.3.0. No legacy ungoverned
SubagentManager public symbol is exposed; the synchronous subagent_run helper
seam remains as documented, and governed delegation is available through
governed_delegation and delegation04_submit. The old candidate target constant
stays historical while spec_version and candidate_released_spec_version report
0.4.0.
}
