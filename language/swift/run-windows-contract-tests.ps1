$ErrorActionPreference = "Stop"
$root = $PSScriptRoot
$base = Join-Path $env:LOCALAPPDATA "Programs\Swift"
$bin = Join-Path $base "Toolchains\6.4.2+Asserts\usr\bin"
$platform = Join-Path $base "Platforms\6.4.2\Windows.platform\Developer"
$sdk = Join-Path $platform "SDKs\Windows.sdk"
$xctest = Join-Path $platform "Library\XCTest-6.4.2\usr"
$out = Join-Path $root "build\windows-contract-tests"
New-Item -ItemType Directory -Force $out | Out-Null
$runtimeDirs = Get-ChildItem (Join-Path $platform "Library") -Recurse -File -Filter "*.dll" |
    Where-Object { $_.FullName -notmatch 'bin32|bin64a|aarch64|i686' } |
    ForEach-Object { $_.DirectoryName } | Sort-Object -Unique
$env:PATH = "$out;$bin;$base\Runtimes\6.4.2\usr\bin;" + ($runtimeDirs -join ";") + ";$env:PATH"
$env:SDKROOT = $sdk
$msvc = "D:\dev\msvc\crt-headers-base\Contents\VC\Tools\MSVC\14.44.35207\include"
$env:INCLUDE = "D:\dev\winsdk\include\ucrt;D:\dev\winsdk\include\um;D:\dev\winsdk\include\shared;$msvc;$sdk\usr\include"
$crt = "D:\dev\msvc\Microsoft_VC_14_29_16_11_CRT_x64_OneCore_Desktop_base_version_14_29_30156\Contents\VC\Tools\MSVC\14.29.30133\lib\onecore\x64"
$env:LIB = "$crt;D:\dev\winsdk\lib\ucrt\x64;D:\dev\winsdk\lib\um\x64"
$swiftc = Join-Path $bin "swiftc.exe"
$sources = (Get-ChildItem "$root\Sources\PraxoCore" -Recurse -Filter "*.swift").FullName
& $swiftc -use-ld=lld -sdk $sdk -enable-testing -emit-library -emit-module `
    -module-name PraxoCore -emit-module-path "$out\PraxoCore.swiftmodule" `
    -o "$out\PraxoCore.dll" @sources
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
$tests = @("CandidateTests", "CorrelationScenarioTests", "CorrelationVectorTests", "ExecutionContractTests", "ExecutionRuntimeTests", "URLSessionTransportTests", "LifecycleOtelTests")
$testFiles = @($tests | ForEach-Object { "$root\Tests\PraxoCoreTests\$_.swift" })
& $swiftc -use-ld=lld -sdk $sdk -enable-testing -emit-library -emit-module `
    -module-name PraxoCoreTests -I $out -I "$xctest\lib\swift\windows" `
    -L $out -L "$xctest\lib\swift\windows\x86_64" -lPraxoCore -lXCTest `
    -emit-module-path "$out\PraxoCoreTests.swiftmodule" -o "$out\PraxoCoreTests.dll" @testFiles
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
$suites = foreach ($name in $tests) {
    $source = Get-Content "$root\Tests\PraxoCoreTests\$name.swift" -Raw
    $methods = [regex]::Matches($source, '(?m)^\s+func (test\w+)\(\)') |
        ForEach-Object { '("' + $_.Groups[1].Value + '", ' + $name + '.' + $_.Groups[1].Value + ')' }
    if (@($methods).Count -eq 0) { throw "No XCTest methods in $name" }
    "testCase([" + ($methods -join ",`n") + "])"
}
$runner = @"
import XCTest
@testable import PraxoCoreTests
@main struct ContractTestsMain {
    static func main() {
        XCTMain([$($suites -join ",`n")])
    }
}
"@
[System.IO.File]::WriteAllText("$out\main.swift", $runner)
& $swiftc -parse-as-library -use-ld=lld -sdk $sdk -I $out `
    -I "$xctest\lib\swift\windows" -L $out -L "$xctest\lib\swift\windows\x86_64" `
    -lPraxoCoreTests -lPraxoCore -lXCTest -o "$out\tests.exe" "$out\main.swift"
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
& "$out\tests.exe"
exit $LASTEXITCODE
