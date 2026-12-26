import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../lib/praxo_core.dart';
import 'spec04_support.dart';

class _TrackedTransport04 implements McpTransport {
  final McpTransport inner;
  int closes = 0;
  _TrackedTransport04(this.inner);
  @override
  Future<Map<String, dynamic>> request(
          String method, Map<String, dynamic> params, Duration timeout) =>
      inner.request(method, params, timeout);
  @override
  void notify(String method, Map<String, dynamic> params) =>
      inner.notify(method, params);
  @override
  Future<void> close() async {
    closes++;
    await inner.close();
  }
}

Future<void> mcp04Tests() async {
  var scenarios = 0;
  final preferred = Directory('D:/Users/hanhw1/AppData/Local/Temp/opencode');
  final temporary = (preferred.existsSync() ? preferred : Directory.systemTemp)
      .createTempSync('dart-spec04-mcp-');
  final python = Platform.environment['PYTHON'] ??
      (Platform.isWindows ? 'python' : 'python3');
  try {
    for (final http in [false, true]) {
      for (final scenario in ['allow', 'deny', 'approval', 'scope', 'rollback']) {
        final log = File(
            '${temporary.path}/${http ? 'http' : 'stdio'}-$scenario.jsonl');
        final environment = {'PRAXO_FAKE_MCP_LOG': log.path};
        Process? server;
        late McpTransport inner;
        if (http) {
          server = await Process.start(
              python,
              [
                '${specRoot04().path}/portable-config/fixtures/fake_mcp_http_server.py',
                '--exit-on-delete',
              ],
              environment: environment);
          server.stderr.drain<void>();
          final line = await server.stdout
              .transform(utf8.decoder)
              .transform(const LineSplitter())
              .first
              .timeout(const Duration(seconds: 10));
          final endpoint = (jsonDecode(line) as Map)['url'] as String;
          inner = McpStreamableHttpTransport(endpoint: endpoint);
        } else {
          inner = StdioMcpTransport(python,
              args: [
                '${specRoot04().path}/portable-config/fixtures/fake_mcp_server.py',
                '--mode',
                'contract',
              ],
              environment: environment);
        }
        final tracked = _TrackedTransport04(inner);
        final client = McpClient(transport: tracked);
        final pending = <Future<dynamic>>[];
        var opened = false;
        var pid = 0;
        Contract04AssemblyHandle? handle;
        final document = minimal04(tools: scenario == 'scope' ? [] : ['echo']);
        document['mcpServers'] = [
          {
            'id': 'catalog.v1',
            'binding': 'mcp.catalog.v1',
            'transport': 'host-bound',
            'capabilities': ['tools.list', 'tools.call'],
          }
        ];
        if (scenario == 'rollback') {
          document['extensions'] = [
            {'id': 'middleware.test.v1'}
          ];
        }
        try {
          try {
            handle = await Contract04Config.assemble(
                jsonEncode(document),
                bindings04(
                  model: oneTool04('echo'),
                  policy: scenario == 'deny' ? denyTools04 : allow04,
                  tool: (name, _) => FuncTool(name, '', (arguments) {
                    pending.add(client.callTool(name, arguments));
                    return {'scheduled': true};
                  }),
                  mcpServers: {
                    'mcp.catalog.v1': Contract04McpPlan(
                      binding: Contract04McpServerBinding(
                          'catalog.v1', 'mcp.catalog.v1',
                          capabilities: ['tools.list', 'tools.call']),
                      open: () async {
                        opened = true;
                        try {
                          await client.start();
                          if (inner is StdioMcpTransport) pid = inner.processId;
                          final tools = await client.listTools();
                          check04(tools.any((tool) => tool['name'] == 'echo'),
                              'real MCP discovery');
                          return client;
                        } catch (error) {
                          stderr.writeln(
                              'fixture MCP open ${http ? 'http' : 'stdio'} $scenario: $error');
                          throw Contract04PartialResourceException(client);
                        }
                      },
                      close: (resource) => (resource as McpClient).close(),
                    )
                  },
                  installer: installer04(failActivate: scenario == 'rollback'),
                ));
          } on Contract04ConfigException catch (error) {
            check04(
                scenario == 'rollback' &&
                    error.primaryCode == 'CONFIG_EXTENSION_UNRESOLVED',
                'real transport rollback primary: $error');
          }
          if (scenario != 'rollback') {
            check04(handle != null, 'successful native assembly');
            if (scenario == 'approval') {
              handle!.agent.options.interruptOn = ['echo'];
              handle.agent.options.onInterruptDecision = (_) =>
                  const InterruptDecision(action: interruptReject);
            }
            String? errorCode;
            try {
              handle!.run(const Session(id: 'mcp04'), 'go');
            } on PraxoError catch (error) {
              errorCode = error.code;
            }
            if (scenario == 'allow') {
              check04(errorCode == null && pending.length == 1,
                  'governed async request initiated once');
              equal04(await Future.wait(pending), ['hello'],
                  'actual MCP echo reply');
            } else {
              check04(
                  pending.isEmpty &&
                      errorCode ==
                      (scenario == 'deny' ? 'AGENT_POLICY_DENIED'
                          : scenario == 'approval' ? 'AGENT_APPROVAL_DENIED'
                          : 'AGENT_TOOL_NOT_ALLOWED'),
                  'MCP declaration grants no implicit tools or policy authority');
            }
            await handle!.close();
            await handle.close();
          }
          check04(opened && tracked.closes == 1,
              'real transport closed exactly once');
          if (http) {
            check04(
                await server!.exitCode.timeout(const Duration(seconds: 10)) ==
                    0,
                'HTTP DELETE session teardown exits fake server');
          } else {
            check04(pid > 0, 'stdio real process started');
            if (Platform.isWindows) {
              final processList = await Process.run(
                      'tasklist', ['/FI', 'PID eq $pid', '/FO', 'CSV', '/NH'])
                  .timeout(const Duration(seconds: 10));
              check04(
                  processList.exitCode == 0 &&
                      !processList.stdout.toString().contains('"$pid"'),
                  'stdio child reaped');
            } else {
              final processList =
                  await Process.run('ps', ['-p', '$pid', '-o', 'pid=']);
              check04(processList.stdout.toString().trim().isEmpty,
                  'stdio child reaped');
            }
          }
          final entries = log
              .readAsLinesSync()
              .map((line) => jsonDecode(line) as Map)
              .toList();
          check04(
              entries
                      .where((entry) => entry['method'] == 'tools/call')
                      .length ==
                  (scenario == 'allow' ? 1 : 0),
              'actual remote allow/deny effects');
          if (http) {
            check04(
                entries.where((entry) => entry['method'] == 'DELETE').length ==
                    1,
                'HTTP session DELETE once');
          }
          scenarios++;
        } finally {
          if (handle != null) await handle.close();
          if (tracked.closes == 0) await client.close();
          server?.kill();
          if (server != null)
            await server.exitCode.timeout(const Duration(seconds: 10));
        }
      }
    }
  } finally {
    temporary.deleteSync(recursive: true);
  }
  print(
      'SPEC04 real MCP stdio/loopback HTTP scenarios=$scenarios passed; reaping/DELETE/rollback passed');
}
