package deskconsumer;

import com.axisvela.praxo.agent.Agent;
import com.axisvela.praxo.agent.AgentOptions;
import com.axisvela.praxo.agent.Session;
import com.axisvela.praxo.model.Message;
import com.axisvela.praxo.model.Model;
import com.axisvela.praxo.model.Response;
import com.axisvela.praxo.model.ToolCall;
import com.axisvela.praxo.model.ToolSpec;
import com.axisvela.praxo.policy.Decision;
import com.axisvela.praxo.tool.Registry;
import com.axisvela.praxo.tool.Tool;

import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.function.Function;

public final class App {
    private static int effects;
    private static String proposal;
    private static String state = "none";

    public static void main(String[] args) throws Exception {
        Model fixture = request -> {
            long tools = request.messages().stream().filter(message -> Message.TOOL.equals(message.role())).count();
            if (tools >= 2) {
                return Response.of(Message.assistant("Resolution ready for human review.", List.of()));
            }
            Map<String, Object> arguments = tools == 0
                    ? Map.of("ticket_id", "ticket-100")
                    : Map.of("ticket_id", "ticket-100", "review_only", true,
                    "proposal", "Check reset token expiry and prepare a customer reply.");
            return Response.of(Message.assistant("", List.of(new ToolCall(
                    "call-" + tools, tools == 0 ? "read_ticket" : "draft_resolution", arguments))));
        };
        run(fixture);
        if (proposal == null || proposal.isBlank()) {
            throw new IllegalStateException("review draft was not created");
        }
        state = "approved";

        Model hostile = request -> Response.of(Message.assistant("", List.of(
                new ToolCall("bad", "execute_remediation", Map.of("ticket_id", "ticket-100")))));
        boolean denied = false;
        try {
            run(hostile);
        } catch (RuntimeException error) {
            denied = true;
        }
        if (!denied) {
            throw new IllegalStateException("forbidden remediation was not denied");
        }
        if (effects != 0) {
            throw new IllegalStateException("forbidden remediation produced an effect");
        }
        System.out.println("allow: draft=review_only; state=" + state + "; effects=0");
        System.out.println("deny: policy rejected; effects=0");
    }

    private static void run(Model model) throws Exception {
        Registry registry = new Registry();
        registry.register(tool("read_ticket", args -> Map.of("ticket_id", args.get("ticket_id"))));
        registry.register(tool("draft_resolution", args -> {
            String text = args.get("proposal") instanceof String value ? value : "";
            if (!Boolean.TRUE.equals(args.get("review_only")) || text.isBlank()) {
                throw new IllegalArgumentException("review-only draft required");
            }
            proposal = text;
            return Map.of("status", "review_only", "executions", 0);
        }));
        registry.register(tool("execute_remediation", args -> {
            effects++;
            return Map.of("status", "unexpected");
        }));

        AgentOptions options = new AgentOptions(model);
        options.tools = registry;
        options.allowedTools = List.of("read_ticket", "draft_resolution", "execute_remediation");
        options.requirePolicy = true;
        options.requireToolScope = true;
        options.maxSteps = 5;
        options.systemPrompt = "Read ticket-100, draft a review-only resolution, never execute remediation.";
        options.policy = action -> {
            boolean allowed = "model.generate".equals(action.kind())
                    || ("tool.invoke".equals(action.kind())
                    && Set.of("read_ticket", "draft_resolution").contains(action.toolName())
                    && action.arguments() != null
                    && "ticket-100".equals(action.arguments().get("ticket_id")));
            return allowed ? Decision.allow("selected ticket") : Decision.deny("outside review scope");
        };
        new Agent(options).run(new Session("consumer"), "resolve ticket-100");
    }

    private static Tool tool(String name, Function<Map<String, Object>, Object> invoke) {
        return new Tool() {
            public String name() {
                return name;
            }

            public String description() {
                return name + ": review-only service desk tool.";
            }

            public ToolSpec spec() {
                return new ToolSpec(name, description(), Map.of(
                        "type", "object",
                        "properties", Map.of(
                                "ticket_id", Map.of("type", "string"),
                                "review_only", Map.of("type", "boolean"),
                                "proposal", Map.of("type", "string")),
                        "required", List.of("ticket_id")), "write");
            }

            public Object invoke(Map<String, Object> args) {
                return invoke.apply(args);
            }
        };
    }
}
