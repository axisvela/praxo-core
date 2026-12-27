"""Verify ordinary provider Skill trust surfaces across Core implementations."""

from __future__ import annotations

import os
from pathlib import Path
import re

ROOT = Path(__file__).resolve().parents[2]
SOURCE_EXTENSIONS = {
    ".c", ".cc", ".clj", ".cob", ".cbl", ".cpp", ".cpy", ".cs", ".d", ".dart",
    ".erl", ".ex", ".exs", ".f90", ".f95", ".fs", ".fsx", ".go", ".groovy", ".h",
    ".hpp", ".hrl", ".java", ".jl", ".js", ".kt", ".lisp", ".lua", ".m", ".ml",
    ".mli", ".mm", ".mjs", ".nim", ".pas", ".php", ".pl", ".pm", ".ps1", ".psm1",
    ".py", ".r", ".R", ".rb", ".rs", ".scala", ".sh", ".swift", ".tcl", ".ts",
    ".tsx", ".v", ".vb", ".zig",
}
SKIP_DIRS = {
    ".git", ".gradle", ".idea", ".venv", "_build", "api", "application", "bin",
    "build", "cargo", "coverage", "dart_tool", "deps", "dist", "doc", "docs",
    "examples", "generated", "node_modules", "obj", "out", "stack-work", "target",
    "tutorial", "tutorials", "vendor", "zig-cache", "zig-out",
}
GO_REQUIRED = {
    "language/go/pkg/agent/skill_trust.go": (
        "SkillApproval", "SkillTrust", "SkillDigest", "praxo.skill-data/v1",
    ),
    "language/go/pkg/agent/agent.go": (
        "approvedSkill", "untrustedSkillMessage", "LegacyPromoteUnapproved",
    ),
    "language/go/pkg/agent/options.go": ("SkillTrust",),
    "language/go/pkg/agent/snapshot.go": ("cloneSkillTrust",),
}
PROVIDER_SKILL = re.compile(
    r"SkillProvider|SkillTrust|SkillDigest|SkillsLimit|praxo\.skill-data/v1|LegacyPromoteUnapproved"
)
SKILL_INSTALL_PARSERS = {
    "language/c/src/toolcall.c",
    "language/go/pkg/toolcall/toolcall.go",
    "language/java/src/main/java/com/axisvela/praxo/toolcall/ToolCalls.java",
    "language/python/praxo/toolcall.py",
    "language/rust/src/toolcall.rs",
    "language/typescript/src/toolcall.ts",
}


def _skipped_directory(name: str) -> bool:
    lower = name.lower()
    return lower in SKIP_DIRS or lower in {"test", "tests"} or lower.endswith(".tests")


def _source_files(root: Path):
    language_root = root / "language"
    if not language_root.is_dir():
        return
    for directory, child_dirs, filenames in os.walk(language_root):
        child_dirs[:] = sorted(name for name in child_dirs if not _skipped_directory(name))
        for filename in sorted(filenames):
            path = Path(directory) / filename
            if path.suffix not in SOURCE_EXTENSIONS:
                continue
            name = filename.lower()
            stem = path.stem.lower()
            if (stem.startswith("test_") or stem.endswith("_test") or ".test" in name
                    or stem.endswith(("test", "tests"))):
                continue
            yield path


def check(root: Path = ROOT) -> None:
    errors: list[str] = []
    for relative, required in GO_REQUIRED.items():
        path = root / relative
        if not path.is_file():
            errors.append(f"missing Go Skill trust source: {relative}")
            continue
        text = path.read_text(encoding="utf-8")
        for marker in required:
            if marker not in text:
                errors.append(f"{relative}: missing {marker}")
    seen_parsers: set[str] = set()
    for path in _source_files(root):
        relative = path.relative_to(root).as_posix()
        try:
            text = path.read_text(encoding="utf-8")
        except UnicodeDecodeError:
            continue
        if not relative.startswith("language/go/"):
            match = PROVIDER_SKILL.search(text)
            if match:
                errors.append(f"{relative}: provider Skill marker outside Go: {match.group(0)}")
        if "skill.install" in text.replace("\\", "").lower():
            seen_parsers.add(relative)
            if relative not in SKILL_INSTALL_PARSERS:
                errors.append(f"{relative}: skill.install syntax outside allowed tool-call parsers")
    for relative in sorted(SKILL_INSTALL_PARSERS - seen_parsers):
        errors.append(f"{relative}: expected tool-call skill.install parser not found")
    if errors:
        raise ValueError("; ".join(errors))


if __name__ == "__main__":
    check(ROOT)
    print(
        "skill trust surface checked: Go provider Skill trust present; "
        "other implementations have no provider Skill injection markers; "
        "skill.install parsing remains limited to tool-call parsers"
    )
