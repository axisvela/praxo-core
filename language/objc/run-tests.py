import argparse
import os
from pathlib import Path
import platform
import shutil
import subprocess
import sys


ROOT = Path(__file__).resolve().parent
REPO = ROOT.parents[1]
SOURCES = [
    "src/PraxoJSON.m",
    "src/PraxoPortableConfig.m",
    "src/PraxoPortableShared.m",
    "src/PraxoPortableSharedLoad.m",
    "src/PraxoPortableSharedValidation.m",
    "src/PraxoJsonSchema.m",
    "src/PraxoPlugin.m",
    "src/PraxoWire.m",
    "src/PraxoCore.m",
    "src/PraxoExecutionCorrelation.m",
    "src/PraxoHTTP.m",
    "src/PraxoAgent.m",
    "src/PraxoCandidateErrors.m",
    "src/PraxoCandidateExecution.m",
    "src/PraxoCandidateOptions.m",
    "src/PraxoCandidateOutcome.m",
    "src/PraxoCandidateRunner.m",
    "src/PraxoLifecycle.m",
    "src/PraxoLifecycleOtel.m",
    "src/PraxoCandidateLifecycle.m",
    "src/PraxoCandidateFailure.m",
    "src/PraxoCandidateToolExecution.m",
    "src/PraxoCandidateTools.m",
    "src/PraxoHitl.m",
    "src/PraxoOpenAI.m",
    "src/PraxoAnthropic.m",
    "src/PraxoGemini.m",
    "src/PraxoHarmovela.m",
    "src/PraxoKelivela.m",
    "src/PraxoMCP.m",
    "src/PraxoOtel.m",
    "src/PraxoRetriever.m",
    "src/PraxoDelegation.m",
    "src/PraxoPluginProcess.m",
    "src/PraxoContract04Support.m",
    "src/PraxoContract04Config.m",
    "src/PraxoContract04Assembly.m",
    "src/PraxoContract04AssemblyAgent.m",
    "src/PraxoContract04Delegation.m",
    "src/PraxoCorrelationSupport.m",
    "src/PraxoCorrelationTypes.m",
    "src/PraxoCorrelationObservation.m",
    "src/PraxoCorrelationPropagation.m",
    "src/PraxoCorrelationMapping.m",
    "tests/main.m",
    "tests/lifecycle.m",
    "tests/spec04.m",
    "tests/correlation05.m",
    "tests/correlation05_cor.m",
    "tests/http_fixture.m",
    "tests/json_results.m",
    "tests/portable_config.m",
    "tests/portable_shared.m",
    "tests/portable_shared_installer.m",
    "tests/candidate.m",
    "tests/execution.m",
    "tests/correlation.m",
    "tests/middleware.m",
    "tests/openai.m",
    "tests/provider.m",
    "tests/harmovela.m",
    "tests/kelivela.m",
    "tests/mcp.m",
    "tests/otel.m",
    "tests/http_default.m",
    "tests/retriever.m",
    "tests/delegation.m",
    "tests/session_checkpoint.m",
    "tests/hitl.m",
    "tests/plugin_process.m",
]


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--compiler", default=os.environ.get("CLANG", "clang"))
    args = parser.parse_args()
    compiler = shutil.which(args.compiler)
    if not compiler:
        parser.error("clang not found; set CLANG or pass --compiler")
    subprocess.run([sys.executable, str(ROOT / "api-snapshot.py"), "--check"],
                   check=True)
    build = ROOT / "build"
    build.mkdir(exist_ok=True)
    executable = build / ("praxo_tests.exe" if os.name == "nt" else "praxo_tests")
    command = [compiler, "-fobjc-arc", "-fblocks", "-I", str(ROOT / "src"), "-o", str(executable)]
    c_build = REPO / "language" / "c" / "build"
    if not (c_build / "libpraxo_core.a").is_file():
        raise SystemExit("build language/c first: cmake -S language/c -B language/c/build")
    command.extend(str(ROOT / source) for source in SOURCES)
    command.extend(["-I", str(REPO / "language" / "c" / "include"),
                    "-L", str(c_build), "-lpraxo_core"])
    if os.name == "nt":
        command.append("-lws2_32")
        command.append("-lbcrypt")
    if platform.system() == "Darwin":
        command.extend(["-framework", "Foundation"])
    else:
        command.extend([
            "-fobjc-runtime=gnustep-2.0",
            "-fuse-ld=lld",
            "-lgnustep-base",
            "-lobjc",
            "-lstdc++",
        ])
    environment = os.environ.copy()
    compiler_dir = str(Path(compiler).resolve().parent)
    environment["PATH"] = compiler_dir + os.pathsep + environment.get("PATH", "")
    subprocess.run(command, check=True, env=environment)
    subprocess.run([str(executable), str(REPO / "spec")],
                   cwd=ROOT, check=True, timeout=120, env=environment)


if __name__ == "__main__":
    main()
