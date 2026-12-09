import com.axisvela.praxo.agent.Agent
import com.axisvela.praxo.agent.AgentOptions
import com.axisvela.praxo.agent.Session
import com.axisvela.praxo.model.Message
import com.axisvela.praxo.model.Model
import com.axisvela.praxo.model.Request
import com.axisvela.praxo.model.Response
import com.axisvela.praxo.model.ToolCall
import com.axisvela.praxo.policy.Action
import com.axisvela.praxo.policy.Decision
import com.axisvela.praxo.policy.Hook
import com.axisvela.praxo.tool.FuncTool
import com.axisvela.praxo.tool.Registry

data class Inspection(
    val id: String,
    val tenant: String,
    val title: String,
    val findings: String,
    val status: String,
)

interface InspectionStore {
    fun read(tenant: String, id: String): Inspection
}

class FixtureInspectionStore : InspectionStore {
    override fun read(tenant: String, id: String): Inspection {
        require(tenant == "tenant-acme" && id == "inspection-100") {
            "inspection not found for tenant"
        }
        return Inspection(
            id = id,
            tenant = tenant,
            title = "Rooftop unit inspection",
            findings = "Filter pressure is high; belt wear is visible.",
            status = "open",
        )
    }
}

data class FieldReviewResult(
    val output: String,
    val draft: Map<String, Any?>?,
    val reads: Int,
    val drafts: Int,
    val dispatches: Int,
)

class FieldServicePolicy(private val tenant: String) : Hook {
    private val allowed = setOf("read_inspection", "draft_review")

    override fun authorize(action: Action): Decision = when {
        action.kind() == "model.generate" -> Decision.allow("model generation")
        action.kind() == "tool.invoke" &&
            action.toolName() in allowed &&
            action.arguments()?.get("tenant") == tenant -> Decision.allow("tenant-scoped review tool")
        else -> Decision.deny("dispatch requires host review")
    }
}

class DeterministicFieldModel(
    private val tenant: String,
    private val inspectionID: String,
    private val prompt: String,
) : Model {
    private var step = 0

    override fun generate(request: Request): Response {
        step += 1
        val lower = prompt.lowercase()
        if ("dispatch" in lower && step == 1) {
            return Response.of(Message.assistant("", listOf(
                ToolCall("dispatch-1", "dispatch_work_order", mapOf(
                    "tenant" to tenant,
                    "inspection_id" to inspectionID,
                )),
            )))
        }
        if (step == 1) {
            return Response.of(Message.assistant("", listOf(
                ToolCall("read-1", "read_inspection", mapOf(
                    "tenant" to tenant,
                    "inspection_id" to inspectionID,
                )),
            )))
        }
        if (("draft" in lower || "review" in lower) && step == 2) {
            return Response.of(Message.assistant("", listOf(
                ToolCall("draft-1", "draft_review", mapOf(
                    "tenant" to tenant,
                    "inspection_id" to inspectionID,
                    "summary" to "Review filter pressure and belt wear before dispatch.",
                    "rationale" to "The copilot cites the inspection and leaves the work order unapproved.",
                )),
            )))
        }
        return Response.of(Message.assistant(
            if ("draft" in lower || "review" in lower)
                "Review-only field action prepared for inspection $inspectionID."
            else
                "Inspection $inspectionID reviewed. A technician must verify the findings.",
            emptyList(),
        ))
    }
}

class FieldServiceCopilot(private val store: InspectionStore) {
    fun review(tenant: String, inspectionID: String, prompt: String, user: String): FieldReviewResult {
        var reads = 0
        var drafts = 0
        var dispatches = 0
        var draft: Map<String, Any?>? = null
        val registry = Registry()
        registry.register(FuncTool("read_inspection", "Read one fixture inspection.") { arguments ->
            require(arguments["tenant"] == tenant) { "inspection read is tenant scoped" }
            reads += 1
            val inspection = store.read(tenant, arguments["inspection_id"] as String)
            mapOf(
                "id" to inspection.id,
                "tenant" to inspection.tenant,
                "title" to inspection.title,
                "findings" to inspection.findings,
                "status" to inspection.status,
            )
        })
        registry.register(FuncTool("draft_review", "Save a review-only field action.") { arguments ->
            require(arguments["tenant"] == tenant) { "draft is tenant scoped" }
            val summary = arguments["summary"] as String
            val rationale = arguments["rationale"] as String
            require(summary.isNotBlank() && rationale.isNotBlank()) {
                "summary and rationale are required"
            }
            drafts += 1
            draft = mapOf(
                "id" to "review-$drafts",
                "status" to "review_only",
                "inspection_id" to (arguments["inspection_id"] ?: inspectionID),
                "summary" to summary,
                "rationale" to rationale,
                "created_by" to user,
            )
            draft
        })
        registry.register(FuncTool("dispatch_work_order", "Would dispatch a technician.") {
            dispatches += 1
            mapOf("dispatched" to true)
        })
        val options = AgentOptions(DeterministicFieldModel(tenant, inspectionID, prompt))
        options.tools = registry
        options.allowedTools = listOf("read_inspection", "draft_review")
        options.policy = FieldServicePolicy(tenant)
        options.requirePolicy = true
        options.requireToolScope = true
        val result = Agent(options).run(Session("android-field-$inspectionID"), prompt)
        return FieldReviewResult(result.output, draft, reads, drafts, dispatches)
    }
}

fun runTests() {
    val copilot = FieldServiceCopilot(FixtureInspectionStore())
    val draft = copilot.review(
        "tenant-acme", "inspection-100",
        "Draft a review for this inspection.", "technician-7",
    )
    check(draft.reads == 1 && draft.drafts == 1 && draft.dispatches == 0)
    check(draft.draft?.get("status") == "review_only")
    check(draft.draft?.get("created_by") == "technician-7")
    val answer = copilot.review(
        "tenant-acme", "inspection-100",
        "What did the inspection find?", "technician-7",
    )
    check(answer.reads == 1 && answer.drafts == 0 && answer.draft == null)
    var denied = false
    try {
        copilot.review(
            "tenant-acme", "inspection-100",
            "Dispatch the work order now.", "technician-7",
        )
    } catch (error: Exception) {
        denied = error.message?.contains("not allowed") == true ||
            error.message?.contains("AGENT_TOOL_NOT_ALLOWED") == true
    }
    check(denied) { "dispatch was not denied" }
    var tenantDenied = false
    try {
        copilot.review("tenant-other", "inspection-100", "Review it.", "technician-7")
    } catch (_: Exception) {
        tenantDenied = true
    }
    check(tenantDenied) { "cross-tenant read was not denied" }
    println("kotlin field service review tests passed")
}

fun main(args: Array<String>) {
    if (args.contains("--test")) {
        runTests()
        return
    }
    val result = FieldServiceCopilot(FixtureInspectionStore()).review(
        "tenant-acme", "inspection-100",
        "Draft a review for this inspection.", "technician-7",
    )
    println(result.output)
    println("reads=${result.reads} drafts=${result.drafts} dispatches=${result.dispatches}")
}

