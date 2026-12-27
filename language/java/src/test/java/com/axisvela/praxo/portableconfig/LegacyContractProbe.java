package com.axisvela.praxo.portableconfig;

import java.util.List;

public final class LegacyContractProbe {
    private LegacyContractProbe() {}
    public static List<String> rejectCandidate(byte[] data) {
        try {
            PortableConfig.load(data, null, false, null);
            throw new AssertionError("legacy loader accepted current contract");
        } catch (PortableConfigException error) {
            return error.diagnostics().stream().map(PortableDiagnostic::code).toList();
        }
    }
}
