from __future__ import annotations

import argparse
import json
from pathlib import Path
import sys

from scripts.validation import spec05_mapping as mapping
from scripts.validation import spec05_propagation as propagation
from scripts.validation import spec05_types as types

ROOT = Path(__file__).resolve().parents[2]
PROPOSAL_DIR = ROOT / "spec" / "proposals" / "0.5.0"
CONTRACT_DIR = ROOT / "spec" / "contract-0.5.0"


def _correlation_op(op: str, data: dict):
    if op == "validate":
        return types.validate(data.get("snapshot"), untrusted=data.get("untrusted", False))
    if op == "start_run":
        return types.start_run(
            data.get("parent"), data.get("run_id"),
            session_id=data.get("session_id"), host=data.get("host"),
        )
    if op == "start_action":
        return types.start_action(data.get("snapshot"), data.get("action_id"))
    if op == "start_attempt":
        return types.start_attempt(data.get("snapshot"), data.get("attempt_id"))
    if op == "authorize_retry":
        return types.authorize_retry(data)
    if op == "resume_run":
        return types.resume_run(
            data.get("previous"), data.get("new_run_id"),
            checkpoint_ref=data.get("checkpoint_ref"),
            relation=data.get("relation", "resume-of"),
            host_scope_ref=data.get("host_scope_ref"),
        )
    if op == "add_causal_link":
        return types.add_causal_link(
            data.get("snapshot"), data.get("link"), untrusted=data.get("untrusted", False),
        )
    if op == "add_domain_ref":
        return types.add_domain_ref(
            data.get("snapshot"), data.get("ref"), untrusted=data.get("untrusted", False),
        )
    if op == "resolve_context":
        return types.resolve_context(
            data.get("explicit"), data.get("ambient"),
            untrusted_explicit=data.get("untrusted_explicit", False),
        )
    if op == "project":
        return types.project(
            data.get("snapshot"),
            include_scope_ref=data.get("include_scope_ref", False),
            include_domain_refs=data.get("include_domain_refs", False),
        )
    return None


def _propagation_op(op: str, data):
    if op == "validate_traceparent":
        return propagation.validate_traceparent(data)
    if op == "format_traceparent":
        return propagation.format_traceparent(
            data.get("trace_id"), data.get("span_id"), data.get("flags", "01"),
        )
    if op == "validate_tracestate":
        return propagation.validate_tracestate(data)
    if op == "encode_observation":
        return propagation.encode_observation(
            trace_id=data.get("trace_id"), span_id=data.get("span_id"),
            flags=data.get("flags", "01"), tracestate=data.get("tracestate"),
            traceparent=data.get("traceparent"),
        )
    if op == "decode_observation":
        return propagation.decode_observation(data)
    if op == "encode_envelope":
        return propagation.encode_envelope(data.get("snapshot"))
    if op == "decode_envelope":
        return propagation.decode_envelope(data)
    if op == "encode_worker":
        return propagation.encode_worker(data.get("snapshot"))
    if op == "decode_worker":
        return propagation.decode_worker(data.get("payload"))
    if op == "encode_mcp_meta":
        return propagation.encode_mcp_meta(data.get("snapshot"))
    if op == "decode_mcp_meta":
        return propagation.decode_mcp_meta(data)
    if op == "adopt_worker_context":
        return propagation.adopt_worker_context(
            data.get("payload"), data.get("local_run_id"),
            session_id=data.get("session_id"), host_scope_ref=data.get("host_scope_ref"),
        )
    if op == "adopt_mcp_context":
        return propagation.adopt_mcp_context(
            data.get("meta"), data.get("local_run_id"),
            session_id=data.get("session_id"), host_scope_ref=data.get("host_scope_ref"),
        )
    if op == "map_ref":
        return mapping.map_ref(
            data.get("product"), data.get("kind"), data.get("record"),
            trusted=data.get("trusted", False),
        )
    if op == "map_nomivela_evidence":
        return mapping.map_nomivela_evidence(data.get("record"))
    if op == "map_eidovela_context":
        return mapping.map_eidovela_context(data.get("record"), data.get("profile"))
    if op == "map_symbivela_record":
        return mapping.map_symbivela_record(data.get("record"))
    if op == "map_rheovela_record":
        return mapping.map_rheovela_record(data.get("record"))
    if op == "map_aegivela_record":
        return mapping.map_aegivela_record(data.get("record"))
    if op == "map_harmovela_envelope":
        return mapping.map_harmovela_envelope(data.get("record"))
    if op == "map_ontovela_assertion":
        return mapping.map_ontovela_assertion(data.get("record"))
    if op == "map_ontovela_effect":
        return mapping.map_ontovela_effect(data.get("record"))
    if op == "map_kelivela_record":
        return mapping.map_kelivela_record(data.get("record"))
    return None


