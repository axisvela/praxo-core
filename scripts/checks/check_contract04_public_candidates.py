from __future__ import annotations

import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tarfile
import tempfile
import zipfile
import xml.etree.ElementTree as ET


ROOT = Path(__file__).resolve().parents[2]
MODULE = "github.com/axisvela/praxo-core-go/v2"


def run(args, cwd, env=None, required=True):
    result = subprocess.run(
        [str(arg) for arg in args], cwd=cwd, env=env,
        stdin=subprocess.DEVNULL, capture_output=True, text=True,
        encoding="utf-8", errors="replace", timeout=180,
    )
    if required and result.returncode:
        raise RuntimeError(f"{' '.join(map(str, args))}\n{result.stdout}\n{result.stderr}")
    return result


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def checked_negative(result, expected):
    output = result.stdout + result.stderr
    if result.returncode == 0 or expected not in output:
        raise RuntimeError(f"omission control did not fail as expected: {output}")
    return {"returncode": result.returncode, "expected": expected}


def python_candidate(work):
    wheels = work / "wheels"
    wheels.mkdir()
    run([
        sys.executable, "-m", "pip", "wheel", "--no-deps", "--no-build-isolation",
        "--no-index", "--wheel-dir", wheels, ROOT / "language/python",
    ], work)
    artifacts = list(wheels.glob("*.whl"))
    if len(artifacts) != 1:
        raise RuntimeError("expected exactly one candidate wheel")
    wheel = artifacts[0]
    normal = work / "installed"
    normal.mkdir()
    with zipfile.ZipFile(wheel) as archive:
        archive.extractall(normal)
    test = work / "test_contract04_public.py"
    shutil.copy2(ROOT / "language/python/tests/test_contract04_public.py", test)
    code = (
        "import sys,unittest; "
        f"sys.path[:0]=[{str(normal)!r},{str(work)!r}]; "
        "import praxo.contract04 as c; "
        f"assert c.__file__.startswith({str(normal)!r}),c.__file__; "
        "suite=unittest.defaultTestLoader.loadTestsFromName('test_contract04_public'); "
        "r=unittest.TextTestRunner(verbosity=2).run(suite); "
        "raise SystemExit(not r.wasSuccessful())"
    )
    result = run([sys.executable, "-I", "-c", code], work)
    (work / "consumer.log").write_text(result.stdout + result.stderr, encoding="utf-8")
    broken = work / "omitted"
    broken.mkdir()
    with zipfile.ZipFile(wheel) as archive:
        for item in archive.infolist():
            if item.filename != "praxo/_candidate_host.py":
                archive.extract(item, broken)
    code = f"import sys; sys.path.insert(0,{str(broken)!r}); import praxo.contract04"
    failed = run([sys.executable, "-I", "-c", code], work, required=False)
    return {
        "artifact": str(wheel), "sha256": digest(wheel), "publicConsumer": "passed",
        "omissionControl": checked_negative(failed, "praxo._candidate_host"),
        "release": "unreleased working-tree candidate; not PyPI acceptance",
    }


