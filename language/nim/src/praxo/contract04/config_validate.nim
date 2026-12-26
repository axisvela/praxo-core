import std/[algorithm, json, sets, strutils]

import ./config_schema
import ./json_strict

proc stageOrder04(stage: string): int =
  case stage
  of "parse": 0
  of "schema": 1
  of "semantics": 2
  of "binding": 3
  of "assembly": 3
  of "run": 4
  else: 9

proc compareDiag04(left, right: Diagnostic04): int =
  result = cmp(stageOrder04(left.stage), stageOrder04(right.stage))
  if result != 0:
    return result
  result = cmp(left.path, right.path)
  if result != 0:
    return result
  result = cmp(left.code, right.code)

proc sortDiags04(diags: var seq[Diagnostic04]) =
  diags.sort(compareDiag04)

proc bindingSafe04(value: string): bool =
  if value.len == 0 or value.startsWith('.'):
    return false
  return not (value.contains("://") or value.contains('/') or value.contains('\\') or
    value.contains(' ') or value.contains('\t') or value.contains('\n'))

proc mapOrEmpty04(node: JsonNode): JsonNode =
  if not node.isNil and node.kind == JObject:
    return node
  return newJObject()

proc seqOrEmpty04(node: JsonNode): seq[JsonNode] =
  if not node.isNil and node.kind == JArray:
    return node.getElems()
  return @[]

proc semanticDiagnostics04*(document: JsonNode,
                            hostAllowNoPolicy: bool = false): seq[Diagnostic04] =
  result = @[]
  if document.isNil or document.kind != JObject:
    return
  let version = strAt04(document, "contractVersion")
  if version.len > 0 and version != SupportedContract04:
    result.add(diag04("semantics", "CONFIG_CONTRACT_UNSUPPORTED", "contractVersion",
      "execution contract must match the installed release"))
  let agent = mapOrEmpty04(fieldAt04(document, "agent"))
  let governance = mapOrEmpty04(fieldAt04(agent, "governance"))
  let policyValue = fieldAt04(governance, "policy")
  if policyValue.isNil or policyValue.kind == JNull:
    result.add(diag04("semantics", "CONFIG_POLICY_REQUIRED", "agent.governance.policy",
      "policy must be explicitly configured or explicitly opted out"))
  let policy = mapOrEmpty04(policyValue)
  if strAt04(policy, "mode") == "none" and not hostAllowNoPolicy:
    result.add(diag04("semantics", "CONFIG_POLICY_NOT_PERMITTED", "agent.governance.policy.mode",
      "no-policy mode requires a trusted host opt-in"))
  let policyBinding = strAt04(policy, "binding")
  if policyBinding.len > 0 and not bindingSafe04(policyBinding):
    result.add(diag04("semantics", "CONFIG_BINDING_INVALID", "agent.governance.policy.binding",
      "binding must be a stable identifier, not a URL or path"))

  var declaredTools = initHashSet[string]()
  var duplicateTools = initHashSet[string]()
  for toolNode in seqOrEmpty04(fieldAt04(agent, "tools")):
    let entry = mapOrEmpty04(toolNode)
    let name = strAt04(entry, "name")
    if name.len > 0 and entry["name"].kind == JString:
      if name in declaredTools:
        duplicateTools.incl(name)
      else:
        declaredTools.incl(name)
    let binding = strAt04(entry, "binding")
    if binding.len > 0 and entry.hasKey("binding") and entry["binding"].kind == JString and
        not bindingSafe04(binding):
      result.add(diag04("semantics", "CONFIG_BINDING_INVALID", "agent.tools.binding",
        "binding must be a stable identifier, not a URL or path"))
  var sortedDups: seq[string] = @[]
  for name in duplicateTools:
    sortedDups.add(name)
  sortedDups.sort()
  for _ in sortedDups:
    result.add(diag04("semantics", "CONFIG_DUPLICATE_TOOL", "agent.tools", "duplicate tool name"))

  let scope = mapOrEmpty04(fieldAt04(governance, "toolScope"))
  if strAt04(scope, "mode") == "named":
    for nameNode in seqOrEmpty04(fieldAt04(scope, "names")):
      if nameNode.kind == JString and nameNode.getStr() notin declaredTools:
        result.add(diag04("semantics", "CONFIG_SCOPE_UNKNOWN_TOOL",
          "agent.governance.toolScope.names", "named scope references undeclared tool"))

  var declaredExts = initHashSet[string]()
  var duplicateExt = false
  for item in seqOrEmpty04(fieldAt04(document, "extensions")):
    let ext = mapOrEmpty04(item)
    let idNode = fieldAt04(ext, "id")
    if not idNode.isNil and idNode.kind == JString:
      let id = idNode.getStr()
      if id in declaredExts:
        duplicateExt = true
      else:
        declaredExts.incl(id)
  if duplicateExt:
    result.add(diag04("semantics", "CONFIG_DUPLICATE_EXTENSION", "extensions", "duplicate extension id"))

  var declaredServers = initHashSet[string]()
  var duplicateServer = false
  for item in seqOrEmpty04(fieldAt04(document, "mcpServers")):
    let server = mapOrEmpty04(item)
    let idNode = fieldAt04(server, "id")
    if not idNode.isNil and idNode.kind == JString:
      let id = idNode.getStr()
      if id in declaredServers:
        duplicateServer = true
      else:
        declaredServers.incl(id)
    let bindingNode = fieldAt04(server, "binding")
    if not bindingNode.isNil and bindingNode.kind == JString and bindingNode.getStr().len > 0 and
        not bindingSafe04(bindingNode.getStr()):
      result.add(diag04("semantics", "CONFIG_BINDING_INVALID", "mcpServers.binding",
        "binding must be a stable identifier, not a URL or path"))
  if duplicateServer:
    result.add(diag04("semantics", "CONFIG_DUPLICATE_MCP_SERVER", "mcpServers", "duplicate MCP server id"))

proc validateDocument04*(document: JsonNode,
                         hostAllowNoPolicy: bool = false): seq[Diagnostic04] =
  result = schemaDiagnostics04(document)
  result.add(semanticDiagnostics04(document, hostAllowNoPolicy))
  sortDiags04(result)

proc validateConfig04*(text: string,
                       hostAllowNoPolicy: bool = false): seq[Diagnostic04] =
  try:
    let document = parseStrictDoc04(text)
    result = validateDocument04(document, hostAllowNoPolicy)
  except JsonStrictError04 as error:
    result = @[diag04("parse", error.code, "", error.msg)]
