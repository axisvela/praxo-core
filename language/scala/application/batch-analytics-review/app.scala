import com.axisvela.praxo.agent.{Agent, AgentOptions, Session}
import com.axisvela.praxo.model.{Message, Model, Request, Response, ToolCall}
import com.axisvela.praxo.policy.{Action, Decision, Hook}
import com.axisvela.praxo.tool.{FuncTool, Registry}

import java.util.LinkedHashMap\nimport scala.jdk.CollectionConverters.*

object BatchAnalyticsReview:
  private val sales = List(
    ("north", 120.0),
    ("south", 95.0),
    ("east", 210.0),
    ("west", 80.0),
    ("north", 140.0)
  )

  private def mapOf(values: (String, Any)*): LinkedHashMap[String, AnyRef] =
    val out = new LinkedHashMap[String, AnyRef]()
    values.foreach { case (key, value) => out.put(key, value.asInstanceOf[AnyRef]) }
    out

  private def calls(registry: Registry, reads: Int, drafts: Int, fail: Boolean): Unit =
    registry.register(new FuncTool(
      "read_batch",
      "Compute fixed regional sales metrics; no warehouse access.",
      (_: java.util.Map[String, AnyRef]) => {
        if fail then throw new RuntimeException("WAREHOUSE_UNAVAILABLE")
        val total = sales.map(_._2).sum
        val byRegion = sales.groupBy(_._1).view.mapValues(_.map(_._2).sum).toMap
        mapOf(
          "batch" -> "batch-100",
          "rows" -> Int.box(sales.size),
          "total" -> Double.box(total),
          "top_region" -> "east",
          "regions" -> Int.box(byRegion.size),
          "source" -> "fixture"
        )
      }
    ))
    registry.register(new FuncTool(
      "draft_analytics_review",
      "Draft a review-only analytics summary; never publishes or changes data.",
      (_: java.util.Map[String, AnyRef]) => mapOf(
        "review_id" -> "review-100",
        "action" -> "review_batch",
        "status" -> "draft_only",
        "review_required" -> Boolean.box(true),
        "publications" -> Int.box(0)
      )
    ))
    ()

  private def model(account: String, fail: Boolean): Model = new Model:
    override def generate(request: Request): Response =
      val toolMessages = request.messages.asScala.filter(_.role == "tool").toList
      toolMessages.size match
        case 0 =>
          val call = new ToolCall("batch-1", "read_batch", mapOf("batch" -> "batch-100"))
          Response.of(Message.assistant("", java.util.List.of(call)))
        case 1 =>
          val call = new ToolCall("review-1", "draft_analytics_review",
            mapOf("batch" -> "batch-100", "action" -> "review_batch"))
          Response.of(Message.assistant("", java.util.List.of(call)))
        case _ =>
          Response.of(Message.of("assistant", "{\"status\":\"draft_only\",\"publications\":0}"))

  private def policy: Hook = new Hook:
    override def authorize(action: Action): Decision =
      if action.kind == "model.generate" then Decision.allow("fixture model")
      else if action.kind != "tool.invoke" then Decision.deny("unsupported action")
      else if action.arguments.getOrDefault("batch", "") != "batch-100" then
        Decision.deny("only batch-100 is in analytics scope")
      else if Set("read_batch", "draft_analytics_review").contains(action.toolName) then
        Decision.allow("review-only analytics")
      else Decision.deny("unknown tool")

  private def run(): Unit =
    val registry = new Registry()
    calls(registry, 0, 0, false)
    val options = new AgentOptions(model("batch-100", false))
    options.tools = registry
    options.policy = policy
    options.allowedTools = java.util.List.of("read_batch", "draft_analytics_review")
    options.maxSteps = 5
    options.requirePolicy = true
    options.requireToolScope = true
    val result = new Agent(options).run(new Session("scala-batch-analytics"),
      "Compute the fixed batch metrics and draft a review-only analytics summary.")
    if !result.output.contains("\"status\":\"draft_only\"") ||
       !result.output.contains("\"publications\":0") then
      throw new IllegalStateException(s"success verification failed: ${result.output}")
    println("Scala batch-analytics reference application: review-only checks passed")

  def main(args: Array[String]): Unit = run()

