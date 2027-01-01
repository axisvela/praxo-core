function New-PraxoLifecycleObserver {
    param([Parameter(Mandatory = $true)][scriptblock]$Handler)
    Import-PraxoCoreAssembly
    $callback = [System.Management.Automation.LanguagePrimitives]::ConvertTo(
        $Handler, [System.Action[Praxo.Core.LifecycleEvent]]
    )
    [Praxo.Core.LifecycleObserverFunc]::new($callback)
}
