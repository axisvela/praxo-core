from __future__ import annotations
import argparse
import json
import os
import re
from dataclasses import dataclass, field
from pathlib import Path
ROOT = Path(__file__).resolve().parents[2]
CLASSES = ("policy_hitl", "run_recovery", "resource_bounds", "external_effects", "path_ssrf_leak", "artifact_ci_license")
LANGUAGES = ("go", "python", "typescript", "java", "rust", "c", "csharp", "powershell", "php", "swift",
             "julia", "r", "haskell", "fortran", "cpp", "dart", "ruby", "matlab", "octave", "perl",
             "delphi", "ocaml", "objc", "elixir", "nim", "v", "d", "erlang", "zig", "lua", "cobol")
SHARED_DIRS = {"matlab": ("matlab-octave-core",), "octave": ("matlab-octave-core",), "powershell": ("csharp/Praxo.Core",)}
SOURCE_EXTENSIONS = {".go", ".py", ".ts", ".js", ".mjs", ".java", ".rs", ".c", ".h", ".cs", ".ps1", ".psm1",
                     ".php", ".swift", ".jl", ".r", ".R", ".hs", ".f90", ".cpp", ".dart", ".rb", ".m", ".pl",
                     ".pm", ".pas", ".ml", ".mli", ".mm", ".ex", ".exs", ".nim", ".v", ".d", ".erl", ".hrl",
                     ".zig", ".lua", ".cob", ".cbl"}
SKIP_DIRS = {".git", ".gradle", ".dart_tool", "_build", "api", "bin", "build", "coverage", "deps", "dist",
             "generated", "node_modules", "obj", "out", "target", "vendor", "zig-cache", "zig-out", "__pycache__"}
TOOL_FILES = {"api-snapshot.py", "api-signatures.py", "api-compare.js", "api-snapshot.js", "api-snapshot.pl",
              "api-snapshot.R", "api-snapshot.jl", "api-snapshot.ps1", "api-snapshot.rb", "api-signatures.pl",
              "run-tests.py", "conformance.py", "packaged-consumer.py", "consumer-test.py", "build_octave_package.py",
              "test_api_snapshot.py"}
REQUIRED_MANIFESTS = {
    "go": ("go.mod",), "python": ("pyproject.toml",), "typescript": ("package.json",), "java": ("pom.xml",),
    "rust": ("Cargo.toml",), "c": ("CMakeLists.txt",), "csharp": ("Praxo.Core/Praxo.Core.csproj",),
    "powershell": ("praxo-core-ps/praxo-core-ps.psd1",), "php": ("composer.json",), "swift": ("Package.swift",),
    "julia": ("Project.toml",), "r": ("DESCRIPTION",), "haskell": ("praxo-core.cabal",),
    "fortran": ("run-tests.py", "PUBLISHING.md"), "cpp": ("CMakeLists.txt",), "dart": ("pubspec.yaml",),
    "ruby": ("praxo-core.gemspec",), "matlab": ("package_toolbox.m",), "octave": ("DESCRIPTION",),
    "perl": ("Makefile.PL",), "delphi": ("praxo_runtime.lpk",), "ocaml": ("run-tests.py", "src/praxo_core.ml"),
    "objc": ("PraxoCore.podspec",), "elixir": ("mix.exs",), "nim": ("praxo_core.nimble",), "v": ("v.mod",),
    "d": ("dub.json",), "erlang": ("rebar.config",), "zig": ("src/praxo.zig",), "lua": (),
    "cobol": ("run-tests.py", "PUBLISHING.md")}
MANIFEST_NAMES = {"package.json", "package-lock.json", "composer.json", "cargo.toml", "cargo.lock", "pom.xml",
                  "go.mod", "go.sum", "pyproject.toml", "manifest.in", "mix.exs", "rebar.config", "project.toml",
                  "description", "pubspec.yaml", "dub.json", "v.mod", "xmake.lua", "cmakelists.txt", "meson.build",
                  "makefile.pl", "dune-project", "build.zig", "manifest"}
