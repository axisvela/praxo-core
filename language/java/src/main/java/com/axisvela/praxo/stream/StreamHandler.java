package com.axisvela.praxo.stream;

@FunctionalInterface
public interface StreamHandler {
    void accept(Streams.StreamPart part) throws Exception;
}