def go_candidate(work, go):
    paths = run([
        "git", "ls-files", "--cached", "--others", "--exclude-standard", "--",
        "language/go",
    ], ROOT).stdout.splitlines()
    archive_path = work / "go-contract04-candidate.zip"
    with zipfile.ZipFile(archive_path, "w", zipfile.ZIP_DEFLATED) as archive:
        for name in sorted(set(paths)):
            path = ROOT / name
            if path.is_file() and not path.is_symlink():
                archive.write(path, path.relative_to(ROOT / "language/go").as_posix())
    candidate = work / "candidate"
    candidate.mkdir()
    with zipfile.ZipFile(archive_path) as archive:
        archive.extractall(candidate)
    consumer = work / "consumer"
    consumer.mkdir()
    (consumer / "go.mod").write_text(
        f"module example.com/contract04-candidate\n\ngo 1.25.0\n\n"
        f"require {MODULE} v2.25.0\n\n"
        f"replace {MODULE} => {candidate.as_posix()}\n",
        encoding="utf-8",
    )
    for name in ("host_test.go", "configuration_test.go"):
        shutil.copy2(ROOT / "language/go/contract04" / name, consumer / name)
    env = dict(os.environ, GOWORK="off")
    result = run([go, "test", "-mod=mod", "-count=1", "-v", "./..."], consumer, env)
    (work / "consumer.log").write_text(result.stdout + result.stderr, encoding="utf-8")
    broken = work / "omitted"
    broken.mkdir()
    with zipfile.ZipFile(archive_path) as archive:
        for item in archive.infolist():
            if item.filename != "internal/portableconfig/candidate.go":
                archive.extract(item, broken)
    (consumer / "go.mod").write_text(
        (consumer / "go.mod").read_text(encoding="utf-8").replace(
            candidate.as_posix(), broken.as_posix(),
        ), encoding="utf-8",
    )
    failed = run([go, "test", "-mod=mod", "./..."], consumer, env, required=False)
    return {
        "artifact": str(archive_path), "sha256": digest(archive_path),
        "publicConsumer": "passed",
        "omissionControl": checked_negative(failed, "undefined: portableconfig.AssembleCandidate"),
        "release": "local source archive candidate; not Go proxy publication acceptance",
    }


def typescript_candidate(work, node, npm):
    source = ROOT / "language/typescript"
    run([npm, "run", "build"], source)
    packed = run([npm, "pack", "--ignore-scripts", "--json", "--pack-destination", work], source)
    items = json.loads(packed.stdout)
    if len(items) != 1:
        raise RuntimeError("expected exactly one candidate npm archive")
    artifact = work / items[0]["filename"]
    unpacked = work / "unpacked"
    with tarfile.open(artifact) as archive:
        archive.extractall(unpacked, filter="data")
    consumer = work / "consumer"
    installed = consumer / "node_modules/@axisvela/praxo-core"
    shutil.copytree(unpacked / "package", installed)
    test = (source / "tests/contract04-public.test.js").read_text(encoding="utf-8")
    test = test.replace('../dist/contract04', '@axisvela/praxo-core/dist/contract04')
    test = test.replace('../dist/errors', '@axisvela/praxo-core/dist/errors')
    test = (
        'const path = require("node:path");\n'
        'if (!require.resolve("@axisvela/praxo-core/dist/contract04").startsWith('
        'path.join(__dirname,"node_modules"))) throw new Error("source fallback");\n'
    ) + test
    (consumer / "public.test.cjs").write_text(test, encoding="utf-8")
    env = dict(os.environ, NODE_PATH="")
    result = run([node, "--test", "public.test.cjs"], consumer, env)
    (work / "consumer.log").write_text(result.stdout + result.stderr, encoding="utf-8")
    (consumer / "typecheck.ts").write_text(
        'import { buildHost, parseLimits, Bindings, Host, MCPPlan, Node } '
        'from "@axisvela/praxo-core/dist/contract04";\n'
        'const limits = parseLimits(\'{"childRuns":1,"modelCalls":2,"toolCalls":1,"maxDepth":1}\');\n'
        'const construct: typeof buildHost = buildHost;\n'
        'let types: [Bindings, Host, MCPPlan, Node] | undefined;\n'
        'void [limits, construct, types];\n', encoding="utf-8",
    )
    run([node, source / "node_modules/typescript/bin/tsc", "--noEmit", "--strict",
         "--skipLibCheck", "--target", "ES2022", "--module", "commonjs", "--types", "node",
         "--typeRoots", source / "node_modules/@types", "typecheck.ts"], consumer, env)
    broken = work / "omitted"
    shutil.copytree(unpacked / "package", broken / "node_modules/@axisvela/praxo-core",
                    ignore=shutil.ignore_patterns("contract04-delegation.js"))
    failed = run([node, "-e", 'require("@axisvela/praxo-core/dist/contract04")'],
                 broken, env, required=False)
    return {
        "artifact": str(artifact), "sha256": digest(artifact), "publicConsumer": "passed",
        "declarationConsumer": "passed",
        "omissionControl": checked_negative(failed, "Cannot find module './contract04-delegation'"),
        "release": "unreleased working-tree npm candidate; not npm registry acceptance",
    }


