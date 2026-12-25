part of 'config_assembly.dart';

List<_McpOpenEntry> _preflightMcp(Map<String, dynamic> document,
    Contract04Bindings bindings, Contract04AssemblyReport report) {
  final out = <_McpOpenEntry>[];
  final servers = document['mcpServers'] as List? ?? const <dynamic>[];
  for (var index = 0; index < servers.length; index++) {
    final server = Contract04Assembler._mapping(servers[index]);
    final id = server['id'] as String;
    final bindingId = server['binding'] as String;
    final required = server['required'] as bool? ?? true;
    final path = <Object>['mcpServers', index];
    Contract04McpPlan? plan;
    var absent = false;
    if (bindings.mcpPlanner != null) {
      try {
        plan = bindings.mcpPlanner!(id, bindingId);
      } on Contract04McpAbsentException {
        absent = true;
      } on Object {
        throw Contract04Assembler._refusal('CONFIG_BINDING_UNRESOLVED', path);
      }
    } else {
      final table = bindings.mcpServers;
      final key = table.containsKey(bindingId) ? bindingId : id;
      if (!table.containsKey(key)) {
        absent = true;
      } else {
        final raw = table[key];
        if (raw is Contract04McpPlan) plan = raw;
        if (raw is Contract04McpServerBinding)
          plan = Contract04McpPlan(binding: raw);
      }
    }
    if (absent) {
      if (required) {
        throw Contract04Assembler._refusal('CONFIG_BINDING_UNRESOLVED', path);
      }
      report.skippedMcpServers.add(id);
      continue;
    }
    if (plan == null ||
        plan.binding.id != id ||
        plan.binding.binding != bindingId) {
      throw Contract04Assembler._refusal('CONFIG_BINDING_UNRESOLVED', path);
    }
    for (final capability
        in (server['capabilities'] as List? ?? []).cast<String>()) {
      if (!plan.binding.capabilities.contains(capability)) {
        throw Contract04Assembler._refusal(
            'CONFIG_BINDING_UNRESOLVED', [...path, 'capabilities']);
      }
    }
    out.add(_McpOpenEntry(id, path, plan.open, plan.close));
    report.mcpServers.add(id);
  }
  return out;
}
