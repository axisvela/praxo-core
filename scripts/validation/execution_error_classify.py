"""Reference classifier for the candidate execution error catalog.

This module is a proposal-stage reference. It implements the catalog cause
rules so the language-neutral vectors in ``spec/proposals`` can be exercised
before any SDK activates the contract. It is not an active wire schema, public
`pkg/` API, or evidence that a declared SDK implements the mapping.
"""


class ClassificationError(ValueError):
    pass


def _index(catalog):
    codes = {row["code"]: row for row in catalog["codes"]}
    boundaries = {row["boundary"]: row for row in catalog["boundaries"]}
    return codes, boundaries


def _operation(codes, code, operation):
    allowed = codes[code]["operations"]
    if operation is None:
        if len(allowed) != 1:
            raise ClassificationError("owning operation required")
        return allowed[0]
    if operation not in allowed:
        raise ClassificationError(f"operation {operation!r} not declared for {code}")
    return operation


def _result(catalog, code, operation):
    codes, _ = _index(catalog)
    if code not in codes:
        raise ClassificationError(f"unknown code {code!r}")
    return {
        "code": code,
        "category": codes[code]["category"],
        "operation": _operation(codes, code, operation),
    }


def _fallback(catalog, item):
    codes, boundaries = _index(catalog)
    name = item.get("boundary")
    if name not in boundaries:
        raise ClassificationError(f"unknown boundary {name!r}")
    row = boundaries[name]
    if name in {"cancel", "deadline", "abort"}:
        raise ClassificationError("execution context or trusted classification required")
    return _result(catalog, row["code"], item.get("operation") or row["operation"])


def _known(catalog, item):
    code = item.get("knownCode")
    if not code:
        raise ClassificationError("missing knownCode for known error")
    _, boundaries = _index(catalog)
    codes = {row["code"]: row for row in catalog["codes"]}
    if code not in codes:
        raise ClassificationError(f"unknown code {code!r}")
    operation = item.get("operation")
    if operation is None:
        boundary = boundaries.get(item.get("boundary"))
        if boundary is not None and boundary["code"] == code and boundary["operation"] in codes[code]["operations"]:
            operation = boundary["operation"]
    return _result(catalog, code, operation)


def classify(catalog, item):
    """Return the candidate classification for one failure description."""
    if "primary" in item:
        return classify(catalog, item["primary"])
    failure = item.get("failure")
    if failure in {"known-framework-code", "middleware-forward"}:
        return _known(catalog, item)
    if failure in {"unclassified", "callback-own"}:
        return _fallback(catalog, item)
    if failure == "native-cancellation":
        if item.get("legacyAbort"):
            return _result(catalog, "AGENT_ABORTED", item.get("operation"))
        if item.get("executionAcceptsCancellation"):
            return _result(catalog, "AGENT_CANCELLED", item.get("operation") or _fallback_operation(catalog, item))
        return _fallback(catalog, item)
    if failure == "native-deadline":
        if item.get("deadlineOwnedByExecution"):
            return _result(catalog, "AGENT_DEADLINE_EXCEEDED", item.get("operation") or _fallback_operation(catalog, item))
        return _fallback(catalog, item)
    if failure == "generic-timeout":
        return _fallback(catalog, item)
    if failure == "unknown-remote-code":
        return _result(catalog, "EXECUTION_INTERNAL", "run.execute")
    raise ClassificationError(f"unknown failure kind {failure!r}")


def _fallback_operation(catalog, item):
    _, boundaries = _index(catalog)
    name = item.get("boundary")
    if name not in boundaries:
        raise ClassificationError(f"unknown boundary {name!r}")
    return boundaries[name]["operation"]


def project(catalog, classification):
    """Apply the candidate default projection allowlist."""
    projection = catalog["projection"]
    validated = _result(catalog, classification["code"], classification["operation"])
    if classification["category"] != validated["category"]:
        raise ClassificationError("category mismatch")
    return {field: validated[field] for field in projection["defaultFields"]}
