import 'dart:async';
import 'dart:convert';

import '../lib/praxo_core.dart';
import 'spec04_support.dart';

Map<String, dynamic> withServers04(List<String> ids) {
  final document = minimal04();
  document['mcpServers'] = ids
      .map((id) => {
            'id': '$id.v1',
            'binding': 'mcp.$id.v1',
            'transport': 'host-bound',
            'capabilities': ['tools.list', 'tools.call'],
          })
      .toList();
  return document;
}

Future<void> lifecycle04Tests() async {
  var tests = 0;
  final events = <String>[];
  Contract04McpPlan plan(String id,
          {bool fail = false, bool closeFail = false}) =>
      Contract04McpPlan(
          binding: Contract04McpServerBinding('$id.v1', 'mcp.$id.v1',
              capabilities: ['tools.list', 'tools.call']),
          open: () {
            events.add('open:$id');
            if (fail) throw const Contract04PartialResourceException('b');
            return id;
          },
          close: (resource) {
            events.add('close:$resource');
            if (closeFail) throw StateError('close failed');
          });
  final document = withServers04(['a', 'b']);
  try {
    await Contract04Config.assemble(
        jsonEncode(document),
        bindings04(mcpServers: {
          'mcp.a.v1': plan('a'),
          'mcp.b.v1': plan('b', fail: true, closeFail: true),
        }));
    throw StateError('partial assembly escaped');
  } on Contract04ConfigException catch (error) {
    check04(
        error.primaryCode == 'CONFIG_BINDING_UNRESOLVED' &&
            error.cleanupDiagnostics
                .any((d) => d.code == 'CONFIG_CLEANUP_FAILED'),
        'primary preserved through rollback failure');
  }
  equal04(events, ['open:a', 'open:b', 'close:b', 'close:a'],
      'reverse exactly-once partial rollback');
  tests++;

  events.clear();
  final extDocument = withServers04(['a', 'b'])
    ..['extensions'] = [
      {'id': 'middleware.test.v1'}
    ];
  try {
    await Contract04Config.assemble(
        jsonEncode(extDocument),
        bindings04(mcpServers: {
          'mcp.a.v1': plan('a'),
          'mcp.b.v1': plan('b'),
        }, installer: installer04(observe: events.add, failActivate: true)));
    throw StateError('extension activation failure escaped');
  } on Contract04ConfigException catch (error) {
    check04(error.primaryCode == 'CONFIG_EXTENSION_UNRESOLVED',
        'activation primary preserved');
  }
  equal04(
      events,
      [
        'plan:middleware.test.v1',
        'verify:middleware.test.v1',
        'open:a',
        'open:b',
        'install:middleware.test.v1',
        'activate:middleware.test.v1',
        'cleanup:middleware.test.v1',
        'close:b',
        'close:a'
      ],
      'preflight then activation then reverse cleanup');
  tests++;

  events.clear();
  try {
    await Contract04Config.assemble(
        jsonEncode(extDocument),
        Contract04Bindings(
          mcpServers: {'mcp.a.v1': plan('a'), 'mcp.b.v1': plan('b')},
          supportsExtension: (_) => false,
        ));
    throw StateError('missing extension not rejected');
  } on Contract04ConfigException catch (error) {
    check04(error.primaryCode == 'CONFIG_EXTENSION_UNSUPPORTED',
        'preflight missing extension');
  }
  check04(events.isEmpty, 'no transports opened before complete preflight');
  tests++;

  events.clear();
  final borrowed = Contract04McpServerBinding('b.v1', 'mcp.b.v1',
      capabilities: ['tools.list', 'tools.call'], value: Object());
  final successful = await Contract04Config.assemble(jsonEncode(document),
      bindings04(mcpServers: {'mcp.a.v1': plan('a'), 'mcp.b.v1': borrowed}));
  check04(
      successful.revision.length == 64 &&
          successful.definitionDigest.length == 64,
      'run revision pinned');
  check04(successful.run(const Session(id: 'revision'), 'go').output == 'done',
      'assembly runs');
  await Future.wait(
      [successful.close(), successful.release(), successful.dispose()]);
  equal04(events, ['open:a', 'close:a'],
      'borrowed untouched; concurrent release closes once');
  var closedRejected = false;
  try {
    successful.run(const Session(id: 'closed'), 'go');
  } on PraxoError catch (error) {
    closedRejected = error.code == 'AGENT_INVALID_OPTIONS';
  }
  check04(closedRejected, 'released handle cannot run');
  tests++;

  events.clear();
  final lateOpen = Completer<Object>();
  final opening = Contract04Config.assemble(
      jsonEncode(withServers04(['a'])),
      bindings04(mcpServers: {
        'mcp.a.v1': Contract04McpPlan(
          binding: Contract04McpServerBinding('a.v1', 'mcp.a.v1',
              capabilities: ['tools.list', 'tools.call']),
          open: () => lateOpen.future,
          close: (resource) {
            events.add('late-close');
          },
        )
      }),
      openTimeout: const Duration(milliseconds: 5),
      cleanupTimeout: const Duration(milliseconds: 5));
  try {
    await opening;
    throw StateError('unbounded open not rejected');
  } on Contract04ConfigException catch (error) {
    check04(
        error.primaryCode == 'CONFIG_BINDING_UNRESOLVED' &&
            error.cleanupDiagnostics
                .any((d) => d.code == 'CONFIG_CLEANUP_INCOMPLETE'),
        'bounded open and cleanup timeout');
  }
  lateOpen.complete('late');
  await Future<void>.delayed(const Duration(milliseconds: 10));
  equal04(events, ['late-close'], 'late owned resource reaped once');
  tests++;

  events.clear();
  final slowClose = Completer<void>();
  final bounded = await Contract04Config.assemble(
      jsonEncode(withServers04(['a'])),
      bindings04(mcpServers: {
        'mcp.a.v1': Contract04McpPlan(
          binding: Contract04McpServerBinding('a.v1', 'mcp.a.v1',
              capabilities: ['tools.list', 'tools.call']),
          open: () => 'a',
          close: (_) {
            events.add('close');
            return slowClose.future;
          },
        )
      }),
      cleanupTimeout: const Duration(milliseconds: 5));
  final diagnostics = await bounded.close();
  check04(diagnostics.any((d) => d.code == 'CONFIG_CLEANUP_INCOMPLETE'),
      'bounded teardown');
  await bounded.close();
  slowClose.complete();
  equal04(events, ['close'], 'timed out close never duplicated');
  tests++;

  var original = 0;
  var replaced = 0;
  Tool binding = FuncTool('read', '', (_) {
    original++;
    return 'old';
  });
  final frozen = await Contract04Config.assemble(
      jsonEncode(minimal04(tools: ['read'])),
      bindings04(model: oneTool04('read'), tool: (_, __) => binding));
  binding = FuncTool('read', '', (_) {
    replaced++;
    return 'new';
  });
  frozen.run(const Session(id: 'frozen'), 'go');
  check04(
      original == 1 && replaced == 0, 'assembly-time tool identity snapshot');
  await frozen.close();
  tests++;

  for (final field in ['maxSteps', 'timeoutMs']) {
    for (final value in [true, 0, -1, 1.5, 2147483648]) {
      final definition = minimal04();
      final agent = definition['agent'] as Map;
      if (field == 'maxSteps') {
        agent['limits'] = {field: value};
      } else {
        (agent['model'] as Map)[field] = value;
      }
      check04(
          Contract04Config.validate(jsonEncode(definition))
              .any((d) => d.code == 'CONFIG_SCHEMA_INVALID'),
          'strict numeric $field/$value');
    }
  }
  for (final token in [
    'NaN',
    'Infinity',
    '-Infinity',
    '1e999',
    '999999999999999999999999'
  ]) {
    final raw = jsonEncode(minimal04()).replaceFirst('"agent":',
        '"extensions":[{"id":"middleware.test.v1","config":{"nested":[$token]}}],"agent":');
    check04(
        Contract04Config.validate(raw)
            .any((d) => d.code == 'CONFIG_JSON_INVALID'),
        'nested invalid numeric token $token');
  }
  check04(
      Contract04Config.validate(' ' * ((1 << 20) + 1))
          .any((d) => d.code == 'CONFIG_JSON_TOO_LARGE'),
      'bounded UTF-8 input');
  tests++;
  print('SPEC04 config lifecycle/strictness tests=$tests passed');
}
