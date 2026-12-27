import com.axisvela.praxo.PraxoException
import com.axisvela.praxo.agent.Agent
import com.axisvela.praxo.agent.AgentOptions
import com.axisvela.praxo.agent.Session
import com.axisvela.praxo.agent.ToolScope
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

fun main() {
    var effects = 0
    val model = object : Model {
        override fun generate(request: Request): Response {
            if (request.messages.any { it.role == Message.TOOL }) {
                return Response.of(Message.of(Message.ASSISTANT, "hello from Kotlin"))
            }
            return Response.of(Message.assistant("", listOf(
                ToolCall("echo-1", "echo", mapOf<String, Any>("text" to "allowed")),
            )))
        }
    }

    val registry = Registry()
    registry.register(FuncTool("echo", "Echo arguments") { arguments ->
        effects += 1
        arguments
    })

    fun options(allow: Boolean): AgentOptions {
        val options = AgentOptions(model)
        options.tools = registry
        options.policy = object : Hook {
            override fun authorize(action: Action): Decision = when {
                action.kind() == "model.generate" -> Decision.allow("sample model")
                action.kind() == "tool.invoke" && action.toolName() == "echo" ->
                    if (allow) Decision.allow("sample echo") else Decision.deny("sample deny")
                else -> Decision.deny("unsupported action")
            }
        }
        options.scope = ToolScope.named("echo")
        options.maxSteps = 4
        options.requirePolicy = true
        options.requireToolScope = true
        return options
    }

    val allowed = Agent(options(true)).run(Session("allowed"), "hello")
    check(allowed.output == "hello from Kotlin") { "unexpected output: ${allowed.output}" }
    check(effects == 1) { "allowed effect count: $effects" }
    var denied = false
    try {
        Agent(options(false)).run(Session("denied"), "hello")
    } catch (error: PraxoException) {
        denied = error.code == "AGENT_POLICY_DENIED"
    }
    check(denied && effects == 1) { "deny path did not preserve zero effects" }
    println(allowed.output)
}
