package com.axisvela.praxo.agent;

@FunctionalInterface
public interface LifecycleObserver {
    void observeLifecycle(LifecycleEvent event);
}
