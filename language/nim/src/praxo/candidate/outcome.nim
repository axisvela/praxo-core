import ./errors

const
  EXECUTION_STATES* = ["succeeded", "failed", "cancelled"]
  EFFECT_CERTAINTIES* = ["committed", "no-effect", "unknown"]
  METRIC_FIELDS* = ["code", "category", "operation"]

type
  ExecutionOutcome* = object
    state*: string
    reason*: string
    effectCertainty*: string
    retryAuthorized*: bool

proc newExecutionOutcome*(state: string = "failed", reason: string = "",
                          effectCertainty: string = "unknown",
                          effectVerified: bool = false,
                          retrySafe: bool = false): ExecutionOutcome =
  if state notin EXECUTION_STATES:
    raise newException(ValueError, "invalid execution state: " & state)
  if effectCertainty notin EFFECT_CERTAINTIES:
    raise newException(ValueError, "invalid effect certainty: " & effectCertainty)
  let retry = effectVerified and retrySafe and effectCertainty != "unknown"
  return ExecutionOutcome(
    state: state,
    reason: reason,
    effectCertainty: effectCertainty,
    retryAuthorized: retry
  )

proc outcome*(error: CandidateError, state: string = "failed", reason: string = "",
              effectCertainty: string = "unknown",
              effectVerified: bool = false,
              retrySafe: bool = false): ExecutionOutcome =
  let why = if reason.len > 0: reason else: error.code
  return newExecutionOutcome(state, why, effectCertainty,
                             effectVerified, retrySafe)

proc metricLabels*(code, category, operation: string,
                   extra: seq[(string, string)] = @[]): seq[(string, string)] =
  for entry in extra:
    if entry[0] notin METRIC_FIELDS:
      raise newException(ValueError, "invalid metric label: " & entry[0])
  var labels: seq[(string, string)] = @[
    ("code", code),
    ("category", category),
    ("operation", operation),
  ]
  for entry in extra:
    for index in 0 ..< labels.len:
      if labels[index][0] == entry[0]:
        labels[index] = (entry[0], entry[1])
  return labels

proc metricLabels*(error: CandidateError,
                   extra: seq[(string, string)] = @[]): seq[(string, string)] =
  return metricLabels(error.code, error.category, error.operation, extra)
