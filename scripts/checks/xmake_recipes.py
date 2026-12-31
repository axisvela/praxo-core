from __future__ import annotations

import hashlib
import re
from pathlib import Path

PATCH_CALL = re.compile(
    r'add_patches\(\s*"([^"]+)"\s*,\s*"([^"]+)"\s*,\s*"([0-9a-fA-F]{64})"'
)


def check_xmake_patches(root: Path, errors: list[str]) -> None:
    packages = root / "packaging/xmake/packages"
    if not packages.is_dir():
        return
    for recipe in sorted(packages.glob("**/xmake.lua")):
        text = recipe.read_text(encoding="utf-8")
        for match in PATCH_CALL.finditer(text):
            version, relative, expected = match.groups()
            patch = recipe.parent / relative
            if not patch.is_file():
                errors.append(f"{recipe}: patch for {version} is missing: {relative}")
                continue
            digest = hashlib.sha256(patch.read_bytes().replace(b"\r\n", b"\n")).hexdigest()
            if digest != expected.lower():
                errors.append(
                    f"{patch}: sha256 {digest} does not match recipe {expected.lower()}"
                )
