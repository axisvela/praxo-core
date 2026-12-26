part of 'config_assembly.dart';

Future<List<_ExtensionItem>> _preflightExtensions(Map<String, dynamic> document,
    Contract04Bindings bindings, Contract04AssemblyReport report) async {
  final extensions = document['extensions'] as List? ?? const <dynamic>[];
  if (extensions.isEmpty) return const <_ExtensionItem>[];
  final installer = bindings.extensionInstaller;
  final items = <_ExtensionItem>[];
  for (final raw in extensions) {
    final ext = Contract04Assembler._mapping(raw);
    final id = ext['id'] as String;
    final required = ext['required'] as bool? ?? true;
    final supported = bindings.supportsExtension != null
        ? Contract04Assembler._tryBool(() => bindings.supportsExtension!(id))
        : installer != null;
    if (!supported) {
      if (required) {
        throw Contract04Assembler._refusal(
            'CONFIG_EXTENSION_UNSUPPORTED', const ['extensions'],
            stage: 'semantics');
      }
      report.skippedExtensions.add(id);
      continue;
    }
    if (installer == null || !installer.isComplete) {
      throw Contract04Assembler._refusal(
          'CONFIG_EXTENSION_LIFECYCLE_UNSUPPORTED', const ['extensions']);
    }
    final config = ext['config'] is Map<String, dynamic>
        ? contract04DeepCopy(ext['config']) as Map<String, dynamic>
        : <String, dynamic>{};
    Contract04ExtensionPlan? plan;
    try {
      plan = await Future.sync(() => installer.plan!(id, config));
    } on Object {
      plan = null;
    }
    if (plan == null) {
      if (required) {
        throw Contract04Assembler._refusal(
            'CONFIG_EXTENSION_UNSUPPORTED', const ['extensions'],
            stage: 'semantics');
      }
      report.skippedExtensions.add(id);
      continue;
    }
    if (plan.id != id) {
      throw Contract04Assembler._refusal(
          'CONFIG_EXTENSION_UNRESOLVED', const ['extensions']);
    }
    var verified = false;
    try {
      verified = await Future.sync(() => installer.verify!(plan!));
    } on Object {
      verified = false;
    }
    if (!verified) {
      throw Contract04Assembler._refusal(
          'CONFIG_EXTENSION_UNRESOLVED', const ['extensions']);
    }
    items.add(_ExtensionItem(plan));
  }
  return items;
}
