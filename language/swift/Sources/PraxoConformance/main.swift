#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(WinSDK)
import WinSDK
#endif
import Foundation
import PraxoCore

let praxoSpecVersion = "0.4.0"

let failures = runAll()
if failures.isEmpty {
    print("all spec vectors passed")
    exit(0)
}
for failure in failures {
    fputs(failure + "\n", stderr)
}
exit(1)