MANIFEST_SUFFIXES = (".csproj", ".fsproj", ".gemspec", ".cabal", ".nimble", ".rockspec", ".podspec", ".lpk", ".psd1")
FORBIDDEN_LICENSE = re.compile(r"\b(?:AGPL|GPL-3|GPLv3|GPL-2|GPLv2|LGPL|SSPL|BUSL|EUPL|Commons Clause|Elastic License)\b", re.I)
MIT_MARKER = re.compile(r"MIT License|Permission is hereby granted, free of charge", re.I)
SECRET_SCAN = re.compile(r"BEGIN (?:RSA |EC |OPENSSH |DSA )?PRIVATE KEY|AKIA[0-9A-Z]{16}|ghp_[A-Za-z0-9]{20,}|sk-[A-Za-z0-9]{20,}")
HTTP_CLIENT = re.compile(r"http\.Client\{|http\.NewRequest|urllib\.request|urlopen\(|Net::HTTP|HttpClient|HttpURLConnection|URLSession|Downloads\.request|HTTP::Tiny|curl_easy_|system2\(\"curl\"|io\.popen\(|http\.request\(|:httpc\.request|praxo\.transport\.http_default|java_request|fetch\(|requests\.|WinHttp|HTTPClient", re.I)
RISK_TLS_OFF = re.compile(r"InsecureSkipVerify\s*:\s*true|verify\s*=\s*False|verify_ssl\s*=\s*False|CERT_NONE|rejectUnauthorized\s*:\s*false|ssl\._create_unverified_context|verify_peer\s*=\s*false|VerifyPeer\s*=\s*false|VERIFYPEER\s*,\s*0|SSL_VERIFY_NONE|CURLOPT_SSL_VERIFYPEER.{0,12}0|--insecure", re.I)
RISK_REDIRECT = re.compile(r"follow_redirects\s*=\s*True|allow_redirects\s*=\s*True|followRedirects?\s*[:=]\s*true|Redirect\.(?:NORMAL|ALWAYS)|max_redirects\s*[=:]\s*[1-9]|max_redirect.{0,8}=>\s*[1-9]|--location\b|\"-L\"", re.I)
RISK_POLICY_TRUTHY = re.compile(r"decision\.get\(\s*[\"']allowed[\"']\s*(?:,|\))|allowed\s*\|\|\s*true|if\s+decision\s*:|if\s+not\s+decision\s*:|if\s*\(\s*decision\s*\)", re.I)
RISK_POLICY_SWALLOW = re.compile(r"except[^\n]*(?:policy|Policy)[^\n]*:\s*pass|catch\s*\([^)]*(?:Policy|policy)[^)]*\)\s*\{\s*\}")
RISK_UNBOUNDED_READ = re.compile(r"io\.ReadAll\(\s*(?:resp|response|res|httpResponse)[A-Za-z0-9_]*\.Body\s*\)|(?:resp|response|http_response|httpResponse)\.read\(\s*\)|(?:resp|response|http_response)\.Body\.read\(\s*\)", re.I)
RISK_SECRET_LOG = re.compile(r"\b(?:log(?:ger|ging)?|console\.log|print|puts|writeln|Write-Host|Write-Output|fmt\.Print\w*|System\.out\.print\w*|echo)\b[^\n;]{0,100}(?:\$\{?(?:token|secret|password|api[_-]?key|authorization)\b|\{\s*(?:token|secret|password|api[_-]?key|authorization)\s*\}|(?:\+\s*|,\s*)(?:self\.)?(?:api_key|token|secret|password|authorization)\b)", re.I)
PATTERNS = {
    "strict_decision": re.compile(r"invalid (?:authorization )?decision|invalid decision|invalid policy decision|is_boolean|isBoolean|typeof allowed|type\(.*allowed\)|islogical\(.*allowed|isinstance\(.*bool|is_bool|isBool|allowed isa Bool|allowed is Bool|decision\.allowed == true|bool\s+allowed\b|boolean\s+allowed\b|allowed\s*:\s*(?:bool|boolean|Boolean|Bool|LOGICAL)|Allowed\s*:\s*Boolean|decisionAllowed\s*::\s*Bool|::\s*allowed\s*=\s*\.false\.|px-pol-allowed|AGENT_POLICY_DENIED|allowed\*\s*:\s*bool", re.I | re.S),
    "final_reauth": re.compile(r"final[-_ ]?(?:tool[-_ ]?)?(?:re)?authoriz|reauthoriz|final.{0,20}authoriz|authorize\(final|final_action|finalAction", re.I),
    "approval_snapshot": re.compile(r"approval.{0,30}snapshot|snapshot.{0,30}approval|arguments changed after approval|ensureApproval|ensure_approval|approval.{0,20}unchanged|interruptApproval|approval_snapshot|checkApproval|ApprovalCall|approval.*edit|edit.*approval", re.I),
    "fail_closed": re.compile(r"invalid authorization decision|invalid decision|POLICY_ERROR|PolicyError|policy backend failed|policy backend unavailable|AGENT_POLICY_FAILED|AGENT_POLICY_DENIED|fail.{0,10}closed", re.I),
    "inherit_policy": re.compile(r"(?:parent|child|inherit\w*|delegat\w*).{0,50}policy|policy.{0,50}(?:parent|child|inherit\w*|delegat\w*)", re.I),
    "run_id": re.compile(r"run[_-]?id|RunID|runId|session[_-]?id|SessionID|sessionId", re.I),
    "isolation": re.compile(r"concurrent|parallel.{0,20}run|isolation|two runs|per[-_ ]?run|separate run|isolated run|run isolation|independent run", re.I),
    "id_gen": re.compile(r"uuid|randomUUID|uuid4|runSequence|run_sequence|_runSequence|sequence\.Add|atomicOp|unique.{0,20}id|duplicate.{0,30}(?:run|session|id)|collision|run-\$\{|run-\{?%|new.*run.*id|generate.*id", re.I),
    "checkpoint": re.compile(r"checkpoint", re.I),
    "resume": re.compile(r"resume.{0,50}(?:authority|policy|grant|auth|reauthoriz)|resume[-_ ]?of|resumeOf|ResumeRun|mint a new run|new runId|resume.*correlation", re.I),
    "bounded_retry": re.compile(r"max[_A-Za-z]?(?:retr|attempt|step|repair)|retry.{0,20}(?:limit|max|attempt|budget)|attempt.{0,20}(?:max|limit)|RetryPolicy|ToolRetry|max_steps|maxSteps|maxRepairs|max_repairs|max_steps_ceiling", re.I),
    "http_positive": re.compile(r"http_budget|HttpResponseBudget|HttpResponseReader|readBounded|read_bounded|BoundedReader|LimitReader|DEFAULT_LIMIT|RESPONSE_LIMIT|STREAM_LIMIT|max_size|maxSize|maxBytes|max_bytes|max-filesize|max_filesize|bodyLimit|body_limit|Content-Length|content-length|response exceeds size|exceeds size limit|BoundedOutput|requireResponseBudget|HTTP_RESPONSE_LIMIT|HTTP_STREAM_LIMIT", re.I),
    "timeout": re.compile(r"timeout|deadline", re.I),
    "queue_bound": re.compile(r"max[_A-Za-z]?(?:workers|queue|concurrent|parallel|connections)|queue.{0,20}(?:limit|capacity|max|bound)|semaphore|bounded|concurrency.{0,15}limit|maxConcurrent|queueCapacity|MAX_WORKERS|worker.{0,20}limit|max_queue", re.I),
    "concurrency": re.compile(r"\bthread|\basync\b|goroutine|spawn|\bTask<|Future|promise|\bworker\b|\bqueue\b|Promise|channel|pthread|std::thread|Thread\.", re.I),
    "cleanup": re.compile(r"close\(|Close\(|defer .*Close|finally|dispose|shutdown|terminate|free\(|Destroy|disconnect|cleanup|release", re.I),
    "effect_certainty": re.compile(r"effect[_-]?certainty|effectCertainty|EffectCertainty|effect[_-]?verified|pre[_-]?effect|retryAuthorized|retry_authorized|retry_safe|EFFECT_UNKNOWN|EffectUnknown", re.I),
    "retry_auth": re.compile(r"retryAuthorized|retry_authorized|retry_safe|retry.{0,30}authoriz|authoriz.{0,30}retry", re.I),
    "idempotency": re.compile(r"idempot|dedup|effect[-_ ]?key|operation[-_ ]?id", re.I),
    "reconcile": re.compile(r"reconcil", re.I),
    "path_contain": re.compile(r"PathChecker|PathGrant|path_allowed|pathAllowed|px-pol-allowed|path-normalize|EvalSymlinks|realpath|canonicalize|toRealPath|realPathFileAlloc|weakly_canonical|canonicalExistingPath|realpathSync|resolvePath|resolve_path", re.I),
    "redirect_policy": re.compile(r"CheckRedirect|sameOriginRedirect|rejectCrossOrigin|Redirect\.NEVER|AllowAutoRedirect\s*=\s*false|followRedirects\s*=\s*false|follow_location.{0,10}0|max_redirect.{0,10}(?:0|=>\s*0)|autoredirect.{0,10}false|AllowRedirect\s*:=\s*False|allow_redirect\s*=\s*false|redirect_behavior\s*=\s*\.unhandled|redirect.{0,6}[\"']manual[\"']|_OriginBoundRedirectHandler|cross-origin|same-origin|sameOrigin|redirect.{0,20}(?:reject|refus|never)|setInstanceFollowRedirects\(false\)|willPerformHTTPRedirection|FOLLOWLOCATION.{0,12}false|REDIRECT_REFUSING", re.I),
    "tls_positive": re.compile(r"https://|use_ssl|uri\.scheme|tls|ssl\.|SSL|CERT_REQUIRED|TLSClientConfig|verify_peer|verifyPeer|set_verify|curl", re.I),
    "redaction": re.compile(r"redact|sanitiz|mask|\[REDACTED\]|scrub", re.I),
    "origin_allow": re.compile(r"allowlist|allowList|allowedHosts|allowed_hosts|same-origin|cross-origin|origin_of|originOf|trusted.{0,15}url|scheme.{0,15}https|https.{0,15}scheme|loopback|base URL is required|base_url.*required", re.I),
    "negative_control": re.compile(r"deny|denied|zero.{0,15}effect|no effect|without effect|reject", re.I),
    "allow_control": re.compile(r"allow|allowed|permit", re.I),
}
@dataclass
class Source:
    rel: str; text: str
