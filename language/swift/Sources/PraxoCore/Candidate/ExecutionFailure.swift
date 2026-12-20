import Foundation

public struct ExecutionFailure: Error {
    public let code: String
    public let category: String
    public let operation: String
    public let cause: Error?
    let secondaryBox: SecondaryErrorBox

    public init(code: String, category: String, operation: String, cause: Error? = nil) {
        self.code = code
        self.category = category
        self.operation = operation
        self.cause = cause
        self.secondaryBox = SecondaryErrorBox()
    }

    public var secondaryErrors: [Error] { secondaryBox.errors }

    @discardableResult
    public func addSecondary(_ error: Error) -> ExecutionFailure {
        if !sameErrorInstance(self, error) {
            secondaryBox.add(error)
        }
        return self
    }

    @discardableResult
    public func attachSecondary(_ error: Error) -> ExecutionFailure {
        addSecondary(error)
    }

    public var projection: [String: Any] {
        ["code": code, "category": category, "operation": operation]
    }

    public func outcome(effectVerified: Bool = false, preEffectVerified: Bool = false,
                        retrySafe: Bool = false, state: ExecutionState = .failed) throws -> ExecutionOutcome {
        let evidence = try EffectEvidence(
            effectVerified: effectVerified,
            preEffectVerified: preEffectVerified,
            retrySafe: retrySafe
        )
        return try ExecutionOutcome.fromFailure(self, evidence, state: state)
    }

    public func metricLabels() -> [String: String] {
        ExecutionMetricLabels.fromFailure(self)
    }
}

public enum ExecutionErrorClassifier {
    private static let known: [String: (category: String, operation: String?)] = [
        "AGENT_MODEL_REQUIRED": ("configuration", "run.validate"),
        "AGENT_POLICY_REQUIRED": ("configuration", "run.validate"),
        "AGENT_TOOL_SCOPE_REQUIRED": ("configuration", "run.validate"),
        "AGENT_INVALID_OPTIONS": ("configuration", "run.validate"),
        "AGENT_POLICY_DENIED": ("governance", "policy.authorize"),
        "AGENT_TOOL_NOT_ALLOWED": ("governance", "tool.authorize"),
        "AGENT_TOOL_NOT_SELECTED": ("governance", "tool.authorize"),
        "AGENT_INTERRUPT_UNHANDLED": ("configuration", "approval.decide"),
        "AGENT_INTERRUPT_DECISION_INVALID": ("governance", "approval.decide"),
        "AGENT_APPROVAL_DENIED": ("governance", nil),
        "TOOL_NOT_FOUND": ("tool", "tool.resolve"),
        "TOOL_RESULT": ("tool", "tool.result"),
        "AGENT_MAX_STEPS": ("resource", "run.execute"),
        "AGENT_MAX_TOKENS": ("resource", "run.execute"),
        "AGENT_CONTEXT_BUDGET": ("resource", "context.prepare"),
        "AGENT_TOOL_CALL_LIMIT": ("resource", "tool.invoke"),
        "AGENT_MODEL_CALL_LIMIT": ("resource", nil),
        "AGENT_SUBAGENT_UPDATE_UNSUPPORTED": ("lifecycle", "subagent.update"),
        "AGENT_RUBRIC_FAILED": ("governance", "evaluation.grade"),
        "CHECKPOINT_TYPE_NOT_ALLOWED": ("governance", "checkpoint.decode"),
        "HTTP_BODY_TOO_LARGE": ("resource", "http.read"),
        "PLUGIN_NOT_ACTIVE": ("lifecycle", "plugin.transition"),
        "PLUGIN_INVALID_TRANSITION": ("lifecycle", "plugin.transition"),
        "PLUGIN_DRAIN_TIMEOUT": ("lifecycle", "plugin.drain"),
        "PLUGIN_DRAIN_CANCELED": ("lifecycle", "plugin.drain"),
        "PLUGIN_INFLIGHT_UNDERFLOW": ("internal", "plugin.release"),
        "AGENT_ABORTED": ("lifecycle", "run.execute"),
        "AGENT_MIDDLEWARE": ("internal", "middleware.invoke"),
        "AGENT_STREAM": ("lifecycle", nil),
        "AGENT_OFFLOAD": ("internal", "tool.result"),
        "PRAXO_ERROR": ("internal", "run.execute"),
        "CHECKPOINT_ERROR": ("lifecycle", "checkpoint.store"),
        "PLUGIN_INVALID_MANIFEST": ("configuration", "plugin.validate"),
        "MCP_ERROR": ("transport", "mcp.call"),
        "MCP_PROTOCOL": ("transport", "mcp.call"),
        "MCP_TRANSPORT": ("transport", "mcp.call"),
        "MCP_HANDSHAKE": ("transport", "mcp.call"),
        "MCP_PAGINATION": ("transport", "mcp.call"),
        "MCP_DUPLICATE_TOOL": ("configuration", "mcp.call"),
        "MCP_TOOL_ERROR": ("tool", "mcp.call"),
        "MCP_RPC": ("transport", "mcp.call"),
        "MCP_TIMEOUT": ("transport", "mcp.call"),
        "MCP_CLOSED": ("lifecycle", "mcp.call"),
        "MCP_CANCELLED": ("lifecycle", "mcp.call"),
        "AGENT_POLICY_FAILED": ("governance", "policy.authorize"),
        "AGENT_MODEL_FAILED": ("model", nil),
        "TOOL_ARGUMENTS_INVALID": ("tool", "tool.validate"),
        "TOOL_INVOCATION_FAILED": ("tool", "tool.invoke"),
        "AGENT_DEADLINE_EXCEEDED": ("lifecycle", nil),
        "MIDDLEWARE_FAILED": ("internal", "middleware.invoke"),
        "HOOK_FAILED": ("internal", "hook.invoke"),
        "SINK_DELIVERY_FAILED": ("transport", "sink.emit"),
        "STREAM_DELIVERY_FAILED": ("transport", "stream.deliver"),
        "EXECUTION_CLEANUP_FAILED": ("lifecycle", "run.cleanup"),
        "EXECUTION_INTERNAL": ("internal", "run.execute"),
        "AGENT_STRUCTURED_OUTPUT": ("model", nil),
        "AGENT_CANCELLED": ("lifecycle", nil),
        "POLICY_ERROR": ("governance", nil),
        "MODEL_CONFIG": ("configuration", "run.validate"),
        "MODEL_HTTP": ("transport", nil),
        "MODEL_RESPONSE": ("model", nil),
        "MODEL_STREAM": ("model", "model.stream"),
        "MODEL_OPERATION_UNSUPPORTED": ("model", nil)
    ]

