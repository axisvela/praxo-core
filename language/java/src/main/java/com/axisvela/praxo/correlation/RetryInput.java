package com.axisvela.praxo.correlation;

public final class RetryInput {
    public String effectCertainty = "";
    public boolean idempotent;
    public boolean hasIdempotencyKey;
    public boolean reconciled;
    public boolean effectConfirmedAbsent;
}