@dataclass
class RuleResult:
    status: str; evidence: list = field(default_factory=list); findings: list = field(default_factory=list)
@dataclass
class Context:
    root: Path; lang: str; impl: list; tests: list; base: Path; cache: object
class TextCache:
    def __init__(self): self._cache = {}
    def read(self, path):
        if path not in self._cache:
            try:
                self._cache[path] = path.read_text(encoding="utf-8", errors="ignore")
            except OSError:
                self._cache[path] = ""
        return self._cache[path]
def _line(text, index): return text.count("\n", 0, index) + 1
def _snippet(text, index):
    start = text.rfind("\n", 0, index) + 1
    end = text.find("\n", index)
    return text[start:end if end != -1 else len(text)].strip()[:160]
def _first(rx, sources):
    for src in sources:
        match = rx.search(src.text)
        if match:
            return src, _line(src.text, match.start()), _snippet(src.text, match.start())
    return None
def _ev(hit): return f"{hit[0].rel}:{hit[1]}: {hit[2]}" if hit else None
def _mk(sev, cls, lang, path, line, msg, text): return {"severity": sev, "class": cls, "language": lang, "path": path, "line": line, "message": msg, "text": text}
def _findings(rx, sources, cls, lang, message, severity="confirmed", limit=5):
    out = []
    for src in sources:
        for match in rx.finditer(src.text):
            out.append(_mk(severity, cls, lang, src.rel, _line(src.text, match.start()), message, _snippet(src.text, match.start())))
            if len(out) >= limit:
                return out
    return out
