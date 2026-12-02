package com.axisvela.praxo.adapters;

import com.axisvela.kelivela.Client;

import java.time.Duration;
import java.util.List;

public final class KelivelaAdapterSelfTest {
    private KelivelaAdapterSelfTest() {
    }

    public static void main(String[] args) {
        KelivelaAdapter.Config config = new KelivelaAdapter.Config(
            "http://127.0.0.1:18080", "token", "reference", "1", 60,
            List.of("files.read"), "deny", "none", "destroy", Duration.ofSeconds(5));
        config.validate();
        expectInvalid(new KelivelaAdapter.Config(
            "http://192.0.2.1:18080", "token", "reference", "1", 60,
            null, "deny", "none", "destroy", Duration.ofSeconds(5)));
        Client.Sandbox sandbox = new Client.Sandbox(
            "sbx-1", "ready", 1, "reference", "1", "", "", "",
            List.of("files.read"), null, null);
        KelivelaAdapter.Session session = new KelivelaAdapter.Session(null, sandbox, "destroy");
        List<String> names = session.tools().stream().map(tool -> tool.name()).sorted().toList();
        List<String> expected = List.of("fs.delete", "fs.execute", "fs.list", "fs.read", "fs.write");
        if (!names.equals(expected)) throw new AssertionError("tools " + names);
        System.out.println("kelivela adapter self-test passed");
    }

    private static void expectInvalid(KelivelaAdapter.Config config) {
        try {
            config.validate();
        } catch (IllegalArgumentException expected) {
            return;
        }
        throw new AssertionError("expected invalid config");
    }
}
