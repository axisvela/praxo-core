package com.axisvela.praxo.contract04tests;

import java.nio.file.Path;

public final class Contract04SelfTest {
    private Contract04SelfTest() {}
    public static void main(String[] args) throws Exception {
        Path spec = args.length == 0 ? Path.of("../../spec") : Path.of(args[0]);
        ConfigurationVectors.run(spec);
        DelegationVectors.run(spec);
        RuntimeTests.run();
        ResourceTests.run();
        MCPTests.run(spec);
        PublicConsumer.main(new String[0]);
        System.out.println("contract04 Java native candidate suite passed");
    }
}
