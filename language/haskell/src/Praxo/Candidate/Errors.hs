module Praxo.Candidate.Errors
    ( Boundary(..)
    , ClassifiedError(..)
    , CandidateFailure(..)
    , EffectCertainty(..)
    , classifyAt
    , classifyAgentError
    , classifyException
    , candidateError
    , projection
    , withEffect
    , attachSecondary
    , secondaryErrors
    , metricLabels
    , metricLabelNames
    , metricLabelAllowed
    , boundaryOperation
    , boundaryFallback
    ) where

import Control.Exception (Exception, SomeException, fromException)

import Praxo.Agent (AgentError(..))
import Praxo.Json (Json(..))

data Boundary
    = RunValidate
    | RunExecute
    | PolicyAuthorize
    | ToolAuthorize
    | ApprovalDecide
    | ModelGenerate
    | ModelStream
    | ModelUnsupported
    | ToolResolve
    | ToolValidate
    | ToolInvoke
    | ToolResult
    | MiddlewareInvoke
    | HookInvoke
    | SinkEmit
    | StreamDeliver
    | RunCleanup
    | ContextPrepare
    | InternalFailure
    deriving (Eq, Show)

data EffectCertainty
    = Committed
    | NoEffect
    | Unknown
    deriving (Eq, Show)

data ClassifiedError = ClassifiedError
    { classifiedCode :: String
    , classifiedCategory :: String
    , classifiedOperation :: String
    , classifiedAgentCause :: Maybe AgentError
    , classifiedExceptionCause :: Maybe SomeException
    , classifiedEffect :: EffectCertainty
    , classifiedSecondary :: [ClassifiedError]
    } deriving (Show)

newtype CandidateFailure = CandidateFailure ClassifiedError

instance Show CandidateFailure where
    show (CandidateFailure classified) = "CandidateFailure " ++ classifiedCode classified

instance Exception CandidateFailure

boundaryOperation :: Boundary -> String
boundaryOperation boundary = case boundary of
    RunValidate -> "run.validate"
    RunExecute -> "run.execute"
    PolicyAuthorize -> "policy.authorize"
    ToolAuthorize -> "tool.authorize"
    ApprovalDecide -> "approval.decide"
    ModelGenerate -> "model.generate"
    ModelStream -> "model.stream"
    ModelUnsupported -> "model.stream"
    ToolResolve -> "tool.resolve"
    ToolValidate -> "tool.validate"
    ToolInvoke -> "tool.invoke"
    ToolResult -> "tool.result"
    MiddlewareInvoke -> "middleware.invoke"
    HookInvoke -> "hook.invoke"
    SinkEmit -> "sink.emit"
    StreamDeliver -> "stream.deliver"
    RunCleanup -> "run.cleanup"
    ContextPrepare -> "context.prepare"
    InternalFailure -> "run.execute"

boundaryFallback :: Boundary -> (String, String)
boundaryFallback boundary = case boundary of
    RunValidate -> ("AGENT_INVALID_OPTIONS", "configuration")
    RunExecute -> ("EXECUTION_INTERNAL", "internal")
    PolicyAuthorize -> ("AGENT_POLICY_FAILED", "governance")
    ToolAuthorize -> ("AGENT_TOOL_NOT_ALLOWED", "governance")
    ApprovalDecide -> ("AGENT_APPROVAL_DENIED", "governance")
    ModelGenerate -> ("AGENT_MODEL_FAILED", "model")
    ModelStream -> ("AGENT_MODEL_FAILED", "model")
    ModelUnsupported -> ("MODEL_OPERATION_UNSUPPORTED", "model")
    ToolResolve -> ("TOOL_NOT_FOUND", "tool")
    ToolValidate -> ("TOOL_ARGUMENTS_INVALID", "tool")
    ToolInvoke -> ("TOOL_INVOCATION_FAILED", "tool")
    ToolResult -> ("TOOL_RESULT", "tool")
    MiddlewareInvoke -> ("MIDDLEWARE_FAILED", "internal")
    HookInvoke -> ("HOOK_FAILED", "internal")
    SinkEmit -> ("SINK_DELIVERY_FAILED", "transport")
    StreamDeliver -> ("STREAM_DELIVERY_FAILED", "transport")
    RunCleanup -> ("EXECUTION_CLEANUP_FAILED", "lifecycle")
    ContextPrepare -> ("AGENT_CONTEXT_BUDGET", "resource")
    InternalFailure -> ("EXECUTION_INTERNAL", "internal")

