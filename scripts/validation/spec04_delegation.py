from __future__ import annotations

from copy import deepcopy


UNITS = {"childRuns", "modelCalls", "toolCalls"}
MAX_INTEGER = 2147483647


def integer(value) -> bool:
    return type(value) is int and 0 <= value <= MAX_INTEGER


class DelegationModel:
    def __init__(self, root: dict):
        limits = root.get("limits", {})
        if set(limits) != UNITS or not all(integer(value) for value in limits.values()):
            raise ValueError("invalid explicit budget")
        if not integer(root.get("maxDepth")):
            raise ValueError("invalid explicit depth")
        self.limits = dict(limits)
        self.max_depth = root["maxDepth"]
        self.consumed = dict.fromkeys(UNITS, 0)
        self.reservations: dict[str, dict] = {}
        self.used_reservations: set[str] = set()
        self.effects = 0
        self.nodes = {
            "root": {
                "depth": 0,
                "tools": frozenset(root["tools"]) & frozenset(root["ceiling"]),
                "delegable": frozenset(root["delegable"]),
                "denied": frozenset(root.get("deniedTools", [])),
                "policyError": root.get("policyError", False),
                "cancelled": False,
                "parent": None,
            }
        }

    def available(self, unit: str) -> bool:
        held = sum(item["unit"] == unit for item in self.reservations.values())
        return self.consumed[unit] + held < self.limits[unit]

    def launch(self, step: dict) -> str:
        if set(step) & {"depth", "maxDepth", "limits", "ledger", "allowNoPolicy", "policy"}:
            return "reset-denied"
        parent = self.nodes.get(step["parent"])
        if parent is None:
            return "parent-denied"
        if parent["cancelled"]:
            return "cancelled"
        if step["id"] in self.nodes:
            return "identity-denied"
        if parent["depth"] + 1 > self.max_depth:
            return "depth-denied"
        tools = frozenset(step["tools"])
        if not tools <= parent["tools"] & parent["delegable"]:
            return "scope-denied"
        if not self.available("childRuns"):
            return "budget-denied"
        self.consumed["childRuns"] += 1
        self.nodes[step["id"]] = {
            "depth": parent["depth"] + 1,
            "tools": tools,
            "delegable": tools & parent["delegable"],
            "denied": parent["denied"] | frozenset(step.get("deniedTools", [])),
            "policyError": parent["policyError"],
            "cancelled": False,
            "parent": step["parent"],
        }
        return "admitted"

    def authorize(self, step: dict) -> str | None:
        node = self.nodes.get(step["id"])
        if node is None:
            return "parent-denied"
        if node["cancelled"]:
            return "cancelled"
        unit = step["unit"]
        if unit not in {"modelCalls", "toolCalls"}:
            return "unit-denied"
        if unit == "toolCalls" and step.get("tool") not in node["tools"]:
            return "scope-denied"
        if node["policyError"]:
            return "policy-error"
        if unit == "toolCalls" and step.get("tool") in node["denied"]:
            return "policy-denied"
        return None

    def reserve(self, step: dict) -> str:
        denied = self.authorize(step)
        if denied:
            return denied
        key = step["reservation"]
        if key in self.used_reservations:
            return "reservation-denied"
        if not self.available(step["unit"]):
            return "budget-denied"
        self.reservations[key] = deepcopy(step)
        self.used_reservations.add(key)
        return "reserved"

    def dispatch(self, step: dict) -> str:
        saved = self.reservations.pop(step["reservation"], None)
        if saved is None:
            return "reservation-denied"
        denied = self.authorize(saved)
        if denied:
            return denied
        self.consumed[saved["unit"]] += 1
        self.effects += saved["unit"] == "toolCalls"
        return "dispatched"

    def cancel(self, step: dict) -> str:
        if step["id"] not in self.nodes:
            return "parent-denied"
        pending = [step["id"]]
        while pending:
            key = pending.pop()
            self.nodes[key]["cancelled"] = True
            pending.extend(name for name, node in self.nodes.items() if node["parent"] == key)
        self.reservations = {
            key: value for key, value in self.reservations.items()
            if not self.nodes[value["id"]]["cancelled"]
        }
        return "cancelled"

    def apply(self, step: dict) -> str:
        op = step["op"]
        if op == "launch":
            return self.launch(step)
        if op == "cancel":
            return self.cancel(step)
        if op == "reserve":
            return self.reserve(step)
        if op == "dispatch":
            return self.dispatch(step)
        if op == "release":
            return "released" if self.reservations.pop(step["reservation"], None) else "reservation-denied"
        if op == "call":
            call = dict(step, reservation=f"call-{len(self.used_reservations)}")
            result = self.reserve(call)
            return self.dispatch(call) if result == "reserved" else result
        raise ValueError("unknown specification operation")


def evaluate(root: dict, case: dict) -> dict:
    model = DelegationModel(deepcopy(root) | deepcopy(case.get("root", {})))
    outcomes = [model.apply(step) for step in case["steps"]]
    return {"outcomes": outcomes, "effects": model.effects, "consumed": model.consumed}
