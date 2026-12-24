import os
import re


def select_baseline(default: str, go: bool = False) -> str:
    selected = os.environ.get("PRAXO_UPGRADE_BASELINE", default)
    if not re.fullmatch(r"v?\d+\.\d+\.\d+", selected):
        raise ValueError("PRAXO_UPGRADE_BASELINE must be an exact release version")
    return ("v" if go else "") + selected.removeprefix("v")
