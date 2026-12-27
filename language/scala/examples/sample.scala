import com.axisvela.praxo.PraxoException
import com.axisvela.praxo.agent.{Agent, AgentOptions, Session, ToolScope}
import com.axisvela.praxo.model.{Message, Model, Request, Response, ToolCall}
import com.axisvela.praxo.policy.{Action, Decision, Hook}
import com.axisvela.praxo.tool.{FuncTool, Registry}

import scala.jdk.CollectionConverters.*

object Sample:
  def main(args: Array[String]): Unit =
    var effects = 0
    val model = new Model:
      override def generate(request: Request): Response =
        if request.messages.asScala.exists(_.role == Message.TOOL) then
          Response.of(Message.of("assistant", "hello from Scala"))
        else
          val arguments = new java.util.LinkedHashMap[String, AnyRef]()
          arguments.put("text", "allowed")
          Response.of(Message.assistant("", java.util.List.of(
            new ToolCall("echo-1", "echo", arguments)
          )))

    val registry = new Registry()
    registry.register(new FuncTool("echo", "Echo arguments", (arguments: java.util.Map[String, AnyRef]) => {
      effects += 1
      arguments
    }))

    def options(allow: Boolean): AgentOptions =
      val options = new AgentOptions(model)
      options.tools = registry
      options.policy = new Hook:
        override def authorize(action: Action): Decision =
          if action.kind == "model.generate" then Decision.allow("sample model")
          else if action.kind == "tool.invoke" && action.toolName == "echo" then
            if allow then Decision.allow("sample echo") else Decision.deny("sample deny")
          else Decision.deny("unsupported action")
      options.scope = ToolScope.named("echo")
      options.maxSteps = 4
      options.requirePolicy = true
      options.requireToolScope = true
      options

    val allowed = new Agent(options(true)).run(new Session("allowed"), "hello")
    if allowed.output != "hello from Scala" then
      throw new IllegalStateException(s"unexpected output: ${allowed.output}")
    if effects != 1 then
      throw new IllegalStateException(s"unexpected allowed effects: $effects")
    var denied = false
    try
      new Agent(options(false)).run(new Session("denied"), "hello")
    catch case error: PraxoException =>
      denied = error.code == "AGENT_POLICY_DENIED"
    if !denied || effects != 1 then
      throw new IllegalStateException(s"deny path did not preserve zero effects: $effects")
    println(allowed.output)
