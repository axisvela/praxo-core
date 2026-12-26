import 'dart:convert';
import 'dart:io';

import '../lib/praxo_core.dart';
import '../tool/portable_config.dart' as legacy;
import 'spec04_support.dart';

Future<void> configuration04Tests() async {
  final manifest = fixture04('contract-0.4.0/config-manifest.json');
  var count = 0;
  final requiredPairs = <String>{};
  final observedPairs = <String>{};
  for (final raw in manifest['cases'] as List) {
    final item = raw as Map;
    final original =
        File('${specRoot04().path}/portable-config/${item['file']}')
            .readAsBytesSync();
    List<int> bytes;
    try {
      bytes = utf8.encode(utf8.decode(original).replaceAll(
          '"contractVersion": "0.3.0"', '"contractVersion": "0.4.0"'));
    } on FormatException {
      bytes = original;
    }
    Contract04AssemblyHandle? handle;
    List<Contract04Diagnostic> diagnostics = [];
    try {
      handle = await Contract04Config.assemble(bytes, bindings04(),
          hostAllowNoPolicy: item['hostAllowNoPolicy'] as bool);
    } on Contract04ConfigException catch (error) {
      diagnostics = error.diagnostics;
    }
    final keys = diagnostics.map((d) => '${d.stage}/${d.code}').toSet();
    observedPairs.addAll(keys);
    check04((handle != null) == item['valid'], '${item['file']}: $keys');
    for (final expected in item['expect'] as List) {
      final key = '${expected['stage']}/${expected['code']}';
      requiredPairs.add(key);
      check04(keys.contains(key), '${item['file']} missing $key');
    }
    if (handle != null) {
      check04(handle.run(const Session(id: 'manifest'), 'go').output == 'done',
          'valid native run');
      await handle.close();
      final document = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
      final agent = document['agent'] as Map;
      final names = (agent['tools'] as List? ?? [])
          .map((t) => t['name'] as String)
          .toList();
      final scope = (agent['governance'] as Map)['toolScope'] as Map;
      final allowed = scope['mode'] == 'named'
          ? (scope['names'] as List).cast<String>()
          : scope['mode'] == 'none'
              ? <String>[]
              : names;
      if (allowed.isNotEmpty) {
        for (final deny in [false, true]) {
          var effects = 0;
          final policySpec = (agent['governance'] as Map)['policy'] as Map;
          final copy = copy04(document) as Map<String, dynamic>;
          ((copy['agent'] as Map)['governance'] as Map)['policy'] = {
            'mode': 'required',
            'binding': policySpec['binding'] ?? 'policy.test.v1'
          };
          final loaded = await Contract04Config.assemble(
              jsonEncode(copy),
              bindings04(
                model: oneTool04(allowed.first),
                policy: deny ? denyTools04 : allow04,
                tool: (name, binding) => FuncTool(name, name, (_) {
                  effects++;
                  return 'ok';
                }),
              ));
          String? code;
          try {
            loaded.run(const Session(id: 'allow-deny'), 'go');
          } on PraxoError catch (error) {
            code = error.code;
          }
          check04(
              effects == (deny ? 0 : 1) &&
                  (deny ? code == 'AGENT_POLICY_DENIED' : code == null),
              'manifest real allow/deny');
          await loaded.release();
        }
      }
    }
    count++;
  }
  check04(count == 40 && observedPairs.containsAll(requiredPairs),
      '40 manifest diagnostics');
  final shared = fixture04('contract-0.4.0/configuration.json');
  var scenarios = 0;
  for (final raw in shared['cases'] as List) {
    final item = raw as Map;
    final document = copy04(shared['document']) as Map<String, dynamic>;
    final server = (document['mcpServers'] as List).first as Map;
    if (item.containsKey('required')) server['required'] = item['required'];
    if (item.containsKey('inlineCommand'))
      server['command'] = item['inlineCommand'];
    final binding = shared['binding'] as Map;
    final supplied = <String, Object?>{};
    if (item['bindings'] != 'absent') {
      supplied[server['binding'] as String] = Contract04McpServerBinding(
        binding['id'] as String,
        item['bindings'] == 'mismatched'
            ? 'mcp.other.v1'
            : binding['binding'] as String,
        capabilities: item['bindings'] == 'missing-capability'
            ? ['tools.list']
            : (binding['capabilities'] as List).cast<String>(),
      );
    }
    var decision = 'accepted';
    List<String> skipped = [];
    try {
      final handle = await Contract04Config.assemble(
          jsonEncode(document),
          bindings04(
              mcpServers: supplied,
              capabilities: (item['hostCapabilities'] as List? ??
                      ['final-tool-reauthorization'])
                  .cast<String>()),
          installedContract: item['installedContract'] as String?);
      skipped = List.of(handle.report.skippedMcpServers);
      await handle.close();
    } on Contract04ConfigException catch (error) {
      decision = switch (error.primaryCode) {
        'CONFIG_SCHEMA_INVALID' => 'schema-denied',
        'CONFIG_CONTRACT_UNSUPPORTED' => 'contract-denied',
        'CONFIG_CAPABILITY_UNSUPPORTED' => 'capability-denied',
        _ => 'binding-denied',
      };
    }
    equal04({'decision': decision, 'skipped': skipped}, item['expect'],
        '${item['id']}');
    scenarios++;
  }
  final old = jsonEncode(minimal04()).replaceAll('0.4.0', '0.3.0');
  check04(legacy.PortableConfig.validate(old).isEmpty,
      'legacy accepts own version');
  check04(
      legacy.PortableConfig.validate(jsonEncode(minimal04()))
          .any((d) => d.code == 'CONFIG_CONTRACT_UNSUPPORTED'),
      'legacy rejects 0.4.0');
  final legacyBindings = _LegacyBindings04();
  check04(legacy.PortableConfig.load(old, legacyBindings).agent
      .run(const Session(id: 'legacy'), 'go').output == 'done', 'legacy loader runs 0.3.0');
  final callsBefore = legacyBindings.models;
  try {
    legacy.PortableConfig.load(jsonEncode(minimal04()), legacyBindings);
    throw StateError('legacy loader accepted 0.4.0');
  } on legacy.PortableConfigException catch (error) {
    check04(error.diagnostics.any((d) => d.code == 'CONFIG_CONTRACT_UNSUPPORTED') &&
        legacyBindings.models == callsBefore, 'legacy load rejects before model resolution');
  }
  try {
    await Contract04Config.assemble(old, bindings04(),
        installedContract: '0.3.0');
    throw StateError('new loader accepted legacy contract');
  } on Contract04ConfigException catch (error) {
    check04(error.primaryCode == 'CONFIG_CONTRACT_UNSUPPORTED',
        'new loader exact version');
  }
  print(
      'SPEC04 config manifest=$count scenarios=$scenarios passed; legacy isolation passed');
}

class _LegacyBindings04 implements legacy.PortableBindings {
  int models = 0;
  @override
  Model model(String adapter, String name) { models++; return StaticModel('done'); }
  @override
  Tool tool(String name, String binding) => FuncTool(name, '', (_) => null);
  @override
  Decision Function(Action)? policy(String binding) => allow04;
  @override
  bool supportsCapability(String id) => true;
  @override
  bool supportsExtension(String id) => false;
  @override
  void extension(String id, Map<String, dynamic> config) => throw StateError('unsupported');
}