def _classify(path, root):
    rel = path.relative_to(root).as_posix()
    parts = [part.lower() for part in path.relative_to(root).parts]
    name = path.name.lower()
    if any(part in {"test", "tests", "spec", "praxo.tests", "praxoconformance"} for part in parts[:-1]):
        return "test"
    if re.search(r"^test_|_test\.|\.test\.|tests?\.(?:cs|java|d|m|exs|erl)|_tests\.d$", name):
        return "test"
    if "praxo.tests" in rel.lower() or "praxoconformance" in rel.lower():
        return "test"
    if any(part in {"examples", "example", "tutorial", "application"} for part in parts[:-1]):
        return "example"
    if any(part in {"conformance", "tool", "spec04suite"} for part in parts[:-1]):
        return "tool"
    return "tool" if path.name in TOOL_FILES else "impl"
def _context(root, lang, cache):
    base = root / "language" / lang
    bases = [base] + [root / "language" / extra for extra in SHARED_DIRS.get(lang, ())]
    impl, tests = [], []
    for directory in bases:
        if not directory.is_dir():
            continue
        for walk, dirs, files in os.walk(directory):
            dirs[:] = sorted(d for d in dirs if d.lower() not in SKIP_DIRS)
            for filename in sorted(files):
                path = Path(walk) / filename
                if path.suffix.lower() not in SOURCE_EXTENSIONS:
                    continue
                kind = _classify(path, root)
                if kind in {"impl", "test"}:
                    src = Source(path.relative_to(root).as_posix(), cache.read(path))
                    (impl if kind == "impl" else tests).append(src)
    return Context(root, lang, sorted(impl, key=lambda s: s.rel), sorted(tests, key=lambda s: s.rel), base, cache)
def _simple(ctx, key, pools=("impl",), msg=None):
    for pool in pools:
        hit = _first(PATTERNS[key], getattr(ctx, pool))
        if hit:
            return RuleResult("PASS", [_ev(hit)])
    return RuleResult("UNVERIFIED", [msg or f"no {key} marker in {'/'.join(pools)}"])
def _simple_rule(key, pools=("impl",), default_msg=None): return lambda ctx: _simple(ctx, key, pools, default_msg)

__all__ = [name for name in list(globals()) if not name.startswith("__") and name != "annotations"]
