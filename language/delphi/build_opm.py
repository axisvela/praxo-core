from __future__ import annotations

import hashlib
import json
import re
import shutil
import zipfile
import xml.etree.ElementTree as ET
from datetime import date
from pathlib import Path


ROOT = Path(__file__).resolve().parent
BUILD = ROOT / "build" / "opm"
STAGE = BUILD / "PRAXO-CORE"
ZIP_NAME = "PRAXO-CORE.zip"
PACKAGE_NAME = "PRAXO-CORE"
DESCRIPTOR = "praxo_runtime.lpk"


def package_version(root: Path = ROOT) -> str:
    source = (root / "src" / "praxo.pas").read_text(encoding="utf-8")
    match = re.search(r"PraxoSdkVersion\s*=\s*'([^']+)'", source)
    if not match:
        raise SystemExit("PraxoSdkVersion not found")
    return match.group(1)


def validate_package(root: Path, metadata: dict | None = None) -> list[str]:
    version = package_version(root)
    if not re.fullmatch(r"\d+\.\d+\.\d+", version):
        raise ValueError("invalid source version")
    if (root / "VERSION").read_text(encoding="utf-8").strip() != version:
        raise ValueError("source/VERSION mismatch")
    package = ET.parse(root / DESCRIPTOR).getroot().find("Package")
    descriptor_version = package.find("Version")
    full_version = ".".join(descriptor_version.get(key, "0")
                            for key in ("Major", "Minor", "Release", "Build"))
    if full_version != f"{version}.0":
        raise ValueError("source/lpk version mismatch")
    files = package.find("Files")
    items = list(files)
    if files.get("Count") != str(len(items)) or [item.tag for item in items] != [
        f"Item{i}" for i in range(1, len(items) + 1)
    ]:
        raise ValueError("lpk file count/numbering mismatch")
    names = [item.find("Filename").get("Value") for item in items]
    package_name = package.find("Name").get("Value")
    if package_name.lower() != Path(DESCRIPTOR).stem.lower():
        raise ValueError("lpk package name/filename mismatch")
    unit_names = [item.find("UnitName").get("Value").lower() for item in items]
    if package_name.lower() in unit_names:
        raise ValueError("lpk package name collides with a source unit")
    search_paths = package.find("CompilerOptions/SearchPaths")
    if (search_paths is None or
            search_paths.find("OtherUnitFiles") is None or
            "src" not in search_paths.find("OtherUnitFiles").get("Value", "").split(";")):
        raise ValueError("lpk source search path must include src")
    sources = {f"src/{path.name}" for path in (root / "src").glob("praxo*.pas")}
    if len(names) != len(set(names)) or set(names) != sources:
        raise ValueError(f"lpk unit inventory mismatch: {sorted(set(names) ^ sources)}")
    seen = set()
    for item, name in zip(items, names):
        source = (root / name).read_text(encoding="utf-8")
        unit = re.search(r"\bunit\s+(\w+)\s*;", source, re.IGNORECASE)
        if not unit or unit.group(1) != Path(name).stem or item.find("UnitName").get("Value") != unit.group(1):
            raise ValueError(f"lpk unit name mismatch: {name}")
        dependencies = set()
        for clause in re.findall(r"\buses\s+([^;]+);", source, re.IGNORECASE):
            dependencies.update(re.findall(r"\bpraxo\w*\b", clause, re.IGNORECASE))
        if not dependencies <= seen:
            raise ValueError(f"lpk dependency order mismatch: {name}: {sorted(dependencies - seen)}")
        seen.add(unit.group(1))
    if metadata is not None:
        entries = metadata["PackageFiles0"]
        if len(entries) != 1 or entries[0]["Name"] != DESCRIPTOR:
            raise ValueError("JSON package file inventory mismatch")
        if entries[0]["VersionAsString"] != full_version:
            raise ValueError("source/lpk/JSON version mismatch")
    return names


