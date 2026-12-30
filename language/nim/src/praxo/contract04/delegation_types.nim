import std/[json, locks, tables, typedthreads]

import ../agent
import ../errors
import ../hitl
import ../models

type
  DelegationPolicy04* = Policy

  NodeData04* = object
    parentIndex*: int
    depth*: int
    tools*: seq[string]
    delegable*: seq[string]
    denied*: seq[string]
    policies*: seq[Policy]
    policyError*: bool
    cancelled*: bool

  ReservationEntry04* = object
    serial*: int
    nodeIndex*: int
    unit*: string
    tool*: string
    arguments*: JsonNode
    active*: bool

  TaskParams04* = ref object
    model*: Model
    session*: Session
    prompt*: string
    policy*: Policy
    onInterruptDecision*: InterruptHandler
    interruptOn*: seq[string]

  TaskData04* = object
    nodeIndex*: int
    params*: TaskParams04
    state*: string
    done*: bool
    errorCode*: string
    errorMsg*: string
    output*: string

  DelegationManagerData04* = object
    lock*: Lock
    workCond*: Cond
    ownerId*: uint64
    maxDepth*: int
    limits*: Table[string, int]
    consumed*: Table[string, int]
    nodeDatas*: seq[NodeData04]
    nodeHandles*: seq[DelegationNode04]
    reservations*: seq[ReservationEntry04]
    usedReservations*: Table[string, bool]
    identities*: Table[string, bool]
    tasks*: seq[TaskData04]
    queue*: seq[int]
    queueHead*: int
    activeRunning*: int
    registryTools*: Table[string, Tool]
    effects*: int
    sequence*: int
    nextSerial*: int
    nextOwnerSeed*: uint64
    workers*: int
    queueCapacity*: int
    threads*: array[64, Thread[pointer]]
    startedWorkers*: bool
    workerCount*: int
    workersJoined*: bool
    paused*: bool
    closed*: bool

  DelegationNode04* = ref object
    ownerId*: uint64
    index*: int

  DelegationReservation04* = ref object
    ownerId*: uint64
    serial*: int

  DelegationTask04* = ref object
    ownerId*: uint64
    index*: int

  DelegationManager04* = ref DelegationManagerData04

  AdmissionResult04* = object
    outcome*: string
    node*: DelegationNode04

  ReservationResult04* = object
    outcome*: string
    reservation*: DelegationReservation04

  DelegateOptions04* = object
    tools*: seq[string]
    policy*: Policy
    onInterruptDecision*: InterruptHandler
    interruptOn*: seq[string]
    request*: JsonNode

const
  TaskQueued04* = "queued"
  TaskRunning04* = "running"
  TaskCompleted04* = "completed"
  TaskFailed04* = "failed"
  TaskCancelled04* = "cancelled"

proc rejectOutcome04*(outcome, unit: string) {.noreturn.} =
  let code =
    case outcome
    of "scope-denied":
      if unit == "childRuns": "AGENT_INVALID_OPTIONS" else: "AGENT_TOOL_NOT_ALLOWED"
    of "policy-denied": "AGENT_POLICY_DENIED"
    of "policy-error": "POLICY_ERROR"
    of "cancelled": "AGENT_CANCELLED"
    of "budget-denied":
      case unit
      of "modelCalls": "AGENT_MODEL_CALL_LIMIT"
      of "toolCalls": "AGENT_TOOL_CALL_LIMIT"
      else: "AGENT_INVALID_OPTIONS"
    else:
      "AGENT_INVALID_OPTIONS"
  raisePraxo(code, "governed delegation " & outcome)
