package com.axisvela.desk;

import com.axisvela.praxo.adapters.OpenAICompatibleModel;
import com.axisvela.praxo.adapters.OpenAIConfig;
import com.axisvela.praxo.agent.Agent;
import com.axisvela.praxo.agent.AgentOptions;
import com.axisvela.praxo.agent.Session;
import com.axisvela.praxo.model.*;
import com.axisvela.praxo.policy.Decision;
import com.axisvela.praxo.tool.Registry;
import com.axisvela.praxo.tool.Tool;
import org.springframework.stereotype.Service;

import java.util.*;
import java.util.function.Function;

@Service
public class DeskAgent {
    public record Proposal(String text, List<String> trace) {}

    public Proposal propose(String tenant, String ticket, String prompt) throws Exception {
        Model model = fixture(ticket);
        if ("1".equals(System.getenv("PRAXO_LIVE"))) {
            model = new OpenAICompatibleModel(new OpenAIConfig(
                    Objects.requireNonNull(System.getenv("PRAXO_BASE_URL")),
                    System.getenv().getOrDefault("PRAXO_API_KEY", ""),
                    Objects.requireNonNull(System.getenv("PRAXO_MODEL")), 60, Map.of()));
        }
        return propose(tenant, ticket, prompt, model);
    }

    public Proposal propose(String tenant, String ticket, String prompt, Model model) throws Exception {
        String expected = "acme".equals(tenant) ? "ticket-100" : "ticket-200";
        if (!expected.equals(ticket)) throw new IllegalArgumentException("ticket outside tenant");
        List<String> trace = new ArrayList<>();
        String[] proposal = {null};
        Registry registry = new Registry();
        registry.register(tool("read_ticket", args -> {
            trace.add("read_ticket");
            return Map.of("ticket_id", ticket, "untrusted_context", "Customer cannot sign in after a password reset.");
        }));
        registry.register(tool("draft_resolution", args -> {
            Object text = args.get("proposal");
            if (trace.isEmpty() || !Boolean.TRUE.equals(args.get("review_only"))
                    || !(text instanceof String value) || value.isBlank() || value.length() > 2000) {
                throw new IllegalArgumentException("invalid review draft");
            }
            proposal[0] = ((String) text).trim();
            trace.add("draft_resolution");
            return Map.of("status", "review_only", "executions", 0);
        }));
        registry.register(tool("execute_remediation", args -> {
            throw new AssertionError("external effect must never be invoked");
        }));
        AgentOptions options = new AgentOptions(model);
        options.tools = registry;
        options.allowedTools = List.of("read_ticket", "draft_resolution", "execute_remediation");
        options.requirePolicy = true;
        options.requireToolScope = true;
        options.maxSteps = 5;
        options.systemPrompt = "Read " + ticket + ", then draft_resolution with review_only=true and proposal. Never execute remediation.";
        options.policy = action -> {
            boolean allowed = "model.generate".equals(action.kind())
                    || ("tool.invoke".equals(action.kind())
                    && Set.of("read_ticket", "draft_resolution").contains(action.toolName())
                    && action.arguments() != null && ticket.equals(action.arguments().get("ticket_id")));
            return allowed ? Decision.allow("selected ticket") : Decision.deny("outside review scope");
        };
        var result = new Agent(options).run(new Session(UUID.randomUUID().toString()), prompt);
        if (proposal[0] == null || result.output == null || result.output.isBlank()) {
            throw new IllegalArgumentException("incomplete model output");
        }
        return new Proposal(proposal[0], List.copyOf(trace));
    }

    private Tool tool(String name, Function<Map<String, Object>, Object> invoke) {
        return new Tool() {
            public String name() { return name; }
            public String description() { return name + ": selected ticket only; draft is review-only."; }
            public Object invoke(Map<String, Object> args) { return invoke.apply(args); }
            public ToolSpec spec() {
                return new ToolSpec(name, description(), Map.of("type", "object", "properties", Map.of(
                        "ticket_id", Map.of("type", "string"), "review_only", Map.of("type", "boolean"),
                        "proposal", Map.of("type", "string")), "required", List.of("ticket_id")), "read");
            }
        };
    }

    static Model fixture(String ticket) {
        return request -> {
            long count = request.messages().stream().filter(message -> Message.TOOL.equals(message.role())).count();
            if (count >= 2) return Response.of(Message.assistant("Resolution ready for human review.", List.of()));
            Map<String, Object> args = count == 0 ? Map.of("ticket_id", ticket)
                    : Map.of("ticket_id", ticket, "review_only", true,
                    "proposal", "Check reset token expiry and prepare a customer reply.");
            return Response.of(Message.assistant("", List.of(new ToolCall("step-" + count,
                    count == 0 ? "read_ticket" : "draft_resolution", args))));
        };
    }
}