def main() -> None:
    units = validate_package(ROOT)
    version = package_version()
    full_version = f"{version}.0"
    if STAGE.exists():
        shutil.rmtree(STAGE)
    STAGE.mkdir(parents=True)

    (STAGE / "src").mkdir(parents=True, exist_ok=True)
    for source in sorted((ROOT / "src").glob("praxo*.pas")):
        shutil.copy2(source, STAGE / "src" / source.name)
    shutil.copy2(ROOT / DESCRIPTOR, STAGE / DESCRIPTOR)
    shutil.copy2(ROOT / "README.md", STAGE / "README.md")
    shutil.copy2(ROOT / "LICENSE", STAGE / "LICENSE")
    shutil.copy2(ROOT / "VERSION", STAGE / "VERSION")
    sample = ROOT / "examples" / "opm-sample"
    if sample.is_dir():
        shutil.copytree(sample, STAGE / "examples" / "opm-sample")
    api = ROOT / "api" / f"{version}.txt"
    if api.is_file():
        target = STAGE / "api"
        target.mkdir()
        shutil.copy2(api, target / api.name)

    zip_path = BUILD / ZIP_NAME
    if zip_path.exists():
        zip_path.unlink()
    with zipfile.ZipFile(zip_path, "w", compression=zipfile.ZIP_DEFLATED) as archive:
        for path in sorted(STAGE.rglob("*")):
            if path.is_file():
                archive.write(path, path.relative_to(BUILD).as_posix())

    content = zip_path.read_bytes()
    digest = hashlib.md5(content).hexdigest()
    tdatetime = (date.today() - date(1899, 12, 30)).days
    package = {
        "PackageData0": {
            "Name": PACKAGE_NAME,
            "DisplayName": PACKAGE_NAME,
            "Category": "Other",
            "CommunityDescription": (
                "Embeddable MIT agent framework Core for Free Pascal/Lazarus: "
                "tools, policy, events, memory, checkpoints, context, middleware, "
                "and a native agent loop. Not an HTTP user agent, crawler, hosted "
                "service, Go runtime bridge, or provider adapter."
            ),
            "ExternalDependecies": "",
            "OrphanedPackage": 0,
            "RepositoryFileName": ZIP_NAME,
            "RepositoryFileSize": len(content),
            "RepositoryFileHash": digest,
            "RepositoryDate": tdatetime,
            "PackageBaseDir": f"{PACKAGE_NAME}\\/",
            "HomePageURL": "https://axisvela.github.io/praxo-core/languages/delphi/",
            "DownloadURL": "",
            "SVNURL": "",
        },
        "PackageFiles0": [
            {
                "Name": DESCRIPTOR,
                "Description": (
                    "PRAXO-CORE native Free Pascal/Delphi Core with JSON, tool "
                    "calls, JSON Schema subset, plugin manifests, policy, memory, "
                    "checkpoints, context, middleware, events, and an agent loop."
                ),
                "Author": "AxisVela",
                "License": "MIT",
                "RelativeFilePath": "",
                "VersionAsString": full_version,
                "LazCompatibility": "",
                "FPCCompatibility": "3.2.2",
                "SupportedWidgetSet": "",
                "PackageType": 3,
                "DependenciesAsString": "FCL",
            }
        ],
    }
    validate_package(STAGE, package)
    with zipfile.ZipFile(zip_path) as archive:
        archived = archive.namelist()
        staged = [f"{PACKAGE_NAME}/{path.relative_to(STAGE).as_posix()}"
                  for path in STAGE.rglob("*") if path.is_file()]
        if len(archived) != len(set(archived)) or set(archived) != set(staged):
            raise ValueError("ZIP file count/inventory mismatch")
    json_path = BUILD / "PRAXO-CORE.json"
    json_path.write_text(json.dumps(package, indent=2), encoding="utf-8", newline="\n")
    print(f"version={version}")
    print(f"units={len(units)} files={len(archived)}")
    print(f"zip={zip_path} size={len(content)} md5={digest} sha256={hashlib.sha256(content).hexdigest()}")
    print(f"json={json_path} sha256={hashlib.sha256(json_path.read_bytes()).hexdigest()}")


if __name__ == "__main__":
    main()