    private static let multi: [String: [String]] = [
        "AGENT_APPROVAL_DENIED": ["approval.decide", "tool.authorize"],
        "POLICY_ERROR": ["policy.authorize", "run.validate"],
        "AGENT_CANCELLED": ["run.execute", "model.generate", "model.stream", "tool.invoke"],
        "AGENT_DEADLINE_EXCEEDED": ["run.execute", "model.generate", "model.stream", "tool.invoke"],
        "AGENT_STREAM": ["model.stream", "stream.deliver"],
        "AGENT_MODEL_CALL_LIMIT": ["model.generate", "model.stream"],
        "AGENT_STRUCTURED_OUTPUT": ["model.generate", "model.stream", "middleware.invoke"],
        "MODEL_HTTP": ["model.generate", "model.stream"],
        "MODEL_RESPONSE": ["model.generate", "model.stream"],
        "MODEL_OPERATION_UNSUPPORTED": ["model.generate", "model.stream"],
        "AGENT_MODEL_FAILED": ["model.generate", "model.stream"]
    ]

    private static let fallback: [String: (code: String, category: String)] = [
        "run.validate": ("AGENT_INVALID_OPTIONS", "configuration"),
        "policy.authorize": ("AGENT_POLICY_FAILED", "governance"),
        "model.generate": ("AGENT_MODEL_FAILED", "model"),
        "model.stream": ("AGENT_MODEL_FAILED", "model"),
        "tool.resolve": ("TOOL_NOT_FOUND", "tool"),
        "tool.invoke": ("TOOL_INVOCATION_FAILED", "tool"),
        "tool.result": ("TOOL_RESULT", "tool"),
        "middleware.invoke": ("MIDDLEWARE_FAILED", "internal"),
        "hook.invoke": ("HOOK_FAILED", "internal"),
        "sink.emit": ("SINK_DELIVERY_FAILED", "transport"),
        "stream.deliver": ("STREAM_DELIVERY_FAILED", "transport")
    ]

    public static func classify(_ error: Error, operation: String) -> ExecutionFailure {
        if let failure = error as? ExecutionFailure {
            return failure
        }
        if let praxo = error as? PraxoError, let entry = known[praxo.code] {
            if let owner = entry.operation {
                return ExecutionFailure(code: praxo.code, category: entry.category,
                                        operation: owner, cause: error)
            }
            if let operations = multi[praxo.code], operations.contains(operation) {
                return ExecutionFailure(code: praxo.code, category: entry.category,
                                        operation: operation, cause: error)
            }
        }
        if let entry = fallback[operation] {
            return ExecutionFailure(code: entry.code, category: entry.category,
                                    operation: operation, cause: error)
        }
        return ExecutionFailure(code: "EXECUTION_INTERNAL", category: "internal",
                                operation: "run.execute", cause: error)
    }

    public static func call<T>(_ operation: String, _ body: () throws -> T) throws -> T {
        do {
            return try body()
        } catch {
            if let failure = error as? ExecutionFailure {
                throw failure
            }
            throw classify(error, operation: operation)
        }
    }

    public static func project(_ error: Error) -> [String: Any] {
        if let failure = error as? ExecutionFailure {
            return failure.projection
        }
        if let praxo = error as? PraxoError, let entry = known[praxo.code],
           let operation = entry.operation {
            return ["code": praxo.code, "category": entry.category, "operation": operation]
        }
        return ["code": "EXECUTION_INTERNAL", "category": "internal", "operation": "run.execute"]
    }
}
