import java.util.List;

try {
    if (Boolean.getBoolean("praxo.api.write")) {
        com.axisvela.praxo.conformance.ApiSignatures.main(new String[]{"--write"});
    }
    for (String name : List.of(
            "agent.AgentCancellationSelfTest",
            "agent.AgentConcurrencySelfTest",
            "agent.AgentAuthorizationSelfTest",
            "agent.AgentLifecycleSelfTest",
            "agent.AgentGuardrailSelfTest",
            "agent.AgentHitlSelfTest",
            "agent.AgentStreamSelfTest",
            "checkpoint.CheckpointSelfTest",
            "plugin.ProcessHostSelfTest",
            "plugin.ProcessHostBackpressureSelfTest",
            "conformance.ApiSignaturesSelfTest")) {
        System.out.println("Running " + name);
        Class.forName("com.axisvela.praxo." + name, true,
                com.axisvela.praxo.Version.class.getClassLoader())
                .getMethod("main", String[].class).invoke(null, (Object) new String[0]);
    }
    com.axisvela.praxo.conformance.Run.main(new String[0]);
    com.axisvela.praxo.conformance.ApiSnapshot.main(new String[]{"--check"});
    com.axisvela.praxo.conformance.ApiSignatures.main(new String[]{"--check"});
    System.exit(0);
} catch (Throwable error) {
    error.printStackTrace();
    System.exit(1);
}
System.exit(1);
