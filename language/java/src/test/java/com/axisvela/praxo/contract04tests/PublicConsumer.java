package com.axisvela.praxo.contract04tests;

import com.axisvela.praxo.PraxoException;
import com.axisvela.praxo.agent.Session;
import com.axisvela.praxo.policy.Decision;
import com.axisvela.praxo.portableconfig.Contract04;
import com.axisvela.praxo.portableconfig.Contract04Host;

import java.util.List;

import static com.axisvela.praxo.contract04tests.Fixtures.*;

public final class PublicConsumer {
    private PublicConsumer() {}
    public static void main(String[] args) throws Exception {
        for (boolean allowed : List.of(true, false)) {
            Bindings bindings = new Bindings();
            ReadModel model = new ReadModel();
            CountTool tool = new CountTool("read");
            bindings.model = model; bindings.tools.put("read", tool);
            bindings.policy = action -> allowed ? Decision.allow("") : Decision.deny("fixture");
            Contract04Host host = Contract04Host.build(encode(definition()), new Contract04Host.Options(
                    Contract04.LoadOptions.defaults(bindings), new Contract04.Limits(1, 4, 1, 1),
                    List.of("read"), List.of("read"), 1, 4));
            try {
                check(host.revision().matches("[a-f0-9]{64}"), "revision");
                try {
                    check("done".equals(host.agent().run(new Session("public"), "read").output), "main output");
                    check(allowed, "denied main completed");
                } catch (PraxoException error) {
                    check(!allowed && "AGENT_POLICY_DENIED".equals(error.code), "main denial " + error.code);
                }
                var child = host.launchChild(host.rootHandle(), bytes("{\"prompt\":\"read\",\"tools\":[\"read\"]}"));
                if (allowed) check("done".equals(host.waitChild(child, 5000)), "child output");
                else {
                    try { host.waitChild(child, 5000); throw new AssertionError("denied child completed"); }
                    catch (IllegalStateException expected) {}
                }
                check(tool.effects.get() == (allowed ? 2 : 0), "effects");
                check(model.calls.get() == (allowed ? 4 : 0), "denied model effects");
                check(bindings.factories.get() == 1, "dependency rebound");
                for (String input : List.of(
                        "{\"prompt\":\"widen\",\"tools\":[\"write\"]}",
                        "{\"prompt\":\"reset\",\"tools\":[],\"limits\":{}}",
                        "{\"prompt\":\"exhausted\",\"tools\":[\"read\"]}")) {
                    try { host.launchChild(host.rootHandle(), bytes(input)); throw new AssertionError("invalid child accepted"); }
                    catch (Contract04.DelegationError expected) {}
                }
            } finally { check(host.close(5000), "host cleanup"); }
        }
        System.out.println("contract04 public JAR consumer allow/deny passed");
    }
}
