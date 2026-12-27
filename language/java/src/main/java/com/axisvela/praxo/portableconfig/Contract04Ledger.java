package com.axisvela.praxo.portableconfig;

import java.util.HashSet;
import java.util.Set;
import java.util.concurrent.TimeUnit;

final class Contract04Ledger {
    final Contract04.Limits limits;
    final int[] used = new int[3];
    final int[] reserved = new int[3];
    final Set<Contract04Node.PreparedCall> pending = new HashSet<>();
    int active;

    Contract04Ledger(Contract04.Limits limits) { this.limits = limits; }

    int limit(int unit) {
        return switch (unit) {
            case 0 -> limits.childRuns();
            case 1 -> limits.modelCalls();
            case 2 -> limits.toolCalls();
            default -> throw new Contract04.DelegationError("input-denied");
        };
    }

    synchronized boolean drain(long timeoutMs) throws InterruptedException {
        long deadline = System.nanoTime() + TimeUnit.MILLISECONDS.toNanos(timeoutMs);
        while (active > 0) {
            long remaining = deadline - System.nanoTime();
            if (remaining <= 0) return false;
            TimeUnit.NANOSECONDS.timedWait(this, remaining);
        }
        return true;
    }
}
