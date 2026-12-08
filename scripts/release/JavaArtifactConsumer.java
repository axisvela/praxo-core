import com.axisvela.praxo.PraxoException;
import com.axisvela.praxo.Version;
import com.axisvela.praxo.agent.*;
import com.axisvela.praxo.model.*;
import com.axisvela.praxo.policy.Decision;
import com.axisvela.praxo.tool.*;
import java.util.List;
import java.util.Map;
import java.util.concurrent.atomic.AtomicInteger;

public final class JavaArtifactConsumer {
    public static void main(String[] args) throws Exception {
        if (args.length > 0 && !Version.SDK_VERSION.equals(args[0])) {
            throw new AssertionError("unexpected SDK version: " + Version.SDK_VERSION);
        }
        AtomicInteger rejectedModelCalls = new AtomicInteger();
        Model unused = request -> {
            rejectedModelCalls.incrementAndGet();
            return Response.of(Message.assistant("unused", List.of()));
        };
        AgentOptions missingPolicy = new AgentOptions(unused);
        missingPolicy.scope = ToolScope.none();
        expectInvalid(missingPolicy);
        AgentOptions missingScope = new AgentOptions(unused);
        missingScope.policy = action -> Decision.allow("consumer");
        expectInvalid(missingScope);
        if (rejectedModelCalls.get() != 0) throw new AssertionError("invalid options called model");

        AtomicInteger hiddenEffects = new AtomicInteger();
        Registry hidden = new Registry();
        hidden.register(new Tool() {
            public String name() { return "hidden"; }
            public String description() { return "must not execute"; }
            public Object invoke(Map<String, Object> arguments) {
                hiddenEffects.incrementAndGet();
                return "unexpected";
            }
        });
        AgentOptions noTools = new AgentOptions(request -> {
            if (!request.tools().isEmpty()) throw new AssertionError("None scope advertised tools");
            return Response.of(Message.assistant("", List.of(new ToolCall("hidden", "hidden", Map.of()))));
        });
        noTools.tools = hidden;
        noTools.scope = ToolScope.none();
        noTools.policy = action -> Decision.allow("consumer");
        try {
            new Agent(noTools).run(new Session("none"), "go");
            throw new AssertionError("None scope permitted a tool call");
        } catch (IllegalArgumentException error) {
            if (!"agent: tool hidden is not allowed".equals(error.getMessage())) throw error;
        }
        if (hiddenEffects.get() != 0) throw new AssertionError("None scope produced effects");

        for (boolean allow : List.of(true, false)) {
            AtomicInteger effects = new AtomicInteger();
            AtomicInteger steps = new AtomicInteger();
            AtomicInteger attempts = new AtomicInteger();
            Registry tools = new Registry();
            tools.register(new Tool() {
                public String name() { return "echo"; }
                public String description() { return "consumer probe"; }
                public Object invoke(Map<String, Object> arguments) {
                    effects.incrementAndGet();
                    return "ok";
                }
            });
            AgentOptions options = new AgentOptions(request -> Response.of(
                steps.incrementAndGet() == 1
                    ? Message.assistant("", List.of(new ToolCall("call", "echo", Map.of())))
                    : Message.assistant("done", List.of())));
            options.tools = tools;
            options.scope = ToolScope.named("echo");
            options.policy = action -> {
                if ("model.generate".equals(action.kind())) return Decision.allow("consumer");
                if (!"tool.invoke".equals(action.kind()) || !"echo".equals(action.toolName())) {
                    throw new AssertionError("unexpected policy action");
                }
                attempts.incrementAndGet();
                return allow ? Decision.allow("consumer") : Decision.deny("consumer");
            };
            try {
                Result result = new Agent(options).run(new Session("consumer"), "go");
                if (!allow || !"done".equals(result.output)) throw new AssertionError("unexpected success");
            } catch (PraxoException error) {
                if (allow || !"AGENT_POLICY_DENIED".equals(error.code)) throw error;
            }
            if (effects.get() != (allow ? 1 : 0)) throw new AssertionError("policy side effects");
            if (attempts.get() != 1 || steps.get() != (allow ? 2 : 1)) {
                throw new AssertionError("tool authorization was not exercised");
            }
        }
        System.out.println("final JAR consumer allow/deny passed");
    }

    private static void expectInvalid(AgentOptions options) {
        try {
            new Agent(options);
        } catch (PraxoException error) {
            if ("AGENT_INVALID_OPTIONS".equals(error.code)) return;
            throw error;
        }
        throw new AssertionError("missing governance configuration was accepted");
    }
}
