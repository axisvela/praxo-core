package.path = table.concat({
  "language/lua/?.lua", "language/lua/?/init.lua", "./?.lua", "./?/init.lua", package.path,
}, ";")

local support = require("tests.contract04_support")
local governance = require("praxo.contract04.governance")
local js = require("praxo.contract04.json_strict")

local check = support.check

local fixture = support.read_json(
  support.find_file("spec/contract-0.4.0/governance.json")
)
check(fixture.status == "active" and fixture.targetSpecVersion == "0.4.0",
  "governance proposal metadata")

local common = governance.common_vectors(fixture)
check(#common == 11, "expected 11 common governance vectors, got " .. #common)
for _, vector in ipairs(common) do
  check(vector.requiresSeam == nil, "common vector must not require seam")
end

local report = governance.run_common_vectors(fixture)
check(#report.passed == 11 and #report.failures == 0, "all 11 common vectors pass")

local evaluated = governance.evaluate_fixture(fixture)
check(#evaluated.passed == 11, "evaluate_fixture passed count")
local expected_skipped = {}
for _, vector in ipairs(fixture.vectors) do
  if vector.scope ~= "common" then
    expected_skipped[#expected_skipped + 1] = vector.id
  end
end
table.sort(expected_skipped)
table.sort(evaluated.skipped)
check(js.deep_equal(evaluated.skipped, expected_skipped), "non-common seams skipped explicitly")
for _, skipped in ipairs(evaluated.skipped) do
  check(not js.deep_equal(report.passed, { skipped }), "skipped vector counted as pass")
end
check(#governance.SUPPORTED_SEAMS == 0, "lua does not declare Go on-tool-call seam")
check(governance.SEAM_REASON["on-tool-call"] ~= nil, "unsupported seam reason documented")

for _, vector in ipairs(common) do
  local result = governance.run_vector(vector)
  local problems = governance.vector_problems(vector, result)
  check(#problems == 0, "vector " .. vector.id .. " failed: " .. table.concat(problems, "; "))
  local tampered = js.deep_copy(vector)
  tampered.expect = { error = false, toolInvocations = 99 }
  if result.error ~= nil or #result.invocations ~= 99 then
    local detected = governance.vector_problems(tampered, result)
    check(#detected > 0, "negative control did not detect wrong expectation")
  end
end

local final_denied = nil
for _, vector in ipairs(common) do
  if vector.id == "governance.final-reauthorization-denied" then final_denied = vector end
end
local denied_result = governance.run_vector(final_denied)
check(#denied_result.invocations == 0, "final argument patch executed tool")
check(type(denied_result.error) == "table" and denied_result.error.code == "AGENT_POLICY_DENIED",
  "final argument patch missed policy denial")

local unmodified = nil
for _, vector in ipairs(common) do
  if vector.id == "governance.unmodified-approval-executes-once" then unmodified = vector end
end
local approved = governance.run_vector(unmodified)
check(#approved.invocations == 1 and approved.error == nil, "unmodified approval did not execute once")
check(js.deep_equal(approved.events,
  { "run.started", "tool.interrupt", "tool.call", "run.completed" }),
  "approval event sequence")

print("lua contract04 governance tests passed")
