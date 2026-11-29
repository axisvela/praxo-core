import com.axisvela.praxo.PraxoException;
import com.axisvela.praxo.agent.*;
import com.axisvela.praxo.model.*;
import com.axisvela.praxo.policy.Decision;
import com.axisvela.praxo.tool.*;
import java.util.List;
import java.util.Map;
import java.util.concurrent.atomic.AtomicInteger;

public final class JavaArtifactConsumer {
    public static void main(String[] args) throws Exception {
        for (boolean allow : List.of(true, false)) {
            AtomicInteger effects = new AtomicInteger();
            AtomicInteger steps = new AtomicInteger();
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
            options.policy = action -> allow ? Decision.allow("consumer") : Decision.deny("consumer");
            try {
                Result result = new Agent(options).run(new Session("consumer"), "go");
                if (!allow || !"done".equals(result.output)) throw new AssertionError("unexpected success");
            } catch (PraxoException error) {
                if (allow || !"AGENT_POLICY_DENIED".equals(error.code)) throw error;
            }
            if (effects.get() != (allow ? 1 : 0)) throw new AssertionError("policy side effects");
        }
        System.out.println("final JAR consumer allow/deny passed");
    }
}