knownCodes :: [(String, (String, Maybe String))]
knownCodes =
    [ ("AGENT_MODEL_REQUIRED", ("configuration", Just "run.validate"))
    , ("AGENT_POLICY_REQUIRED", ("configuration", Just "run.validate"))
    , ("AGENT_TOOL_SCOPE_REQUIRED", ("configuration", Just "run.validate"))
    , ("AGENT_INVALID_OPTIONS", ("configuration", Just "run.validate"))
    , ("AGENT_POLICY_DENIED", ("governance", Just "policy.authorize"))
    , ("AGENT_TOOL_NOT_ALLOWED", ("governance", Just "tool.authorize"))
    , ("AGENT_TOOL_NOT_SELECTED", ("governance", Just "tool.authorize"))
    , ("AGENT_INTERRUPT_UNHANDLED", ("configuration", Just "approval.decide"))
    , ("AGENT_INTERRUPT_DECISION_INVALID", ("governance", Just "approval.decide"))
    , ("TOOL_NOT_FOUND", ("tool", Just "tool.resolve"))
    , ("TOOL_RESULT", ("tool", Just "tool.result"))
    , ("AGENT_MAX_STEPS", ("resource", Just "run.execute"))
    , ("AGENT_MAX_TOKENS", ("resource", Just "run.execute"))
    , ("AGENT_CONTEXT_BUDGET", ("resource", Just "context.prepare"))
    , ("AGENT_TOOL_CALL_LIMIT", ("resource", Just "tool.invoke"))
    , ("AGENT_SUBAGENT_UPDATE_UNSUPPORTED", ("lifecycle", Just "subagent.update"))
    , ("AGENT_RUBRIC_FAILED", ("governance", Just "evaluation.grade"))
    , ("CHECKPOINT_TYPE_NOT_ALLOWED", ("governance", Just "checkpoint.decode"))
    , ("HTTP_BODY_TOO_LARGE", ("resource", Just "http.read"))
    , ("PLUGIN_NOT_ACTIVE", ("lifecycle", Just "plugin.transition"))
    , ("PLUGIN_INVALID_TRANSITION", ("lifecycle", Just "plugin.transition"))
    , ("PLUGIN_DRAIN_TIMEOUT", ("lifecycle", Just "plugin.drain"))
    , ("PLUGIN_DRAIN_CANCELED", ("lifecycle", Just "plugin.drain"))
    , ("PLUGIN_INFLIGHT_UNDERFLOW", ("internal", Just "plugin.release"))
    , ("AGENT_ABORTED", ("lifecycle", Just "run.execute"))
    , ("AGENT_MIDDLEWARE", ("internal", Just "middleware.invoke"))
    , ("AGENT_STREAM", ("lifecycle", Nothing))
    , ("AGENT_OFFLOAD", ("internal", Just "tool.result"))
    , ("PRAXO_ERROR", ("internal", Just "run.execute"))
    , ("CHECKPOINT_ERROR", ("lifecycle", Just "checkpoint.store"))
    , ("PLUGIN_INVALID_MANIFEST", ("configuration", Just "plugin.validate"))
    , ("MCP_ERROR", ("transport", Just "mcp.call"))
    , ("MCP_PROTOCOL", ("transport", Just "mcp.call"))
    , ("MCP_TRANSPORT", ("transport", Just "mcp.call"))
    , ("MCP_HANDSHAKE", ("transport", Just "mcp.call"))
    , ("MCP_PAGINATION", ("transport", Just "mcp.call"))
    , ("MCP_DUPLICATE_TOOL", ("configuration", Just "mcp.call"))
    , ("MCP_TOOL_ERROR", ("tool", Just "mcp.call"))
    , ("MCP_RPC", ("transport", Just "mcp.call"))
    , ("MCP_TIMEOUT", ("transport", Just "mcp.call"))
    , ("MCP_CLOSED", ("lifecycle", Just "mcp.call"))
    , ("MCP_CANCELLED", ("lifecycle", Just "mcp.call"))
    , ("AGENT_POLICY_FAILED", ("governance", Just "policy.authorize"))
    , ("AGENT_MODEL_FAILED", ("model", Nothing))
    , ("TOOL_ARGUMENTS_INVALID", ("tool", Just "tool.validate"))
    , ("TOOL_INVOCATION_FAILED", ("tool", Just "tool.invoke"))
    , ("AGENT_DEADLINE_EXCEEDED", ("lifecycle", Nothing))
    , ("MIDDLEWARE_FAILED", ("internal", Just "middleware.invoke"))
    , ("HOOK_FAILED", ("internal", Just "hook.invoke"))
    , ("SINK_DELIVERY_FAILED", ("transport", Just "sink.emit"))
    , ("STREAM_DELIVERY_FAILED", ("transport", Just "stream.deliver"))
    , ("EXECUTION_CLEANUP_FAILED", ("lifecycle", Just "run.cleanup"))
    , ("EXECUTION_INTERNAL", ("internal", Just "run.execute"))
    , ("AGENT_MODEL_CALL_LIMIT", ("resource", Nothing))
    , ("AGENT_STRUCTURED_OUTPUT", ("model", Nothing))
    , ("AGENT_CANCELLED", ("lifecycle", Nothing))
    , ("POLICY_ERROR", ("governance", Nothing))
    , ("AGENT_APPROVAL_DENIED", ("governance", Nothing))
    , ("MODEL_CONFIG", ("configuration", Just "run.validate"))
    , ("MODEL_HTTP", ("transport", Nothing))
    , ("MODEL_RESPONSE", ("model", Nothing))
    , ("MODEL_STREAM", ("model", Just "model.stream"))
    , ("MODEL_OPERATION_UNSUPPORTED", ("model", Nothing))
    ]

