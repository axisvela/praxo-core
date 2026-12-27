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

def effects = 0
def model = new Model() {
    Response generate(Request request) {
        if (request.messages().any { it.role() == Message.TOOL }) {
            return Response.of(Message.of(Message.ASSISTANT, "hello from Groovy"))
        }
        return Response.of(Message.assistant("", [
            new ToolCall("echo-1", "echo", [text: "allowed"]),
        ]))
    }
}

def registry = new Registry()
registry.register(new FuncTool("echo", "Echo arguments", { args ->
    effects += 1
    args
}))

def options = { boolean allow ->
    def chosen = new AgentOptions(model)
    chosen.tools = registry
    chosen.policy = { Action action ->
        if (action.kind() == "model.generate") {
            return Decision.allow("sample model")
        }
        if (action.kind() == "tool.invoke" && action.toolName() == "echo") {
            return allow ? Decision.allow("sample echo") : Decision.deny("sample deny")
        }
        return Decision.deny("unsupported action")
    } as Hook
    chosen.scope = ToolScope.named("echo")
    chosen.maxSteps = 4
    chosen.requirePolicy = true
    chosen.requireToolScope = true
    return chosen
}

def allowed = new Agent(options(true)).run(new Session("allowed"), "hello")
assert allowed.output == "hello from Groovy"
assert effects == 1

def denied = false
try {
    new Agent(options(false)).run(new Session("denied"), "hello")
} catch (PraxoException error) {
    denied = error.code == "AGENT_POLICY_DENIED"
}
assert denied && effects == 1
println "Groovy sample passed: ${allowed.output}"