def java_candidate(work, java_home, maven):
    source = ROOT / "language/java"
    home = Path(java_home)
    suffix = ".exe" if os.name == "nt" else ""
    java, javac = home / "bin" / f"java{suffix}", home / "bin" / f"javac{suffix}"
    env = dict(os.environ, JAVA_HOME=str(home), PATH=str(home / "bin") + os.pathsep + os.environ.get("PATH", ""))
    run([maven, "-q", "-o", "-DskipTests", "-Dmaven.javadoc.skip=true",
         "-Dmaven.source.skip=true", "package"], source, env)
    version = ET.parse(source / "pom.xml").getroot().findtext("{http://maven.apache.org/POM/4.0.0}version")
    if not version:
        raise RuntimeError("Java source version missing")
    artifact = work / f"praxo-core-{version}.jar"
    shutil.copy2(source / "target" / artifact.name, artifact)
    consumer = work / "consumer"
    consumer.mkdir()
    files = []
    for name in ("Fixtures.java", "PublicConsumer.java"):
        target = consumer / name
        shutil.copy2(source / "src/test/java/com/axisvela/praxo/contract04tests" / name, target)
        files.append(target)
    classes = consumer / "classes"
    run([javac, "--release", "21", "-cp", artifact, "-d", classes, *files], consumer, env)
    main = "com.axisvela.praxo.contract04tests.PublicConsumer"
    result = run([java, "-Xint", "-cp", str(artifact) + os.pathsep + str(classes), main], consumer, env)
    (work / "consumer.log").write_text(result.stdout + result.stderr, encoding="utf-8")
    broken = work / "omitted.jar"
    with zipfile.ZipFile(artifact) as original, zipfile.ZipFile(broken, "w", zipfile.ZIP_DEFLATED) as omitted:
        for item in original.infolist():
            if item.filename != "com/axisvela/praxo/portableconfig/Contract04Assembly.class":
                omitted.writestr(item, original.read(item))
    failed = run([java, "-Xint", "-cp", str(broken) + os.pathsep + str(classes), main],
                 consumer, env, required=False)
    return {
        "artifact": str(artifact), "sha256": digest(artifact), "publicConsumer": "passed",
        "omissionControl": checked_negative(failed, "NoClassDefFoundError: com/axisvela/praxo/portableconfig/Contract04Assembly"),
        "release": "unreleased working-tree JAR candidate; not Maven Central acceptance",
    }


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--language", choices=("go", "python", "typescript", "java"), required=True)
    parser.add_argument("--work-dir", type=Path, required=True)
    parser.add_argument("--go", default="go")
    parser.add_argument("--node", default="node")
    parser.add_argument("--npm", default="npm")
    parser.add_argument("--java-home", default=os.environ.get("JAVA_HOME"))
    parser.add_argument("--maven", default="mvn")
    args = parser.parse_args()
    args.work_dir.mkdir(parents=True, exist_ok=True)
    work = Path(tempfile.mkdtemp(prefix=f"contract04-{args.language}-", dir=args.work_dir))
    try:
        if args.language == "go":
            evidence = go_candidate(work, args.go)
        elif args.language == "typescript":
            evidence = typescript_candidate(work, args.node, args.npm)
        elif args.language == "java":
            if not args.java_home:
                raise RuntimeError("--java-home or JAVA_HOME is required for Java")
            evidence = java_candidate(work, args.java_home, args.maven)
        else:
            evidence = python_candidate(work)
    except (RuntimeError, subprocess.TimeoutExpired) as error:
        print(f"candidate verification failed; retained workspace: {work}\n{error}", file=sys.stderr)
        return 1
    evidence["workspace"] = str(work)
    (work / "evidence.json").write_text(json.dumps(evidence, indent=2) + "\n", encoding="utf-8")
    print(json.dumps(evidence, indent=2))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