def execute_case(case: dict) -> dict:
    op = case.get("op")
    data = case.get("input")
    try:
        if op == "validate_traceparent" or op == "validate_tracestate":
            result = _propagation_op(op, data)
            return {"ok": True, "result": result}
        if op in {
            "encode_envelope", "encode_worker", "encode_mcp_meta",
            "adopt_worker_context", "adopt_mcp_context",
        }:
            if not isinstance(data, dict):
                raise types.invalid("vector input must be an object")
        if op in {
            "validate_traceparent", "validate_tracestate", "format_traceparent",
            "encode_observation", "decode_observation", "encode_envelope", "decode_envelope",
            "encode_worker", "decode_worker", "encode_mcp_meta", "decode_mcp_meta",
            "adopt_worker_context", "adopt_mcp_context",
        }:
            result = _propagation_op(op, data)
            return {"ok": True, "result": result}
        if op in {
            "map_ref", "map_nomivela_evidence", "map_eidovela_context", "map_symbivela_record",
            "map_rheovela_record", "map_aegivela_record", "map_harmovela_envelope",
            "map_ontovela_assertion", "map_ontovela_effect", "map_kelivela_record",
        }:
            if not isinstance(data, dict):
                raise types.invalid("vector input must be an object")
            result = _propagation_op(op, data)
            return {"ok": True, "result": result}
        result = _correlation_op(op, data)
        if result is None:
            raise ValueError(f"unknown vector op: {op!r}")
        return {"ok": True, "result": result}
    except types.Spec05Error as error:
        return {"ok": False, "code": error.code}


def run_fixture(fixture: dict, source: str = "<fixture>") -> int:
    if not isinstance(fixture, dict):
        raise ValueError(f"{source}: fixture root must be an object")
    if fixture.get("specVersion") != types.PROFILE["specVersion"]:
        raise ValueError(f"{source}: specVersion mismatch")
    cases = fixture.get("cases")
    if not isinstance(cases, list) or not cases:
        raise ValueError(f"{source}: cases must not be empty")
    seen = set()
    for index, case in enumerate(cases):
        if not isinstance(case, dict):
            raise ValueError(f"{source}: case {index} must be an object")
        case_id = case.get("id")
        if not isinstance(case_id, str) or not case_id:
            raise ValueError(f"{source}: case {index} missing id")
        if case_id in seen:
            raise ValueError(f"{source}: duplicate case id {case_id}")
        seen.add(case_id)
        expected = case.get("expect")
        if not isinstance(expected, dict) or type(expected.get("ok")) is not bool:
            raise ValueError(f"{source}: case {case_id} missing boolean expect.ok")
        if expected["ok"]:
            if set(expected) != {"ok", "result"}:
                raise ValueError(f"{source}: case {case_id} success expect must have ok and result")
        elif (set(expected) != {"ok", "code"}
              or not isinstance(expected["code"], str) or not expected["code"]):
            raise ValueError(f"{source}: case {case_id} failure expect must have ok and code")
        actual = execute_case(case)
        if actual != expected:
            raise AssertionError(
                f"{source}: case {case_id} expected {expected!r}, got {actual!r}"
            )
    return len(cases)


def fixture_paths(directory: Path) -> list[Path]:
    names = ("correlation.json", "propagation.json", "mapping.json", "cor.json")
    return [directory / name for name in names if (directory / name).is_file()]


def default_directory() -> Path:
    if (CONTRACT_DIR / "profile.json").is_file() and fixture_paths(CONTRACT_DIR):
        return CONTRACT_DIR
    return PROPOSAL_DIR


def run_directory(directory: Path) -> int:
    paths = fixture_paths(directory)
    if not paths:
        raise ValueError(f"no 0.5.0 vector files found in {directory}")
    total = 0
    for path in paths:
        fixture = json.loads(path.read_text(encoding="utf-8"))
        total += run_fixture(fixture, path.name)
    return total


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description="Run SPEC 0.5.0 execution correlation vectors")
    parser.add_argument("paths", nargs="*", type=Path)
    args = parser.parse_args(argv)
    try:
        if args.paths:
            total = 0
            for path in args.paths:
                total += run_fixture(json.loads(path.read_text(encoding="utf-8")), str(path))
        else:
            total = run_directory(default_directory())
    except (OSError, ValueError, AssertionError) as error:
        print(f"0.5.0 vector failure: {error}", file=sys.stderr)
        return 1
    print(f"0.5.0 vectors passed: {total}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
