import argparse
import hashlib
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import xml.etree.ElementTree as ET
import zipfile
from xml.sax.saxutils import escape


ROOT = Path(__file__).resolve().parents[2]
REQUIRED_FILES = (
    "Praxo.Core.nuspec",
    "lib/net8.0/Praxo.Core.dll",
    "README.md",
    "REGISTRY.md",
    "llms.txt",
    "llms.md",
)
BASELINE_FILES = ("Praxo.Core.nuspec", "lib/net8.0/Praxo.Core.dll")


def _local_name(tag: str) -> str:
    return tag.rsplit("}", 1)[-1]


def _nuspec(path: Path, required: tuple[str, ...]) -> dict[str, str]:
    with zipfile.ZipFile(path) as archive:
        names = set(archive.namelist())
        missing = [name for name in required if name not in names]
        if missing:
            raise ValueError("C# package missing required files: " + ", ".join(missing))
        root = ET.fromstring(archive.read("Praxo.Core.nuspec").decode("utf-8-sig"))
    metadata = next(
        (node for node in root.iter() if _local_name(node.tag) == "metadata"), None
    )
    if metadata is None:
        raise ValueError("C# package has no metadata")
    values = {
        _local_name(node.tag): (node.text or "").strip()
        for node in metadata
        if node.tag.rsplit("}", 1)[-1] in {"id", "version", "license", "licenseUrl"}
    }
    return values


def _validate(path: Path, expected: str | None, required: tuple[str, ...]) -> str:
    values = _nuspec(path, required)
    if values.get("id") != "Praxo.Core":
        raise ValueError("C# package has an unexpected package id")
    version = values.get("version", "")
    if not version:
        raise ValueError("C# package has no version")
    if expected and version != expected:
        raise ValueError("C# package version does not match the expected version")
    license_name = values.get("license")
    if license_name:
        if license_name != "MIT":
            raise ValueError("C# package does not declare the MIT license")
    elif not values.get("licenseUrl", "").endswith("/MIT"):
        raise ValueError("C# package does not declare the MIT license")
    return version


def _consumer(root: Path, version: str, source: Path, program: Path, expected: str | None) -> None:
    (root / "NuGet.Config").write_text(
        '<?xml version="1.0" encoding="utf-8"?>\n'
        "<configuration><packageSources><clear/>"
        f'<add key="local" value="{escape(str(source))}"/>'
        "</packageSources></configuration>\n",
        encoding="utf-8",
    )
    (root / "Consumer.csproj").write_text(
        '<Project Sdk="Microsoft.NET.Sdk">\n'
        "  <PropertyGroup>\n"
        "    <OutputType>Exe</OutputType>\n"
        "    <TargetFramework>net8.0</TargetFramework>\n"
        "    <ImplicitUsings>enable</ImplicitUsings>\n"
        "    <Nullable>enable</Nullable>\n"
        "    <LangVersion>latest</LangVersion>\n"
        "  </PropertyGroup>\n"
        "  <ItemGroup>\n"
        f'    <PackageReference Include="Praxo.Core" Version="{version}" />\n'
        "  </ItemGroup>\n"
        "</Project>\n",
        encoding="utf-8",
    )
    shutil.copyfile(program, root / "Program.cs")


def main(argv=None):
    parser = argparse.ArgumentParser(description="Test a C# nupkg outside the checkout")
    parser.add_argument("nupkg", type=Path)
    parser.add_argument("--expected-version")
    parser.add_argument("--baseline-nupkg", type=Path)
    parser.add_argument("--dotnet", default=os.environ.get("DOTNET") or shutil.which("dotnet") or "dotnet")
    args = parser.parse_args(argv)
    candidate = args.nupkg.resolve(strict=True)
    baseline = args.baseline_nupkg.resolve(strict=True) if args.baseline_nupkg else None
    if baseline and baseline.read_bytes() == candidate.read_bytes():
        raise ValueError("C# upgrade requires distinct baseline and candidate packages")
    version = _validate(candidate, args.expected_version, REQUIRED_FILES)
    if baseline:
        _validate(baseline, None, BASELINE_FILES)

    env = dict(os.environ)
    env.update(
        DOTNET_CLI_TELEMETRY_OPTOUT="1",
        DOTNET_NOLOGO="1",
        DOTNET_SKIP_FIRST_TIME_EXPERIENCE="1",
    )

    def run(root: Path, expected: str | None) -> str:
        run_env = dict(env)
        if expected:
            run_env["PRAXO_EXPECTED_VERSION"] = expected
        result = subprocess.run(
            [args.dotnet, "run", "-c", "Release"],
            cwd=root,
            env=run_env,
            stdin=subprocess.DEVNULL,
            capture_output=True,
            text=True,
            encoding="utf-8",
            errors="replace",
            timeout=180,
        )
        if result.returncode != 0:
            raise subprocess.CalledProcessError(
                result.returncode,
                [args.dotnet, "run", "-c", "Release"],
                result.stdout,
                result.stderr,
            )
        return (result.stdout or "") + (result.stderr or "")

    with tempfile.TemporaryDirectory(prefix="praxo-csharp-consumer-") as directory:
        root = Path(directory)
        source = root / "packages"
        source.mkdir()
        shutil.copyfile(candidate, source / candidate.name)
        if baseline:
            shutil.copyfile(baseline, source / baseline.name)
        candidate_dir = root / "candidate"
        candidate_dir.mkdir()
        _consumer(candidate_dir, version, source, ROOT / "scripts/release/CSharpArtifactConsumer.cs", args.expected_version)
        candidate_output = run(candidate_dir, version)
        for marker in (
            "nupkg consumer governed allow/deny passed",
            "nupkg consumer config assembly passed",
            "nupkg consumer delegation passed",
        ):
            if marker not in candidate_output:
                raise AssertionError("candidate consumer did not report success: " + marker)
        if baseline:
            baseline_version = _nuspec(baseline, BASELINE_FILES).get("version", "")
            baseline_dir = root / "baseline"
            baseline_dir.mkdir()
            _consumer(
                baseline_dir,
                baseline_version,
                source,
                ROOT / "language/csharp/examples/consumer/Program.cs",
                None,
            )
            baseline_output = run(baseline_dir, None)
            for marker in ("allow: recorded; effects=1", "deny: policy rejected; effects=0"):
                if marker not in baseline_output:
                    raise AssertionError("baseline starter did not pass")

    print("validated nupkg sha256=" + hashlib.sha256(candidate.read_bytes()).hexdigest())
    if baseline:
        print("baseline starter passed; sha256=" + hashlib.sha256(baseline.read_bytes()).hexdigest())


if __name__ == "__main__":
    main()
