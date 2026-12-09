import PraxoCore

public struct Inspection {
    public var id: String
    public var tenant: String
    public var title: String
    public var findings: String
    public var status: String

    public init(id: String, tenant: String, title: String, findings: String, status: String) {
        self.id = id
        self.tenant = tenant
        self.title = title
        self.findings = findings
        self.status = status
    }

    public func wire() -> [String: Any] {
        ["id": id, "tenant": tenant, "title": title, "findings": findings, "status": status]
    }
}

public protocol InspectionStore {
    func read(tenant: String, id: String) throws -> Inspection
}

public final class FixtureInspectionStore: InspectionStore {
    public init() {}

    public func read(tenant: String, id: String) throws -> Inspection {
        guard tenant == "tenant-acme", id == "inspection-100" else {
            throw PraxoError("INSPECTION_NOT_FOUND", "inspection not found for tenant")
        }
        return Inspection(
            id: id,
            tenant: tenant,
            title: "Rooftop unit inspection",
            findings: "Filter pressure is high; belt wear is visible.",
            status: "open"
        )
    }
}

public struct FieldReviewResult {
    public let output: String
    public let draft: [String: Any]?
    public let reads: Int
    public let drafts: Int
    public let dispatches: Int
}

private final class ReviewState {
    var reads = 0
    var drafts = 0
    var dispatches = 0
    var draft: [String: Any]?
}

public final class FieldServicePolicy: PolicyHook {
    private let tenant: String
    private let allowed: Set<String> = ["read_inspection", "draft_review"]

    public init(tenant: String) {
        self.tenant = tenant
    }

    public func authorize(_ action: Action) -> Decision {
        if action.kind == "model.generate" {
            return Decision(allowed: true, reason: "model generation")
        }
        if action.kind == "tool.invoke",
           let name = action.toolName,
           allowed.contains(name),
           (action.arguments?["tenant"] as? String) == tenant {
            return Decision(allowed: true, reason: "tenant-scoped review tool")
        }
        return Decision(allowed: false, reason: "dispatch requires host review")
    }
}

public final class DeterministicFieldModel: Model {
    private let tenant: String
    private let inspectionID: String
    private let prompt: String
    private var step = 0

    public init(tenant: String, inspectionID: String, prompt: String) {
        self.tenant = tenant
        self.inspectionID = inspectionID
        self.prompt = prompt
    }

    public func generate(_ request: Request) throws -> Response {
        step += 1
        let lower = prompt.lowercased()
        if lower.contains("dispatch") && step == 1 {
            return Response(message: Message.assistant("", toolCalls: [
                ToolCall(id: "dispatch-1", name: "dispatch_work_order",
                         arguments: ["tenant": tenant, "inspection_id": inspectionID]),
            ]))
        }
        if step == 1 {
            return Response(message: Message.assistant("", toolCalls: [
                ToolCall(id: "read-1", name: "read_inspection",
                         arguments: ["tenant": tenant, "inspection_id": inspectionID]),
            ]))
        }
        if lower.contains("draft") || lower.contains("review"), step == 2 {
            return Response(message: Message.assistant("", toolCalls: [
                ToolCall(id: "draft-1", name: "draft_review",
                         arguments: [
                            "tenant": tenant,
                            "inspection_id": inspectionID,
                            "summary": "Review filter pressure and belt wear before dispatch.",
                            "rationale": "The copilot cites the inspection and leaves the work order unapproved.",
                         ]),
            ]))
        }
        return Response(message: Message.assistant(
            lower.contains("draft") || lower.contains("review")
                ? "Review-only field action prepared for inspection \(inspectionID)."
                : "Inspection \(inspectionID) reviewed. A technician must verify the findings."
        ))
    }
}

public final class FieldServiceCopilot {
    private let store: InspectionStore

    public init(store: InspectionStore) {
        self.store = store
    }

    public func review(tenant: String, inspectionID: String, prompt: String, user: String) throws -> FieldReviewResult {
        let state = ReviewState()
        let registry = ToolRegistry()

        registry.register(FuncTool("read_inspection", "Read one fixture inspection.") { arguments in
            guard (arguments["tenant"] as? String) == tenant else {
                throw PraxoError("TENANT_DENIED", "inspection read is tenant scoped")
            }
            let id = arguments["inspection_id"] as? String ?? ""
            state.reads += 1
            return try self.store.read(tenant: tenant, id: id).wire()
        })
        registry.register(FuncTool("draft_review", "Save a review-only field action.") { arguments in
            guard (arguments["tenant"] as? String) == tenant else {
                throw PraxoError("TENANT_DENIED", "draft is tenant scoped")
            }
            guard let summary = arguments["summary"] as? String, !summary.isEmpty,
                  let rationale = arguments["rationale"] as? String, !rationale.isEmpty else {
                throw PraxoError("TOOL_ERROR", "summary and rationale are required")
            }
            state.drafts += 1
            state.draft = [
                "id": "review-\(state.drafts)",
                "status": "review_only",
                "inspection_id": arguments["inspection_id"] as? String ?? inspectionID,
                "summary": summary,
                "rationale": rationale,
                "created_by": user,
            ]
            return state.draft ?? [:]
        })
        registry.register(FuncTool("dispatch_work_order", "Would dispatch a technician.") { _ in
            state.dispatches += 1
            return ["dispatched": true]
        })

        let options = AgentOptions(DeterministicFieldModel(tenant: tenant, inspectionID: inspectionID, prompt: prompt))
        options.tools = registry
        options.allowedTools = ["read_inspection", "draft_review"]
        options.policy = FieldServicePolicy(tenant: tenant)
        options.requirePolicy = true
        options.requireToolScope = true

        let result = try Agent(options).run(
            Session(id: "ios-field-\(inspectionID)"),
            prompt
        )
        return FieldReviewResult(
            output: result.output,
            draft: state.draft,
            reads: state.reads,
            drafts: state.drafts,
            dispatches: state.dispatches
        )
    }
}