multiOperations :: [(String, [String])]
multiOperations =
    [ ("AGENT_APPROVAL_DENIED", ["approval.decide", "tool.authorize"])
    , ("POLICY_ERROR", ["policy.authorize", "run.validate"])
    , ("AGENT_CANCELLED", ["run.execute", "model.generate", "model.stream", "tool.invoke"])
    , ("AGENT_DEADLINE_EXCEEDED", ["run.execute", "model.generate", "model.stream", "tool.invoke"])
    , ("AGENT_STREAM", ["model.stream", "stream.deliver"])
    , ("AGENT_MODEL_CALL_LIMIT", ["model.generate", "model.stream"])
    , ("AGENT_STRUCTURED_OUTPUT", ["model.generate", "model.stream", "middleware.invoke"])
    , ("MODEL_HTTP", ["model.generate", "model.stream"])
    , ("MODEL_RESPONSE", ["model.generate", "model.stream"])
    , ("MODEL_OPERATION_UNSUPPORTED", ["model.generate", "model.stream"])
    , ("AGENT_MODEL_FAILED", ["model.generate", "model.stream"])
    ]

candidateError :: String -> String -> String -> ClassifiedError
candidateError code category operation =
    ClassifiedError code category operation Nothing Nothing Unknown []

classifyAt :: Boundary -> Maybe AgentError -> Maybe SomeException -> ClassifiedError
classifyAt boundary agentCause exceptionCause =
    case exceptionCause >>= fromException of
        Just (CandidateFailure preserved) -> preserved
        _ -> case agentCause of
            Just agent -> case lookup (errorCode agent) knownCodes of
                Just (category, Just owner) ->
                    ClassifiedError (errorCode agent) category owner (Just agent) exceptionCause Unknown []
                Just (category, Nothing) ->
                    case lookup (errorCode agent) multiOperations of
                        Just operations | boundaryOperation boundary `elem` operations ->
                            ClassifiedError (errorCode agent) category (boundaryOperation boundary) (Just agent) exceptionCause Unknown []
                        _ -> fallback boundary (Just agent) exceptionCause
                Nothing -> fallback boundary (Just agent) exceptionCause
            Nothing -> fallback boundary Nothing exceptionCause

classifyAgentError :: Boundary -> AgentError -> ClassifiedError
classifyAgentError boundary agent = classifyAt boundary (Just agent) Nothing

classifyException :: Boundary -> SomeException -> ClassifiedError
classifyException boundary exception = classifyAt boundary Nothing (Just exception)

fallback :: Boundary -> Maybe AgentError -> Maybe SomeException -> ClassifiedError
fallback boundary agentCause exceptionCause =
    let (code, category) = boundaryFallback boundary
    in ClassifiedError code category (boundaryOperation boundary) agentCause exceptionCause Unknown []

withEffect :: EffectCertainty -> ClassifiedError -> ClassifiedError
withEffect effect classified = classified { classifiedEffect = effect }

attachSecondary :: ClassifiedError -> ClassifiedError -> ClassifiedError
attachSecondary primary secondary
    | sameClassifiedError primary secondary = primary
    | any (sameClassifiedError secondary) (classifiedSecondary primary) = primary
    | otherwise = primary { classifiedSecondary = classifiedSecondary primary ++ [secondary] }

secondaryErrors :: ClassifiedError -> [ClassifiedError]
secondaryErrors = classifiedSecondary

sameClassifiedError :: ClassifiedError -> ClassifiedError -> Bool
sameClassifiedError left right =
    classifiedCode left == classifiedCode right
        && classifiedCategory left == classifiedCategory right
        && classifiedOperation left == classifiedOperation right
        && classifiedAgentCause left == classifiedAgentCause right
        && fmap show (classifiedExceptionCause left) == fmap show (classifiedExceptionCause right)

metricLabels :: ClassifiedError -> [(String, String)]
metricLabels classified =
    [ ("code", classifiedCode classified)
    , ("category", classifiedCategory classified)
    , ("operation", classifiedOperation classified)
    ]

metricLabelNames :: [String]
metricLabelNames = ["code", "category", "operation"]

metricLabelAllowed :: String -> Bool
metricLabelAllowed name = name `elem` metricLabelNames

projection :: ClassifiedError -> Json
projection classified = JObject
    [ ("code", JString (classifiedCode classified))
    , ("category", JString (classifiedCategory classified))
    , ("operation", JString (classifiedOperation classified))
    ]
