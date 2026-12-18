package com.axisvela.praxo.middleware;

public record PiiBlockPolicy(PiiFieldPolicy imageUrl, PiiFieldPolicy data) {
    public PiiBlockPolicy {
        imageUrl = imageUrl == null ? PiiFieldPolicy.KEEP : imageUrl;
        data = data == null ? PiiFieldPolicy.KEEP : data;
    }

    public static PiiBlockPolicy defaults() {
        return new PiiBlockPolicy(PiiFieldPolicy.KEEP, PiiFieldPolicy.KEEP);
    }
}
