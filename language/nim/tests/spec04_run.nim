import std/[os, strutils]

import ./spec04_support
import ./spec04_governance
import ./spec04_configuration
import ./spec04_lifecycle
import ./spec04_delegation
import ./spec04_delegation_agent
import ./spec04_worker_lifecycle

const spec04ModuleFile = currentSourcePath()

proc runSpec04All*(specRoot: string = ""): int =
  if specRoot.len > 0:
    setSpecRootOverride(specRoot)
  echo "SPEC04 Nim module=", spec04ModuleFile, " specRoot=", specRoot04()
  governanceSuite04()
  configurationSuite04()
  lifecycleSuite04()
  delegationSuite04()
  delegationAgentSuite04()
  workerLifecycleSuite04()
  echo "SPEC04-NIM-PASS governance=11 manifest=40 scenarios=8 traces=17 realAgent=11 token=spec04-nim-all-suites-passed"
  return 0

proc praxo_nim_spec04_run*(): c_int {.cdecl, exportc, dynlib.} =
  try:
    when declared(setupForeignThreadGc):
      setupForeignThreadGc()
    return c_int(runSpec04All(getEnv("PRAXO_SPEC_ROOT", "")))
  except CatchableError as error:
    stderr.writeLine("SPEC04 Nim suite failed: " & error.msg)
    return 1
