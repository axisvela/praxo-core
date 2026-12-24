from copy import deepcopy
import math

from scripts.validation.portable_config import validate


def finite(value) -> bool:
    if isinstance(value, float):
        return math.isfinite(value)
    if isinstance(value, dict):
        return all(finite(item) for item in value.values())
    if isinstance(value, list):
        return all(finite(item) for item in value)
    return True


def evaluate(fixture: dict, case: dict) -> dict:
    document = deepcopy(fixture["document"])
    server = document["mcpServers"][0]
    if "required" in case:
        server["required"] = case["required"]
    if "inlineCommand" in case:
        server["command"] = case["inlineCommand"]
    result = {"decision": "accepted", "skipped": []}
    if not finite(document) or validate(document):
        return result | {"decision": "schema-denied"}
    if document["contractVersion"] != case.get("installedContract", "0.4.0"):
        return result | {"decision": "contract-denied"}
    supported = set(case.get("hostCapabilities", ["final-tool-reauthorization"]))
    if not set(document["agent"].get("requirements", [])) <= supported:
        return result | {"decision": "capability-denied"}
    binding = deepcopy(fixture["binding"])
    mode = case["bindings"]
    if mode == "absent":
        if server.get("required", True):
            return result | {"decision": "binding-denied"}
        return result | {"skipped": [server["id"]]}
    if mode == "mismatched":
        binding["binding"] = "mcp.other.v1"
    elif mode == "missing-capability":
        binding["capabilities"] = ["tools.list"]
    elif mode != "matching":
        raise ValueError("unknown specification binding scenario")
    if (
        binding["id"] != server["id"]
        or binding["binding"] != server["binding"]
        or not set(server.get("capabilities", [])) <= set(binding["capabilities"])
    ):
        return result | {"decision": "binding-denied"}
    return result
