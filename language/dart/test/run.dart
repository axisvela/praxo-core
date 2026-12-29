import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../lib/candidate.dart';
import '../lib/praxo_core.dart';
import '../lib/src/adapters/provider_http.dart';
import 'authorization.dart' as authorization;
import 'candidate.dart' as candidate;
import 'correlation.dart' as correlation;
import 'execution_runtime.dart' as execution_runtime;
import 'kelivela_adapter.dart' as kelivela_adapter;
import 'portable_config.dart' as portable_config;
import 'portable_pattern.dart' as portable_pattern;
import 'plugin_queue.dart' as plugin_queue;
import 'spec04.dart' as spec04;

void check(bool condition, String message) {
  if (!condition) throw StateError(message);
}

class _SpecTool implements Tool, SpecProvider {
  @override
  String get name => 'custom';

  @override
  String get description => 'Custom tool';

  @override
  ToolSpec get spec => const ToolSpec(
        name: 'custom',
        description: 'Custom tool',
        parameters: {
          'type': 'object',
          'properties': {
            'value': {'type': 'string'},
          },
        },
        risk: 'read',
      );

  @override
  dynamic invoke(Map<String, dynamic> arguments) => arguments;
}

String _pythonExecutable() {
  final configured = Platform.environment['PYTHON'];
  if (configured != null && configured.isNotEmpty) return configured;
  final separator = Platform.isWindows ? ';' : ':';
  final names = Platform.isWindows
      ? const ['python.exe', 'python3.exe']
      : const ['python3', 'python'];
  for (final directory in (Platform.environment['PATH'] ?? '').split(separator)) {
    for (final name in names) {
      final candidate = '$directory${Platform.pathSeparator}$name';
      if (File(candidate).existsSync()) return candidate;
    }
  }
  return Platform.isWindows ? 'python.exe' : 'python3';
}

Future<void> main() async {
  await spec04.main();
  await plugin_queue.main();
  check(await readBoundedUtf8(Stream.value(utf8.encode('abcd')), 4, 'test') ==
      'abcd', 'http exact response limit');
  var responseRejected = false;
  try {
    await readBoundedUtf8(Stream.value(utf8.encode('abcde')), 4, 'test');
  } on PraxoError catch (error) {
    responseRejected = error.message.contains('exceeds size limit');
  }
  check(responseRejected, 'http oversized response rejected');
  authorization.authorizationTests();
  authorization.sinkMutationTests();
  candidate.candidateTests();
  kelivela_adapter.kelivelaAdapterTests();
  portable_config.portableConfigTests();
  final call = ToolCallParser.parse('{"name":"echo","input":{"text":"hi"}}');
  check(call != null && call.name == 'echo' && call.input['text'] == 'hi',
      'toolcall');
  check(
    ToolCallParser.stripMarkup(
            'hello<tool_call name="echo">{"text":"hi"}</tool_call>world') ==
        'helloworld',
    'toolcall strip',
  );

  final schema = Json.parse(
      '{"type":"object","properties":{"name":{"type":"string"}},"required":["name"]}');
  final errors = validate(schema, <String, dynamic>{});
  check(errors.length == 1 && errors.first.path == r'$.name', 'jsonschema');
  check(validate(schema, {'name': 'ok'}).isEmpty, 'jsonschema valid');
  final untypedEnum = Json.parse('{"enum":["a",null,{"x":1},[1]]}');
  check(validate(untypedEnum, 'a').isEmpty, 'jsonschema untyped enum string');
  check(validate(untypedEnum, null).isEmpty, 'jsonschema untyped enum null');
  check(validate(untypedEnum, {'x': 1.0}).isEmpty, 'jsonschema untyped enum object');
  check(validate(untypedEnum, [1.0]).isEmpty, 'jsonschema untyped enum array');
  check(validate(untypedEnum, 'b').length == 1, 'jsonschema untyped enum reject');
  check(validate(Json.parse('{"enum":[]}'), 'b').isEmpty, 'jsonschema empty enum');
  check(validate(Json.parse('{"type":"number","enum":[1]}'), 1.0).isEmpty,
      'jsonschema numeric enum equality');
  check(validate(Json.parse('{"type":"number","enum":[1]}'), true).length == 1,
      'jsonschema boolean enum reject');
  portable_pattern.portablePatternTests();

  final manifest = parseManifest(
      '{"schemaVersion":1,"id":"com.example.echo","version":"1.0.0",'
      '"kind":"tool.provider.v1","entrypoint":{"type":"process","command":"echo"},'
      '"protocol":"jsonrpc-2","capabilities":[],"permissions":{},"limits":{},'
      '"health":{},"isolation":"process"}');
  check(manifest.id == 'com.example.echo', 'plugin');

  final store = MemoryStore();
  store.put(
      's1',
      MemoryRecord(
          id: 'm1', content: 'Alpha', createdAt: '2026-01-01T00:00:00Z'));
  store.put(
      's1',
      MemoryRecord(
          id: 'm2', content: 'ALPHABET', createdAt: '2026-01-02T00:00:00Z'));
  check(
      store.search('s1', 'alpha', 10).map((record) => record.id).join(',') ==
          'm2,m1',
      'memory');

  final allowlist = CheckpointAllowlist();
  allowlist.register('spec.payload');
  final data = allowlist.marshal('spec.payload', {'value': 'x'});
  check(Json.equals(allowlist.unmarshal(data), {'value': 'x'}), 'checkpoint');

  final root = Directory.systemTemp.createTempSync('praxo-dart-tests-');
  try {
    final grant = '${root.path}/root';
    Directory(grant).createSync(recursive: true);
    final checker = PathChecker([PathGrant(root: grant, access: 'readwrite')]);
    check(checker.check('$grant/a.txt', 'read').allowed, 'policy allow');
    check(!checker.check('${root.path}/root-evil/x.txt', 'read').allowed,
        'policy sibling');
    check(!checker.check('$grant/../outside/x.txt', 'read').allowed,
        'policy traversal');

    final relative =
        PathChecker([PathGrant(root: 'allowed', access: 'readwrite')]);
    check(!relative.check('../allowed/secret', 'read').allowed,
        'policy relative traversal');
    check(!relative.check('../../allowed/secret', 'read').allowed,
        'policy nested relative traversal');

    var emptyRejected = false;
    try {
      PathChecker([PathGrant(root: '', access: 'read')]);
    } on PraxoError {
      emptyRejected = true;
    }
    check(emptyRejected, 'policy empty root');

    if (Platform.isWindows) {
      var rejected = false;
      try {
        checker.check('C:evil.txt', 'read');
      } on PraxoError {
        rejected = true;
      }
      check(rejected, 'policy drive-relative');
    }

    final outside = Directory('${root.path}/outside')..createSync();
    Directory('${outside.path}/subdir').createSync();
    File('${outside.path}/secret.txt').writeAsStringSync('secret');
    final linkPath = '$grant/link';
    var made = false;
    try {
      Link(linkPath).createSync('${outside.path}/subdir');
      made = true;
    } on FileSystemException {
      if (Platform.isWindows) {
        final result = Process.runSync('cmd', [
          '/c',
          'mklink',
          '/J',
          linkPath.replaceAll('/', '\\'),
          '${outside.path}/subdir'.replaceAll('/', '\\'),
        ]);
        made = result.exitCode == 0;
      }
    }
    if (made) {
      if (!Platform.isWindows) {
        check(!checker.check('$linkPath/../secret.txt', 'read').allowed,
            'policy link parent');
      }
      check(!checker.check('$linkPath/new.txt', 'write').allowed,
          'policy missing through link');
      if (!Platform.isWindows) {
        final dangling = '$grant/dangling';
        try {
          Link(dangling).createSync('${outside.path}/new.txt');
        } on FileSystemException {
          // A platform without symlink support cannot exercise this case.
        }
        if (FileSystemEntity.isLinkSync(dangling)) {
          check(!checker.check(dangling, 'write').allowed,
              'policy dangling link');
        } else {
          print('policy dangling link test skipped: link creation unavailable');
        }
      }
      if (Platform.isWindows) {
        Process.runSync('cmd', ['/c', 'rmdir', linkPath.replaceAll('/', '\\')]);
      } else if (FileSystemEntity.isLinkSync(linkPath)) {
        Link(linkPath).deleteSync();
      }
    } else {
      print('policy link test skipped: link creation unavailable');
    }
  } finally {
    root.deleteSync(recursive: true);
  }

  final messages = <Message>[Message.text(roleSystem, 'sys')];
  for (var index = 0; index < 10; index++) {
    messages.add(Message.text(roleUser, 'message $index'));
  }
  check(estimateTokens(messages) == 64, 'context estimate');
  final (output, ok) =
      const ContextBudget(maxTokens: 30, keepRecent: 2).compact(messages);
  check(ok, 'context compact');
  check(estimateTokens(output) == 25, 'context compact tokens');
  check(output[1].content == '[context compacted: 8 older messages omitted]',
      'context marker');

  check(
      PiiRedactor().redact('email a@b.com') == 'email [REDACTED:email]', 'pii');
  final rawPiiSink = RecordingSink();
  final redactedPiiSink = PiiRedactedSink(rawPiiSink, PiiRedactor());
  final piiEvent = Event(type: 'tool', sessionId: 's1', runId: 'r1', data: {
    'email': 'a@b.com',
    'nested': {'note': 'ssn 123-45-6789'},
  });
  redactedPiiSink.emit(piiEvent);
  check((piiEvent.data as Map)['email'] == 'a@b.com', 'pii sink original');
  check(rawPiiSink.events.length == 1, 'pii sink delivered');
  final deliveredPiiEvent = rawPiiSink.events.first;
  check((deliveredPiiEvent.data as Map)['email'] == '[REDACTED:email]',
      'pii sink email');
  check(
      ((deliveredPiiEvent.data as Map)['nested'] as Map)['note'] ==
          'ssn [REDACTED:ssn]',
      'pii sink nested');
  check(deliveredPiiEvent.type == 'tool' &&
      deliveredPiiEvent.sessionId == 's1' &&
      deliveredPiiEvent.runId == 'r1', 'pii sink metadata');
  dynamic deepData = {'email': 'a@b.com'};
  for (var i = 0; i < 34; i += 1) {
    deepData = {'nested': deepData};
  }
  final boundedCases = <dynamic>[
    deepData,
    {
      'items': List.generate(4096, (_) => 'x')
    },
    {'value': 'x' * ((1 << 20) + 1)},
  ];
  for (final boundedData in boundedCases) {
    final boundedSink = RecordingSink();
    final boundedWrapped = PiiRedactedSink(boundedSink, PiiRedactor());
    Object? boundedError;
    try {
      boundedWrapped.emit(Event(
          type: 'tool',
          sessionId: 's1',
          runId: 'r1',
          data: boundedData));
    } on PraxoError catch (error) {
      boundedError = error;
    }
    check((boundedError as PraxoError?)?.code == 'POLICY_ERROR',
        'pii sink bounded rejection');
    check(boundedSink.events.isEmpty, 'pii sink skipped after rejection');
  }
  final structured = StructuredOutput(
    schema: Json.parse(
        '{"type":"object","properties":{"value":{"type":"integer"}},"required":["value"]}'),
  );
  final (text, code) = structured.apply('{"value":1}');
  check(text == '{"value":1}' && code == null, 'structured');

  final limit = CallLimit(modelLimit: 1, toolLimit: 0);
  limit.beforeModel();
  var caught = false;
  try {
    limit.beforeModel();
  } on PraxoError {
    caught = true;
  }
  check(caught, 'call limit');

  final selection = ToolSelection(['echo']);
  final tools = [const ToolSpec(name: 'echo'), const ToolSpec(name: 'other')];
  check(selection.filter(tools).length == 1, 'tool selection');
  caught = false;
  try {
    selection.reject('other');
  } on PraxoError {
    caught = true;
  }
  check(caught, 'tool selection reject');

  final handler = fallbackModel(
    (request) => Response(message: Message.assistant('fallback')),
  )((request) {
    throw const PraxoError('PRIMARY_FAILED', 'primary');
  });
  check(handler(const Request()).message.content == 'fallback', 'fallback');

  final specRegistry = Registry()
    ..register(FuncTool('echo', 'Echo', (arguments) => arguments))
    ..register(_SpecTool());
  final specs = specRegistry.specs();
  check(specs.length == 2, 'tool spec count');
  check(specs[0].name == 'custom' && specs[0].risk == 'read' &&
      specs[0].parameters?['type'] == 'object', 'tool spec provider metadata');
  check(specs[1].name == 'echo' && specs[1].description == 'Echo' &&
      specs[1].parameters == null, 'tool spec default metadata');

  var invocations = 0;
  final registry = Registry();
  registry.register(FuncTool('echo', 'Echo', (arguments) {
    invocations++;
    return arguments;
  }));
  final sink = RecordingSink();
  final options = AgentOptions(
    _TestModel([
      Message(
        role: roleAssistant,
        content: '',
        toolCalls: [
          const ToolCall(id: 'c1', name: 'echo', arguments: {'text': 'hi'})
        ],
      ),
      Message.assistant('done'),
    ]),
    tools: registry,
    events: sink,
  );
  final result = runAgent(options, const Session(id: 's1'), 'go');
  check(result.output == 'done' && result.steps == 2 && invocations == 1,
      'agent loop');
  check(sink.types.join(',') == 'run.started,tool.call,run.completed',
      'agent events');

  final startupSink = FailingSink();
  var startupFailed = false;
  try {
    runAgent(
      AgentOptions(StaticModel('ok'), events: startupSink),
      const Session(id: 's1'),
      'go',
    );
  } on PraxoError catch (error) {
    startupFailed = error.code == 'SINK_FAILED';
  }
  check(startupFailed, 'startup event failure');
  check(startupSink.types.join(',') == 'run.started,run.failed',
      'startup event failure events');

  final defaultGuards = AgentOptions(StaticModel('ok'));
  check(!defaultGuards.requirePolicy && !defaultGuards.requireToolScope,
      'safe-default guards off by default');
  check(runAgent(defaultGuards, const Session(id: 's1'), 'go').output == 'ok',
      'defaults preserve behavior');

  var policyGuard = false;
  try {
    Agent(AgentOptions(StaticModel('ok'), requirePolicy: true));
  } on PraxoError catch (error) {
    policyGuard = error.code == 'AGENT_INVALID_OPTIONS';
  }
  check(policyGuard, 'require policy rejects missing policy');

  final guardedPolicy = Agent(AgentOptions(
    StaticModel('ok'),
    requirePolicy: true,
    policy: (action) => const Decision(allowed: true),
  ));
  check(guardedPolicy.options.policy != null,
      'require policy accepts configured policy');

  final policyFailureModel = _HitlModel();
  var policyFailureCode = '';
  try {
    runAgent(
      AgentOptions(
        policyFailureModel,
        requirePolicy: true,
        policy: (_) => throw StateError('policy backend unavailable'),
      ),
      const Session(id: 'policy-failure'),
      'go',
    );
  } on PraxoError catch (error) {
    policyFailureCode = error.code;
  }
  check(
      policyFailureCode == 'POLICY_ERROR' && policyFailureModel.calls == 0,
      'legacy policy backend failure classified');

  var scopeGuard = false;
  try {
    Agent(AgentOptions(StaticModel('ok'), requireToolScope: true));
  } on PraxoError catch (error) {
    scopeGuard = error.code == 'AGENT_INVALID_OPTIONS';
  }
  check(scopeGuard, 'require tool scope rejects empty allowed tools');

  final guardedScope = Agent(AgentOptions(
    StaticModel('ok'),
    requireToolScope: true,
    allowedTools: const ['echo'],
  ));
  check(guardedScope.options.allowedTools.isNotEmpty,
      'require tool scope accepts allowed tools');

  final approveEffects = <int>[0];
  final approveEvents = RecordingSink();
  final approveOutput = _runHitl(
    approveEffects,
    (_) => const InterruptDecision(action: interruptApprove),
    events: approveEvents,
  );
  check(approveEffects[0] == 1 && approveOutput.contains('written'),
      'hitl approve');
  check(
      approveEvents.types.join(',') ==
          'run.started,tool.interrupt,tool.call,run.completed',
      'hitl approve events');

  final fallbackEffects = <int>[0];
  final fallbackOutput = _runHitl(
    fallbackEffects,
    null,
    approval: (_) => true,
  );
  check(fallbackEffects[0] == 1 && fallbackOutput.contains('written'),
      'hitl approval fallback');

  var fallbackDenied = false;
  try {
    _runHitl(<int>[0], null, approval: (_) => false);
  } on PraxoError catch (error) {
    fallbackDenied = error.code == 'AGENT_APPROVAL_DENIED';
  }
  check(fallbackDenied, 'hitl approval fallback denial');

  final editEffects = <int>[0];
  var editDenied = false;
  try {
    _runHitl(
      editEffects,
      (_) => const InterruptDecision(
        action: interruptEdit,
        arguments: {'text': 'hello', 'visibility': 'private'},
      ),
    );
  } on PraxoError catch (error) {
    editDenied = error.code == 'AGENT_POLICY_DENIED';
  }
  check(editDenied && editEffects[0] == 0, 'hitl edit reauthorization denial');

  final editBackendEffects = <int>[0];
  var editBackendCode = '';
  try {
    _runHitl(
      editBackendEffects,
      (_) => const InterruptDecision(
        action: interruptEdit,
        arguments: {'text': 'hello', 'visibility': 'private'},
      ),
      policy: (action) {
        if (action.kind == 'tool.invoke' &&
            action.arguments?['visibility'] == 'private') {
          throw StateError('policy backend unavailable');
        }
        return _allowPublicNote(action);
      },
    );
  } on PraxoError catch (error) {
    editBackendCode = error.code;
  }
  check(
      editBackendCode == 'POLICY_ERROR' && editBackendEffects[0] == 0,
      'hitl edit policy backend failure zero effects');

  final rejectEffects = <int>[0];
  var rejectDenied = false;
  try {
    _runHitl(
      rejectEffects,
      (_) => const InterruptDecision(
        action: interruptReject,
        reason: 'not allowed',
      ),
    );
  } on PraxoError catch (error) {
    rejectDenied = error.code == 'AGENT_APPROVAL_DENIED' &&
        error.message.contains('not allowed');
  }
  check(rejectDenied && rejectEffects[0] == 0, 'hitl reject');

  final respondEffects = <int>[0];
  final respondOutput = _runHitl(
    respondEffects,
    (_) => const InterruptDecision(
      action: interruptRespond,
      response: 'human answer',
    ),
  );
  check(respondEffects[0] == 0 && respondOutput.contains('human answer'),
      'hitl respond');

  final unhandledEffects = <int>[0];
  var unhandled = false;
  try {
    _runHitl(unhandledEffects, null);
  } on PraxoError catch (error) {
    unhandled = error.code == 'AGENT_INTERRUPT_UNHANDLED';
  }
  check(unhandled && unhandledEffects[0] == 0, 'hitl unhandled');

  var invalidDecision = false;
  try {
    _runHitl(<int>[0], (_) => const InterruptDecision(action: 'bogus'));
  } on PraxoError catch (error) {
    invalidDecision = error.code == 'AGENT_INTERRUPT_DECISION_INVALID';
  }
  check(invalidDecision, 'hitl invalid decision');

  var editMissingArguments = false;
  try {
    _runHitl(<int>[0], (_) => const InterruptDecision(action: interruptEdit));
  } on PraxoError catch (error) {
    editMissingArguments = error.code == 'AGENT_INTERRUPT_DECISION_INVALID';
  }
  check(editMissingArguments, 'hitl edit requires arguments');

  final recorded = <String, dynamic>{};
  final adapter = OpenAICompatibleModel(
    baseUrl: 'https://api.example.com/v1/',
    model: 'provider-model',
    apiKey: 'secret',
    transport: (path, payload) {
      recorded['path'] = path;
      recorded['payload'] = payload;
      return {
        'choices': [
          {
            'message': {
              'content': 'done',
              'tool_calls': [
                {
                  'id': 'call-1',
                  'type': 'function',
                  'function': {
                    'name': 'echo',
                    'arguments': '{"text":"hi"}',
                  },
                }
              ],
            },
            'finish_reason': 'tool_calls',
          }
        ],
        'usage': {'prompt_tokens': 3, 'completion_tokens': 2},
      };
    },
  );
  final adapterRequest = Request(
    messages: [
      Message.text(roleSystem, 'sys'),
      Message.text(roleUser, 'hi'),
      Message(
        role: roleAssistant,
        content: '',
        toolCalls: [
          const ToolCall(id: 'c1', name: 'echo', arguments: {'text': 'hi'})
        ],
      ),
      Message.tool('{"ok":true}', 'c1'),
    ],
    tools: [
      const ToolSpec(
          name: 'echo', description: 'Echo', parameters: {'type': 'object'})
    ],
    toolChoice: 'auto',
  );
  final adapterResponse = adapter.generate(adapterRequest);
  check(recorded['path'] == '/chat/completions', 'adapter path');
  final payload = recorded['payload'] as Map<String, dynamic>;
  check(payload['model'] == 'provider-model', 'adapter model');
  check(payload['tool_choice'] == 'auto', 'adapter tool choice');
  final payloadTools = payload['tools'] as List;
  check((payloadTools.first as Map)['type'] == 'function', 'adapter tool type');
  final payloadMessages = payload['messages'] as List;
  check((payloadMessages[2] as Map)['tool_calls'] != null,
      'adapter assistant calls');
  check((payloadMessages[3] as Map)['tool_call_id'] == 'c1', 'adapter tool id');
  check(adapterResponse.message.content == 'done', 'adapter content');
  check(adapterResponse.message.toolCalls.single.arguments['text'] == 'hi',
      'adapter arguments');
  check(
      adapterResponse.usage.inputTokens == 3 &&
          adapterResponse.usage.outputTokens == 2,
      'adapter usage');
  check(adapterResponse.finishReason == 'tool_calls', 'adapter finish');

  var streamFlag = false;
  final streamDeltas = <String>[];
  final streamAdapter = OpenAICompatibleModel(
    baseUrl: 'https://api.example.com/v1',
    model: 'provider-model',
    streamTransport: (path, payload) {
      check(path == '/chat/completions', 'adapter stream path');
      streamFlag = payload['stream'] == true;
      return 'data: {"choices":[{"delta":{"content":"he"}}]}\n\n'
          'data: {"choices":[{"delta":{"content":"llo"}}]}\n\n'
          'data: {"choices":[{"delta":{"tool_calls":[{"index":0,'
          '"id":"call-1","function":{"name":"ec",'
          '"arguments":"{\\"text\\":"}}]}}]}\n\n'
          'data: {"choices":[{"delta":{"tool_calls":[{"index":0,'
          '"function":{"name":"ho","arguments":"\\"hi\\"}"}}]}}],'
          '"usage":{"prompt_tokens":4,"completion_tokens":2}}\n\n'
          'data: {"choices":[{"delta":{},"finish_reason":"tool_calls"}]}\n\n'
          'data: [DONE]\n\n';
    },
  );
  final streamResponse = streamAdapter.generateStream(
    adapterRequest,
    streamDeltas.add,
  );
  check(streamFlag, 'adapter stream flag');
  check(streamDeltas.length == 2 &&
      streamDeltas[0] == 'he' &&
      streamDeltas[1] == 'llo', 'adapter stream deltas');
  check(streamResponse.message.content == 'hello', 'adapter stream content');
  check(streamResponse.message.toolCalls.single.id == 'call-1',
      'adapter stream call id');
  check(streamResponse.message.toolCalls.single.name == 'echo',
      'adapter stream call name');
  check(streamResponse.message.toolCalls.single.arguments['text'] == 'hi',
      'adapter stream arguments');
  check(streamResponse.usage.inputTokens == 4 &&
      streamResponse.usage.outputTokens == 2, 'adapter stream usage');
  check(streamResponse.finishReason == 'tool_calls',
      'adapter stream finish');

  final agentStreamAdapter = OpenAICompatibleModel(
    baseUrl: 'https://api.example.com/v1',
    model: 'provider-model',
    streamTransport: (path, payload) =>
        'data: {"choices":[{"delta":{"content":"ok"}}]}\n\n'
        'data: {"choices":[{"delta":{},"finish_reason":"stop"}]}\n\n'
        'data: [DONE]\n\n',
  );
  final agentDeltas = <String>[];
  final agentResult = Agent(AgentOptions(
    agentStreamAdapter,
    onDelta: agentDeltas.add,
  )).run(const Session(id: 's1'), 'go');
  check(agentResult.output == 'ok', 'adapter agent stream output');
  check(agentDeltas.length == 1 && agentDeltas[0] == 'ok',
      'adapter agent stream deltas');

  var httpCode = '';
  try {
    OpenAICompatibleModel.decodeHttpResponse(503, 'down');
  } on PraxoError catch (error) {
    httpCode = error.code;
  }
  check(httpCode == 'PROVIDER_HTTP', 'adapter http error');

  var invalidCode = '';
  try {
    OpenAICompatibleModel(
      baseUrl: 'https://api.example.com',
      model: 'm',
      transport: (path, payload) => {
        'choices': [
          {
            'message': {
              'tool_calls': [
                {
                  'id': 'c',
                  'function': {'name': 'x', 'arguments': '{bad'},
                }
              ],
            },
          }
        ],
      },
    ).generate(const Request());
  } on PraxoError catch (error) {
    invalidCode = error.code;
  }
  check(invalidCode == 'PROVIDER_RESPONSE', 'adapter invalid arguments');

  var missingCode = '';
  try {
    OpenAICompatibleModel(baseUrl: '', model: 'm').generate(const Request());
  } on PraxoError catch (error) {
    missingCode = error.code;
  }
  check(missingCode == 'PROVIDER_HTTP', 'adapter missing base url');

  final stalled = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final stalledSubscriptions = <StreamSubscription<dynamic>>[];
  stalled.listen((socket) {
    stalledSubscriptions.add(socket.listen((_) {}));
  });
  try {
    final stalledBase = 'http://127.0.0.1:${stalled.port}/v1';
    final syncCalls = <String, dynamic Function()>{
      'openai generate': () => OpenAICompatibleModel(
              baseUrl: stalledBase, model: 'm')
            .generate(const Request()),
      'openai stream': () => OpenAICompatibleModel(
              baseUrl: stalledBase, model: 'm')
            .generateStream(const Request(), (_) {}),
      'provider postSync': () => postSync(
          uri: Uri.parse('$stalledBase/chat/completions'),
          payload: const <String, dynamic>{},
          headers: const <String, String>{},
          timeout: const Duration(milliseconds: 50)),
      'provider postTextSync': () => postTextSync(
          uri: Uri.parse('$stalledBase/chat/completions'),
          payload: const <String, dynamic>{},
          headers: const <String, String>{},
          timeout: const Duration(milliseconds: 50)),
      'anthropic generate': () => AnthropicModel(
              baseUrl: stalledBase, model: 'm', apiKey: 'k')
            .generate(const Request()),
      'gemini generate': () => GeminiModel(
              baseUrl: stalledBase, model: 'm', apiKey: 'k')
            .generate(const Request()),
    };
    for (final entry in syncCalls.entries) {
      final watch = Stopwatch()..start();
      Object? error;
      try {
        entry.value();
      } catch (caught) {
        error = caught;
      }
      watch.stop();
      check(error is PraxoError && error.code == 'PROVIDER_HTTP',
          '${entry.key} fails closed without bounded sync transport: $error');
      check(watch.elapsedMilliseconds < 1000,
          '${entry.key} did not block on stalled server');
    }
  } finally {
    for (final subscription in stalledSubscriptions) {
      await subscription.cancel();
    }
    await stalled.close();
  }

  final asyncResponse = await OpenAICompatibleModel(
    baseUrl: 'https://api.example.com',
    model: 'm',
    asyncTransport: (path, payload) async => {
      'choices': [
        {
          'message': {'content': 'async'},
        }
      ],
    },
  ).generateAsync(const Request());
  check(asyncResponse.message.content == 'async', 'adapter async');

  final anthropicRecorded = <String, dynamic>{};
  final anthropic = AnthropicModel(
    model: 'claude-test',
    apiKey: 'ak',
    transport: (path, payload) {
      anthropicRecorded['path'] = path;
      anthropicRecorded['payload'] = payload;
      return {
        'content': [
          {'type': 'text', 'text': 'hello'},
          {
            'type': 'tool_use',
            'id': 'tool-1',
            'name': 'echo',
            'input': {'text': 'hi'},
          }
        ],
        'stop_reason': 'end_turn',
        'usage': {
          'input_tokens': 3,
          'output_tokens': 4,
          'cache_read_input_tokens': 2,
        },
      };
    },
  );
  final providerRequest = Request(
    messages: [
      Message.text(roleSystem, 'be brief'),
      Message.text(roleUser, 'hi'),
    ],
    tools: [
      const ToolSpec(
          name: 'echo', description: 'Echo', parameters: {'type': 'object'})
    ],
    toolChoice: 'auto',
  );
  final anthropicResponse = anthropic.generate(providerRequest);
  check(anthropicRecorded['path'] == '/v1/messages', 'anthropic path');
  final anthropicPayload =
      anthropicRecorded['payload'] as Map<String, dynamic>;
  check(anthropicPayload['system'] == 'be brief', 'anthropic system');
  check((anthropicPayload['tools'] as List).isNotEmpty, 'anthropic tools');
  check(anthropicResponse.message.content == 'hello', 'anthropic content');
  check(anthropicResponse.message.toolCalls.single.id == 'tool-1',
      'anthropic call id');
  check(anthropicResponse.usage.cachedTokens == 2, 'anthropic cached');

  final anthropicEvents = [
    {
      'type': 'message_start',
      'message': {
        'usage': {'input_tokens': 4, 'cache_read_input_tokens': 1}
      }
    },
    {
      'type': 'content_block_start',
      'index': 0,
      'content_block': {'type': 'text', 'text': ''}
    },
    {
      'type': 'content_block_delta',
      'index': 0,
      'delta': {'type': 'text_delta', 'text': 'he'}
    },
    {
      'type': 'content_block_delta',
      'index': 0,
      'delta': {'type': 'text_delta', 'text': 'llo'}
    },
    {
      'type': 'content_block_start',
      'index': 1,
      'content_block': {
        'type': 'tool_use',
        'id': 'call-1',
        'name': 'echo',
        'input': <String, dynamic>{}
      }
    },
    {
      'type': 'content_block_delta',
      'index': 1,
      'delta': {'type': 'input_json_delta', 'partial_json': '{"text":'}
    },
    {
      'type': 'content_block_delta',
      'index': 1,
      'delta': {'type': 'input_json_delta', 'partial_json': '"hi"}'}
    },
    {
      'type': 'message_delta',
      'delta': {'stop_reason': 'tool_use'},
      'usage': {'output_tokens': 2}
    },
    {'type': 'message_stop'},
  ];
  final anthropicStreamText = anthropicEvents
      .map((event) => 'data: ${Json.stringify(event)}')
      .join('\n\n');
  final anthropicStream = AnthropicModel(
    model: 'claude-test',
    apiKey: 'ak',
    streamTransport: (path, payload) {
      check(path == '/v1/messages', 'anthropic stream path');
      check(payload['stream'] == true, 'anthropic stream flag');
      return anthropicStreamText;
    },
  );
  final anthropicDeltas = <String>[];
  final anthropicStreamResponse = anthropicStream.generateStream(
    providerRequest,
    anthropicDeltas.add,
  );
  check(anthropicDeltas.join() == 'hello', 'anthropic stream deltas');
  check(anthropicStreamResponse.message.content == 'hello',
      'anthropic stream content');
  check(anthropicStreamResponse.message.toolCalls.single.id == 'call-1',
      'anthropic stream call id');
  check(anthropicStreamResponse.message.toolCalls.single.arguments['text'] ==
      'hi', 'anthropic stream args');
  check(anthropicStreamResponse.usage.inputTokens == 4,
      'anthropic stream input tokens');
  check(anthropicStreamResponse.usage.outputTokens == 2,
      'anthropic stream output tokens');
  check(anthropicStreamResponse.usage.cachedTokens == 1,
      'anthropic stream cached');
  check(anthropicStreamResponse.finishReason == 'tool_use',
      'anthropic stream finish');

  final geminiRecorded = <String, dynamic>{};
  final gemini = GeminiModel(
    model: 'gemini-test',
    apiKey: 'gk',
    transport: (path, payload) {
      geminiRecorded['path'] = path;
      geminiRecorded['payload'] = payload;
      return {
        'candidates': [
          {
            'content': {
              'parts': [
                {'text': 'hello'},
                {
                  'functionCall': {
                    'name': 'echo',
                    'args': {'text': 'hi'},
                  }
                }
              ],
            },
            'finishReason': 'STOP',
          }
        ],
        'usageMetadata': {
          'promptTokenCount': 3,
          'candidatesTokenCount': 4,
        },
      };
    },
  );
  final geminiResponse = gemini.generate(providerRequest);
  check((geminiRecorded['path'] as String).endsWith(':generateContent'),
      'gemini path');
  final geminiPayload = geminiRecorded['payload'] as Map<String, dynamic>;
  check(
      ((geminiPayload['system_instruction'] as Map)['parts'] as List).isNotEmpty,
      'gemini system');
  check(geminiPayload['toolConfig'] != null, 'gemini tools');
  check(geminiResponse.message.toolCalls.single.name == 'echo',
      'gemini call name');
  check(geminiResponse.usage.inputTokens == 3, 'gemini usage');

  final geminiStreamed = <String, dynamic>{};
  final geminiStream = GeminiModel(
    model: 'gemini-test',
    apiKey: 'gk',
    streamTransport: (path, payload) {
      geminiStreamed['path'] = path;
      geminiStreamed['payload'] = payload;
      return 'data: {"candidates":[{"content":{"parts":[{"text":"he"}]}}]}\n\n'
          'data: {"candidates":[{"content":{"parts":[{"text":"llo"},'
          '{"functionCall":{"name":"echo","args":{"text":"hi"}}}]},'
          '"finishReason":"STOP"}],"usageMetadata":{"promptTokenCount":4,'
          '"candidatesTokenCount":2,"cachedContentTokenCount":1}}';
    },
  );
  final geminiDeltas = <String>[];
  final geminiStreamResponse =
      geminiStream.generateStream(providerRequest, geminiDeltas.add);
  check((geminiStreamed['path'] as String).contains(':streamGenerateContent'),
      'gemini stream path');
  check((geminiStreamed['path'] as String).contains('alt=sse'),
      'gemini stream alt');
  check(geminiDeltas.join() == 'hello', 'gemini stream deltas');
  check(geminiStreamResponse.message.content == 'hello',
      'gemini stream content');
  check(geminiStreamResponse.message.toolCalls.single.name == 'echo',
      'gemini stream call');
  check(geminiStreamResponse.usage.inputTokens == 4, 'gemini stream usage');
  check(geminiStreamResponse.usage.outputTokens == 2, 'gemini stream output');
  check(geminiStreamResponse.usage.cachedTokens == 1, 'gemini stream cached');
  check(geminiStreamResponse.finishReason == 'STOP', 'gemini stream finish');

  final anthropicAsync = await AnthropicModel(
    model: 'claude-test',
    apiKey: 'ak',
    asyncTransport: (path, payload) async => {
      'content': [
        {'type': 'text', 'text': 'async'},
      ],
    },
  ).generateAsync(const Request());
  check(anthropicAsync.message.content == 'async', 'anthropic async');

  final geminiAsync = await GeminiModel(
    model: 'gemini-test',
    apiKey: 'gk',
    asyncTransport: (path, payload) async => {
      'candidates': [
        {
          'content': {
            'parts': [
              {'text': 'async'},
            ],
          },
        }
      ],
    },
  ).generateAsync(const Request());
  check(geminiAsync.message.content == 'async', 'gemini async');

  final fakeMcp = _FakeMcpTransport();
  final mcp = McpClient(transport: fakeMcp);
  await mcp.start();
  check(mcp.protocolVersion == '2024-11-05', 'mcp protocol version');
  check(mcp.serverInfo['name'] == 'fake', 'mcp server info');
  final mcpTools = await mcp.listTools();
  check(
      mcpTools.map((tool) => tool['name']).join(',') == 'add,echo',
      'mcp paginated tools');
  check(await mcp.callTool('echo', {'text': 'hi'}) is Map,
      'mcp structured tool');
  check(await mcp.callTool('text') == 'hello', 'mcp text tool');
  String? mcpError;
  try {
    await mcp.callTool('fail');
  } on PraxoError catch (error) {
    mcpError = error.code;
  }
  check(mcpError == 'MCP_TOOL_ERROR', 'mcp tool error');
  await mcp.close();
  check(fakeMcp.closed, 'mcp closed');

  final httpSeen = <Map<String, dynamic>>[];
  final httpServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  httpServer.listen((request) async {
    if (request.method == 'DELETE') {
      httpSeen.add({'method': 'DELETE', 'headers': <String, String>{}});
      request.response.statusCode = 200;
      await request.response.close();
      return;
    }
    final body = await utf8.decoder.bind(request).join();
    final message = jsonDecode(body) as Map<String, dynamic>;
    httpSeen.add({
      'method': message['method'],
      'headers': {
        'mcp-session-id': request.headers.value('mcp-session-id') ?? '',
        'mcp-protocol-version':
            request.headers.value('mcp-protocol-version') ?? '',
      },
    });
    final id = message['id'];
    final method = message['method'];
    if (method == 'initialize') {
      request.response.headers.contentType = ContentType.json;
      request.response.headers.set('mcp-session-id', 'sess-1');
      request.response.write(jsonEncode({
        'jsonrpc': '2.0',
        'id': id,
        'result': {
          'protocolVersion': '2025-03-26',
          'capabilities': <String, dynamic>{},
          'serverInfo': {'name': 'fake-http', 'version': '1'},
        },
      }));
    } else if ((method as String).startsWith('notifications/')) {
      request.response.statusCode = 202;
    } else if (method == 'tools/list') {
      request.response.headers.contentType = ContentType.json;
      request.response.write(jsonEncode({
        'jsonrpc': '2.0',
        'id': id,
        'result': {
          'tools': [
            {
              'name': 'echo',
              'description': 'Echo input',
              'inputSchema': {
                'type': 'object',
                'properties': {
                  'text': {'type': 'string'},
                },
                'required': ['text'],
              },
            },
          ],
        },
      }));
    } else if (method == 'tools/call') {
      final payload = jsonEncode({
        'jsonrpc': '2.0',
        'id': id,
        'result': {
          'content': [
            {'type': 'text', 'text': 'sse-ok'},
          ],
        },
      });
      request.response.headers.contentType =
          ContentType('text', 'event-stream');
      request.response.write('event: message\ndata: $payload\n\n');
    } else {
      request.response.headers.contentType = ContentType.json;
      request.response.write(
          jsonEncode({'jsonrpc': '2.0', 'id': id, 'result': <String, dynamic>{}}));
    }
    await request.response.close();
  });

  final httpTransport = McpStreamableHttpTransport(
    endpoint: 'http://127.0.0.1:${httpServer.port}/mcp',
  );
  final httpMcp = McpClient(
    transport: httpTransport,
    requestedProtocolVersion: '2025-03-26',
  );
  await httpMcp.start();
  check(httpMcp.protocolVersion == '2025-03-26', 'http mcp protocol version');
  final httpTools = await httpMcp.listTools();
  check(httpTools.map((tool) => tool['name']).join(',') == 'echo',
      'http mcp tools');
  check(await httpMcp.callTool('echo', {'text': 'hi'}) == 'sse-ok',
      'http mcp sse call');
  await httpMcp.close();
  final listed = httpSeen.where((item) => item['method'] == 'tools/list');
  check(
      listed.any((item) =>
          (item['headers'] as Map)['mcp-session-id'] == 'sess-1'),
      'http mcp session header');
  check(
      httpSeen.any((item) =>
          (item['headers'] as Map)['mcp-protocol-version'] == '2025-03-26'),
      'http mcp protocol header');
  check(httpSeen.any((item) => item['method'] == 'DELETE'), 'http mcp delete');
  await httpServer.close(force: true);

  final redirectServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  var redirectTargetHit = false;
  redirectServer.listen((request) async {
    await request.drain<void>();
    if (request.uri.path == '/target') {
      redirectTargetHit = true;
      request.response.statusCode = 200;
      await request.response.close();
      return;
    }
    request.response.statusCode = 302;
    request.response.headers.set('location', '/target');
    await request.response.close();
  });
  final redirectTransport = McpStreamableHttpTransport(
    endpoint: 'http://127.0.0.1:${redirectServer.port}/mcp',
  );
  String? redirectError;
  try {
    await redirectTransport.request(
        'initialize', <String, dynamic>{}, const Duration(seconds: 2));
  } on PraxoError catch (error) {
    redirectError = error.code;
  }
  check(redirectError == 'MCP_TRANSPORT', 'http mcp redirect refused');
  check(!redirectTargetHit, 'http mcp redirect target not followed');
  await redirectTransport.close();
  await redirectServer.close(force: true);

  final oversizeServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  const oversizeLength = (8 << 20) + 1;
  oversizeServer.listen((request) async {
    await request.drain<void>();
    request.response.statusCode = 200;
    request.response.headers.contentType = ContentType.json;
    request.response.contentLength = oversizeLength;
    final chunk = List<int>.filled(64 * 1024, 0x78);
    var remaining = oversizeLength;
    try {
      while (remaining > 0) {
        final take = remaining < chunk.length ? remaining : chunk.length;
        request.response.add(
            take == chunk.length ? chunk : chunk.sublist(0, take));
        await request.response.flush();
        remaining -= take;
      }
      await request.response.close();
    } catch (_) {
      // The client cancels after exceeding the response budget.
    }
  });
  final oversizeTransport = McpStreamableHttpTransport(
    endpoint: 'http://127.0.0.1:${oversizeServer.port}/mcp',
  );
  String? oversizeError;
  try {
    await oversizeTransport.request(
        'initialize', <String, dynamic>{}, const Duration(seconds: 5));
  } on PraxoError catch (error) {
    if (error.code == 'MCP_TRANSPORT' &&
        error.message.contains('too large')) {
      oversizeError = error.code;
    }
  }
  check(oversizeError == 'MCP_TRANSPORT', 'http mcp response bounded');
  await oversizeTransport.close();
  await oversizeServer.close(force: true);

  final slowServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  slowServer.listen((request) async {
    await request.drain<void>();
    await Future<void>.delayed(const Duration(milliseconds: 500));
    try {
      request.response.headers.contentType = ContentType.json;
      request.response.write('{}');
      await request.response.close();
    } catch (_) {
      // The client timed out and closed the connection.
    }
  });
  final slowTransport = McpStreamableHttpTransport(
    endpoint: 'http://127.0.0.1:${slowServer.port}/mcp',
  );
  String? httpHeaderTimeout;
  try {
    await slowTransport.request(
        'initialize', <String, dynamic>{}, const Duration(milliseconds: 100));
  } on PraxoError catch (error) {
    httpHeaderTimeout = error.code;
  }
  check(httpHeaderTimeout == 'MCP_TIMEOUT', 'http mcp header timeout');
  await slowTransport.close();
  await slowServer.close(force: true);

  final stallServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  stallServer.listen((request) async {
    await request.drain<void>();
    request.response.statusCode = 200;
    request.response.headers.contentType = ContentType.json;
    request.response.contentLength = 2;
    try {
      request.response.add([0x7b]);
      await request.response.flush();
      await Future<void>.delayed(const Duration(milliseconds: 500));
      request.response.add([0x7d]);
      await request.response.close();
    } catch (_) {
      // The client timed out and closed the connection.
    }
  });
  final stallTransport = McpStreamableHttpTransport(
    endpoint: 'http://127.0.0.1:${stallServer.port}/mcp',
  );
  String? httpBodyTimeout;
  try {
    await stallTransport.request(
        'initialize', <String, dynamic>{}, const Duration(milliseconds: 100));
  } on PraxoError catch (error) {
    httpBodyTimeout = error.code;
  }
  check(httpBodyTimeout == 'MCP_TIMEOUT', 'http mcp body timeout');
  await stallTransport.close();
  await stallServer.close(force: true);

  String? httpRejected;
  try {
    McpStreamableHttpTransport(endpoint: 'http://example.com/mcp');
  } on PraxoError catch (error) {
    httpRejected = error.code;
  }
  check(httpRejected == 'MCP_TRANSPORT', 'http mcp https required');

  String? harmovelaPath;
  Map<String, dynamic>? harmovelaEnvelope;
  final harmovelaTransport = (String baseUrl, String path, String body,
      Map<String, String> headers) {
    harmovelaPath = path;
    check(headers['content-type'] == 'application/json',
        'harmovela content type');
    harmovelaEnvelope = Json.parse(body) as Map<String, dynamic>;
    return const HarmovelaResponse(204, '');
  };
  final harmovelaSink = HarmovelaSink(
    baseUrl: 'http://127.0.0.1:8790/aep/api/',
    transport: harmovelaTransport,
    clock: () => (seconds: 1700000000, nanos: 123456789),
  );
  harmovelaSink.emit(const Event(
    type: 'tool.call',
    sessionId: 's1',
    runId: 'run-123',
    data: {'name': 'echo'},
  ));
  check(harmovelaPath == '/events', 'harmovela path');
  final envelope = harmovelaEnvelope!;
  check(envelope['spec_version'] == '0.2', 'harmovela spec version');
  check(envelope['id'] == 'run-123-1700000000123456789', 'harmovela id');
  check(envelope['type'] == 'tool.call', 'harmovela type');
  check(envelope['source'] == 'praxo-core', 'harmovela source');
  check(envelope['created_at'] == '2023-11-14T22:13:20.123456789Z',
      'harmovela created_at');
  final harmovelaPayload = envelope['payload'] as Map<String, dynamic>;
  check(harmovelaPayload['name'] == 'echo', 'harmovela payload name');
  check(harmovelaPayload['session_id'] == 's1', 'harmovela payload session');
  check(harmovelaPayload['run_id'] == 'run-123', 'harmovela payload run');

  final harmovelaFailure = HarmovelaSink(
    baseUrl: 'http://127.0.0.1:8790/aep/api',
    transport: (baseUrl, path, body, headers) =>
        const HarmovelaResponse(500, 'boom'),
    clock: () => (seconds: 1700000000, nanos: 0),
  );
  Object? harmovelaError;
  try {
    harmovelaFailure.emit(
        const Event(type: 'tool.call', sessionId: 's1', runId: 'run-123'));
  } on PraxoError catch (error) {
    harmovelaError = error;
  }
  check(harmovelaError is PraxoError, 'harmovela error type');
  final failure = harmovelaError as PraxoError;
  check(failure.code == 'HARMOVELA_HTTP', 'harmovela error code');
  check(failure.message.contains('500'), 'harmovela error status');
  check(failure.message.contains('boom'), 'harmovela error body');

  Object? harmovelaMissing;
  try {
    HarmovelaSink(
      baseUrl: '',
      transport: harmovelaTransport,
      clock: () => (seconds: 1700000000, nanos: 0),
    ).emit(const Event(type: 'tool.call', sessionId: 's1'));
  } on PraxoError catch (error) {
    harmovelaMissing = error;
  }
  check(harmovelaMissing is PraxoError, 'harmovela missing base url type');
  check((harmovelaMissing as PraxoError).code == 'HARMOVELA_URL',
      'harmovela missing base url');

  String? otelBody;
  final otelTransport = (String method, String url, String body,
      Map<String, String> headers) {
    check(method == 'POST', 'otel method');
    check(url == 'https://otel.test/v1/traces', 'otel url');
    check(headers['content-type'] == 'application/json', 'otel content type');
    otelBody = body;
    return const OtelResponse(200, '');
  };
  final otelSink = OtelSink(
    endpoint: 'https://otel.test/v1/traces',
    allowedDataKeys: const ['name'],
    transport: otelTransport,
    clock: () => 1794294000000000000,
  );
  otelSink.emit(const Event(
    type: 'tool.call',
    sessionId: 's1',
    runId: 'run-123',
    data: {'name': 'echo', 'secret': 'hidden'},
  ));
  final otel = Json.parse(otelBody!) as Map<String, dynamic>;
  final resourceSpans = otel['resourceSpans'] as List;
  final resource = resourceSpans.first as Map<String, dynamic>;
  final scopeSpans = resource['scopeSpans'] as List;
  final scope = scopeSpans.first as Map<String, dynamic>;
  final span = (scope['spans'] as List).first as Map<String, dynamic>;
  check(span['name'] == 'praxo.tool.call', 'otel span name');
  check((span['traceId'] as String).length == 32, 'otel trace id');
  check((span['spanId'] as String).length == 16, 'otel span id');
  final attributeKeys = (span['attributes'] as List)
      .map((item) => (item as Map<String, dynamic>)['key'])
      .toSet();
  check(attributeKeys.contains('praxo.event.data.name'), 'otel allowed data');
  check(!attributeKeys.contains('praxo.event.data.secret'), 'otel hidden data');
  check(!attributeKeys.contains('praxo.session.id'), 'otel correlation omitted');
  check(!attributeKeys.contains('praxo.run.id'), 'otel run correlation omitted');

  String? correlatedOtelBody;
  final correlatedOtelSink = OtelSink(
    endpoint: 'https://otel.test/v1/traces',
    includeCorrelationIds: true,
    transport: (String method, String url, String body,
        Map<String, String> headers) {
      correlatedOtelBody = body;
      return const OtelResponse(200, '');
    },
    clock: () => 1794294000000000000,
  );
  correlatedOtelSink.emit(const Event(
      type: 'tool.call', sessionId: 's1', runId: 'run-123'));
  final correlatedPayload =
      Json.parse(correlatedOtelBody!) as Map<String, dynamic>;
  final correlatedSpan = ((correlatedPayload['resourceSpans'] as List)
      .first['scopeSpans'] as List)
      .first['spans']
      .first as Map<String, dynamic>;
  final correlatedKeys = (correlatedSpan['attributes'] as List)
      .map((item) => (item as Map<String, dynamic>)['key'])
      .toSet();
  check(correlatedKeys.contains('praxo.session.id'), 'otel correlated session');
  check(correlatedKeys.contains('praxo.run.id'), 'otel correlated run');

  String? otelMetricsBody;
  final otelMetricsTransport = (String method, String url, String body,
      Map<String, String> headers) {
    check(method == 'POST', 'otel metrics method');
    check(url == 'https://otel.test/v1/metrics', 'otel metrics url');
    otelMetricsBody = body;
    return const OtelResponse(200, '');
  };
  final otelMetrics = OtelMetrics(
    endpoint: 'https://otel.test/v1/metrics',
    serviceName: 'praxo-test',
    transport: otelMetricsTransport,
    clock: () => 1794294000000000000,
  );
  otelMetrics.recordFailure({
    'code': 'AGENT_MAX_STEPS',
    'category': 'resource',
    'operation': 'run.execute',
  });
  final metricsPayload =
      Json.parse(otelMetricsBody!) as Map<String, dynamic>;
  final metricResource = (metricsPayload['resourceMetrics'] as List).first
      as Map<String, dynamic>;
  final metric = ((metricResource['scopeMetrics'] as List).first['metrics']
      as List)
      .first as Map<String, dynamic>;
  check(metric['name'] == 'praxo.execution.failures', 'otel metric name');
  final metricPoint = (metric['sum']['dataPoints'] as List).first
      as Map<String, dynamic>;
  final metricAttributes = (metricPoint['attributes'] as List)
      .map((item) => (item as Map<String, dynamic>)['key'])
      .toSet();
  check(
      metricAttributes.length == 3 &&
          metricAttributes.containsAll(['code', 'category', 'operation']),
      'otel bounded metric labels');

  var metricsRejected = false;
  final rejectingMetrics = OtelMetrics(
    endpoint: 'https://otel.test/v1/metrics',
    transport: (String method, String url, String body,
        Map<String, String> headers) =>
        throw StateError('must not be called'),
  );
  try {
    rejectingMetrics.recordFailure({
      'code': 'AGENT_MAX_STEPS',
      'category': 'resource',
      'operation': 'run.execute',
      'run_id': 'run-123',
    });
  } on StateError {
    metricsRejected = true;
  }
  check(metricsRejected, 'otel metrics rejects unbounded labels');

  final otelFailure = OtelSink(
    endpoint: 'https://otel.test/v1/traces',
    transport: (String method, String url, String body,
            Map<String, String> headers) =>
        const OtelResponse(503, 'unavailable'),
  );
  Object? otelError;
  try {
    otelFailure.emit(const Event(type: 'tool.call', sessionId: 's1'));
  } on PraxoError catch (error) {
    otelError = error;
  }
  check((otelError as PraxoError?)?.code == 'OTEL_HTTP', 'otel failure code');

  final failClosedServer =
      await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  var failClosedHits = 0;
  final failClosedSubscription = failClosedServer.listen((socket) {
    failClosedHits++;
    socket.destroy();
  });
  final failClosedBase = 'http://127.0.0.1:${failClosedServer.port}';
  final failClosedCalls = <({String name, String code, void Function() call})>[
    (
      name: 'harmovela',
      code: 'HARMOVELA_HTTP',
      call: () => HarmovelaSink(baseUrl: failClosedBase)
          .emit(const Event(type: 'tool.call', sessionId: 's1')),
    ),
    (
      name: 'otel',
      code: 'OTEL_HTTP',
      call: () => OtelSink(endpoint: '$failClosedBase/v1/traces')
          .emit(const Event(type: 'tool.call', sessionId: 's1')),
    ),
    (
      name: 'otel-metrics',
      code: 'OTEL_HTTP',
      call: () => OtelMetrics(endpoint: '$failClosedBase/v1/metrics')
          .recordFailure({
        'code': 'AGENT_MAX_STEPS',
        'category': 'resource',
        'operation': 'run.execute',
      }),
    ),
  ];
  for (final entry in failClosedCalls) {
    PraxoError? error;
    try {
      entry.call();
    } on PraxoError catch (caught) {
      error = caught;
    }
    check(error?.code == entry.code, '${entry.name} default transport fails closed');
    check(
        error?.message.contains('inject a bounded transport') == true,
        '${entry.name} fail-closed guidance');
  }
  await failClosedSubscription.cancel();
  await failClosedServer.close();
  check(failClosedHits == 0, 'synchronous event sink default does not connect');

  final retriever = FuncRetriever((String query, int limit) async => [
        Document(id: 'doc-1', content: '$query:$limit'),
      ]);
  final documents =
      await retrieveDocuments(retriever.retrieve, 'hello', 3);
  check(documents.length == 1, 'retriever count');
  check(documents.first.content == 'hello:3', 'retriever query');
  Object? retrieverError;
  try {
    await retrieveDocuments(retriever.retrieve, 'hello', -1);
  } on PraxoError catch (error) {
    retrieverError = error;
  }
  check((retrieverError as PraxoError?)?.code == 'RETRIEVER_INVALID',
      'retriever invalid limit');

  final manager = SubagentManager((SubagentRequest request) async =>
      SubagentResult(taskId: 'task-1', agentId: request.agentId, output: 'done'));
  final task = await manager.run(const SubagentRequest(
    parentSessionId: 'parent',
    agentId: 'child',
    prompt: 'look up',
    mode: 'fork',
  ));
  check(task.status == 'completed', 'delegate completed');
  check(task.mode == 'fork', 'delegate mode');
  check(task.output == 'done', 'delegate output');
  final failingManager =
      SubagentManager((SubagentRequest request) async =>
          throw const PraxoError('BOOM', 'boom'));
  final failed = await failingManager.run(const SubagentRequest(
    parentSessionId: 'parent',
    agentId: 'child',
    prompt: 'look up',
  ));
  check(failed.status == 'failed', 'delegate failed status');
  check(failed.error == 'BOOM', 'delegate failed code');
  Object? delegateError;
  try {
    await manager.run(const SubagentRequest(
      parentSessionId: '',
      agentId: 'child',
      prompt: 'look up',
    ));
  } on PraxoError catch (error) {
    delegateError = error;
  }
  check((delegateError as PraxoError?)?.code == 'SUBAGENT_INVALID',
      'delegate invalid');

  final fixture = File('test/fixtures/process_plugin.py').absolute.path;
  final python = _pythonExecutable();
  final processHost = PluginProcessHost(PluginProcessConfig(
    pluginId: 'com.example.echo',
    path: python,
    args: [fixture],
    invokeTimeout: const Duration(seconds: 2),
    gracePeriod: const Duration(seconds: 2),
  ));
  await processHost.start();
  check(processHost.isActive, 'plugin process active');
  final pluginPayload = utf8.encode('{"text":"hi"}');
  final echoed = await processHost.invoke('tool.provider', 'echo', pluginPayload);
  check(utf8.decode(echoed) == '{"text":"hi"}', 'plugin process echo');
  Object? pluginDenied;
  try {
    await processHost.invoke('tool.provider', 'denied');
  } on PluginCallException catch (error) {
    pluginDenied = error;
  }
  check((pluginDenied as PluginCallException?)?.code == 'CAPABILITY_DENIED',
      'plugin process denied');
  await processHost.stop();
  check(!processHost.isActive, 'plugin process stopped');

  final idleHost = PluginProcessHost(PluginProcessConfig(
    pluginId: 'com.example.echo',
    path: python,
    args: [fixture],
  ));
  Object? idleError;
  try {
    await idleHost.invoke('tool.provider', 'echo');
  } on PluginCallException catch (error) {
    idleError = error;
  }
  check((idleError as PluginCallException?)?.code == 'NOT_ACTIVE',
      'plugin process not active');

  final slowHost = PluginProcessHost(PluginProcessConfig(
    pluginId: 'com.example.echo',
    path: python,
    args: [fixture],
    invokeTimeout: const Duration(milliseconds: 200),
  ));
  await slowHost.start();
  Object? timeoutError;
  try {
    await slowHost.invoke('tool.provider', 'block');
  } on PluginCallException catch (error) {
    timeoutError = error;
  }
  check((timeoutError as PluginCallException?)?.code == 'TIMEOUT',
      'plugin process timeout');
  await slowHost.stop();

  final isolatedHost = PluginProcessHost(PluginProcessConfig(
    pluginId: 'com.example.echo',
    path: python,
    args: [fixture],
    invokeTimeout: const Duration(seconds: 2),
    gracePeriod: const Duration(seconds: 2),
  ));
  await isolatedHost.start();
  try {
    final pathValue = await isolatedHost.invoke(
      'tool.provider',
      'env',
      utf8.encode('PATH'),
    );
    check(utf8.decode(pathValue).isEmpty, 'plugin default environment isolated');
    final tokenValue = await isolatedHost.invoke(
      'tool.provider',
      'env',
      utf8.encode('PRAXOVELA_PLUGIN_TOKEN'),
    );
    check(utf8.decode(tokenValue).isNotEmpty, 'plugin token environment present');
  } finally {
    await isolatedHost.stop();
  }
  final explicitHost = PluginProcessHost(PluginProcessConfig(
    pluginId: 'com.example.echo',
    path: python,
    args: [fixture],
    env: const {'PRAXO_TEST_ENV': 'replaced'},
    invokeTimeout: const Duration(seconds: 2),
    gracePeriod: const Duration(seconds: 2),
  ));
  await explicitHost.start();
  try {
    final explicitValue = await explicitHost.invoke(
      'tool.provider',
      'env',
      utf8.encode('PRAXO_TEST_ENV'),
    );
    check(utf8.decode(explicitValue) == 'replaced',
        'plugin explicit environment present');
    final pathValue = await explicitHost.invoke(
      'tool.provider',
      'env',
      utf8.encode('PATH'),
    );
    check(utf8.decode(pathValue).isEmpty, 'plugin parent environment excluded');
  } finally {
    await explicitHost.stop();
  }
  final concurrentHost = PluginProcessHost(PluginProcessConfig(
    pluginId: 'com.example.echo',
    path: python,
    args: [fixture],
    invokeTimeout: const Duration(seconds: 5),
    gracePeriod: const Duration(seconds: 2),
  ));
  await concurrentHost.start();
  try {
    final results = await Future.wait(List.generate(8, (index) {
      final payload = utf8.encode('{"text":"worker-$index"}');
      return concurrentHost.invoke('tool.provider', 'echo', payload);
    }));
    for (var index = 0; index < results.length; index++) {
      check(utf8.decode(results[index]) == '{"text":"worker-$index"}',
          'plugin concurrent response matched');
    }
  } finally {
    await concurrentHost.stop();
  }

  var reauthCalls = 0;
  var reauthStep = 0;
  final reauthModel = _ScriptedModel(() {
    reauthStep += 1;
    if (reauthStep == 1) {
      return Response(
        message: Message.assistant('', [
          ToolCall(id: 'c1', name: 'record', arguments: {'value': 1}),
        ]),
      );
    }
    return Response(message: Message.assistant('done'));
  });
  final reauthTools = Registry()
    ..register(FuncTool('record', 'Record', (arguments) => arguments));
  final reauthAgent = Agent(AgentOptions(
    reauthModel,
    tools: reauthTools,
    policy: (action) {
      if (action.kind == 'tool.invoke') reauthCalls += 1;
      return const Decision(allowed: true);
    },
    interruptOn: const ['record'],
    onInterruptDecision: (interrupt) => const InterruptDecision(
      action: interruptEdit,
      arguments: {'value': 1.0},
    ),
  ));
  final reauthResult = reauthAgent.run(const Session(id: 'reauth'), 'go');
  check(reauthResult.output == 'done', 'numeric reauth output');
  check(reauthCalls == 2, 'numeric representation reauthorized');

  _executionTests();
  execution_runtime.executionRuntimeTests();
  correlation.correlationTests();
  stdout.writeln('dart core tests passed');
}

void _executionTests() {
  _exec01EffectiveHistory();
  _exec01HitlHistory();
  _exec01BatchHistory();
  _exec02ModelMiddleware();
  _exec03BatchOutcomes();
  _exec04CancelCommit();
  _exec05PrimarySurvives();
  _exec06CompletionDelivery();
  _err03EffectCertainty();
  _obs01MetricLabels();
}

class _ScriptedModel implements Model {
  final Response Function() next;

  _ScriptedModel(this.next);

  @override
  Response generate(Request request) => next();
}

class RecordingSink implements EventSink {
  final List<String> types = [];
  final List<Event> events = [];

  @override
  void emit(Event event) {
    types.add(event.type);
    events.add(event);
  }
}

class FailingSink implements EventSink {
  final List<String> types = [];

  @override
  void emit(Event event) {
    types.add(event.type);
    if (event.type == 'run.started') {
      throw const PraxoError('SINK_FAILED', 'sink unavailable');
    }
  }
}

Decision _allowPublicNote(Action action) {
  if (action.kind == 'model.generate') {
    return const Decision(allowed: true);
  }
  if (action.kind == 'tool.invoke') {
    return Decision(
      allowed: action.toolName == 'write_note' &&
          action.arguments?['visibility'] == 'public',
      reason: 'only public notes are permitted',
    );
  }
  return const Decision(allowed: false, reason: 'unsupported action');
}

String _runHitl(
  List<int> effects,
  InterruptDecision Function(Interrupt)? decision, {
  bool Function(Interrupt)? approval,
  List<String> interruptOn = const ['write_note'],
  EventSink? events,
  Decision Function(Action)? policy,
}) {
  var invocations = 0;
  final registry = Registry()
    ..register(FuncTool('write_note', 'Write a note', (arguments) {
      invocations += 1;
      return 'written';
    }));
  final options = AgentOptions(
    _HitlModel(),
    tools: registry,
    events: events,
    maxSteps: 3,
    allowedTools: const ['write_note'],
    policy: policy ?? _allowPublicNote,
    interruptOn: interruptOn,
    onInterruptDecision: decision,
    onInterrupt: approval,
  );
  try {
    return runAgent(options, const Session(id: 'hitl'), 'Write a note.').output;
  } finally {
    effects[0] = invocations;
  }
}

class _HitlModel implements Model {
  var calls = 0;

  @override
  Response generate(Request request) {
    calls += 1;
    if (calls == 1) {
      return Response(
        message: Message.assistant('', [
          const ToolCall(
            id: 'write-1',
            name: 'write_note',
            arguments: {'text': 'hello', 'visibility': 'public'},
          ),
        ]),
      );
    }
    final last = request.messages.last;
    return Response(
      message: Message.assistant(
        last.role == roleTool ? (last.content ?? '') : 'done',
      ),
    );
  }
}

class _FakeMcpTransport implements McpTransport {
  bool closed = false;
  final List<String> notifications = [];

  @override
  Future<Map<String, dynamic>> request(
    String method,
    Map<String, dynamic> params,
    Duration timeout,
  ) async {
    switch (method) {
      case 'initialize':
        return {
          'protocolVersion': '2024-11-05',
          'serverInfo': {'name': 'fake'},
        };
      case 'tools/list':
        if (params['cursor'] != null) {
          return {
            'tools': [
              {'name': 'echo'},
            ],
          };
        }
        return {
          'tools': [
            {'name': 'add'},
          ],
          'nextCursor': 'next',
        };
      case 'tools/call':
        switch (params['name']) {
          case 'echo':
            return {
              'structuredContent': {'ok': true},
            };
          case 'text':
            return {
              'content': [
                {'type': 'text', 'text': 'hello'},
              ],
            };
          case 'fail':
            return {'isError': true};
        }
    }
    return {};
  }

  @override
  void notify(String method, Map<String, dynamic> params) {
    notifications.add(method);
  }

  @override
  Future<void> close() async {
    closed = true;
  }
}

class _TestModel implements Model {
  final List<Message> messages;
  var next = 0;

  _TestModel(this.messages);

  @override
  Response generate(Request request) => Response(message: messages[next++]);
}

void _exec01EffectiveHistory() {
  var originalCalls = 0;
  var replacementCalls = 0;
  var untouchedCalls = 0;
  Map<String, dynamic>? replacementArguments;
  Map<String, dynamic>? originalArguments;
  final registry = Registry()
    ..register(FuncTool('echo', 'echo', (arguments) {
      originalCalls += 1;
      originalArguments = arguments;
      return 'original-result';
    }))
    ..register(FuncTool('replacement', 'replacement', (arguments) {
      replacementCalls += 1;
      replacementArguments = arguments;
      return 'replacement-result';
    }))
    ..register(FuncTool('other', 'other', (arguments) {
      untouchedCalls += 1;
      return arguments;
    }));
  final proposal = Message.assistant('tool proposal', [
    const ToolCall(id: 'c1', name: 'echo', arguments: {'text': 'original'}),
    const ToolCall(id: 'c2', name: 'other', arguments: {'value': 'untouched'}),
  ]);
  final model = _ExecSequenceModel([
    Response(message: proposal),
    Response(message: Message.assistant('final')),
  ]);
  final options = CandidateOptions(
    model,
    scope: const ['echo', 'replacement', 'other'],
    tools: registry,
  );
  options.policy = (_) => const Decision(allowed: true);
  options.middleware = [
    CandidateMiddleware(beforeTool: (call) {
      if (call.id != 'c1') return call;
      return const ToolCall(
        id: 'replacement-id',
        name: 'replacement',
        arguments: {'text': 'edited'},
      );
    }),
  ];
  final result =
      CandidateRunner(options).run(const Session(id: 'exec-01'), 'go');
  check(result.output == 'final', 'EXEC-01 final output');
  check(replacementCalls == 1 && originalCalls == 0, 'EXEC-01 effective tool');
  check(untouchedCalls == 1, 'EXEC-01 untouched tool');
  check(replacementArguments != null && replacementArguments!['text'] == 'edited',
      'EXEC-01 effective arguments');
  check(originalArguments == null, 'EXEC-01 stale original not invoked');
  check(proposal.toolCalls[0].id == 'c1' && proposal.toolCalls[0].name == 'echo',
      'EXEC-01 proposal not mutated');
  final captured = model.requests.last;
  Message? assistant;
  final toolIds = <String?>[];
  for (final message in captured.messages) {
    if (message.role == roleAssistant && message.toolCalls.isNotEmpty) {
      assistant = message;
    }
    if (message.role == roleTool) toolIds.add(message.toolId);
  }
  check(assistant != null, 'EXEC-01 recorded assistant call missing');
  final recorded = assistant!;
  check(recorded.toolCalls.length == 2, 'EXEC-01 recorded call count');
  check(
    recorded.toolCalls[0].id == 'replacement-id' &&
        recorded.toolCalls[0].name == 'replacement' &&
        recorded.toolCalls[0].arguments['text'] == 'edited',
    'EXEC-01 effective first call history',
  );
  check(recorded.toolCalls[1].id == 'c2' && recorded.toolCalls[1].name == 'other',
      'EXEC-01 untouched second call history');
  check(toolIds.length == 2 && toolIds[0] == 'replacement-id' && toolIds[1] == 'c2',
      'EXEC-01 results paired by final id');
  stdout.writeln('dart execution test: EXEC-01 effective call history');
}

void _exec01HitlHistory() {
  final invoked = <Map<String, dynamic>>[];
  final registry = Registry()
    ..register(FuncTool('echo', 'echo', (arguments) {
      invoked.add(Map<String, dynamic>.from(arguments));
      return 'hitl-result';
    }));
  final proposal = Message.assistant('proposal', [
    const ToolCall(id: 'c1', name: 'echo', arguments: {'text': 'original'}),
  ]);
  final model = _ExecSequenceModel([
    Response(message: proposal),
    Response(message: Message.assistant('final')),
  ]);
  final options = CandidateOptions(
    model,
    scope: const ['echo'],
    tools: registry,
    interruptOn: const ['echo'],
  );
  options.policy = (_) => const Decision(allowed: true);
  options.onInterruptDecision = (_) =>
      const InterruptDecision(action: interruptEdit, arguments: {'text': 'approved'});
  final result =
      CandidateRunner(options).run(const Session(id: 'exec-01b'), 'go');
  check(result.output == 'final', 'EXEC-01b final output');
  check(invoked.length == 1 && invoked.first['text'] == 'approved',
      'EXEC-01b effective arguments');
  check(proposal.toolCalls[0].arguments['text'] == 'original',
      'EXEC-01b proposal not mutated');
  final captured = model.requests.last;
  Message? assistant;
  String? toolId;
  for (final message in captured.messages) {
    if (message.role == roleAssistant && message.toolCalls.isNotEmpty) {
      assistant = message;
    }
    if (message.role == roleTool) toolId = message.toolId;
  }
  check(assistant != null, 'EXEC-01b recorded call missing');
  final recorded = assistant!;
  check(recorded.toolCalls.length == 1, 'EXEC-01b recorded call count');
  check(recorded.toolCalls[0].id == 'c1' && recorded.toolCalls[0].name == 'echo',
      'EXEC-01b effective identity');
  check(recorded.toolCalls[0].arguments['text'] == 'approved',
      'EXEC-01b effective arguments history');
  check(toolId == 'c1', 'EXEC-01b result paired by id');
  stdout.writeln('dart execution test: EXEC-01 HITL edit history');
}

void _exec01BatchHistory() {
  var originalCalls = 0;
  Map<String, dynamic>? replacementArguments;
  final registry = Registry()
    ..register(FuncTool('echo', 'echo', (arguments) {
      originalCalls += 1;
      return 'original';
    }))
    ..register(FuncTool('replacement', 'replacement', (arguments) {
      replacementArguments = arguments;
      return 'replacement';
    }))
    ..register(FuncTool('other', 'other', (arguments) => arguments));
  final proposal = Message.assistant('proposal', [
    const ToolCall(id: 'c1', name: 'echo', arguments: {'text': 'original'}),
    const ToolCall(id: 'c2', name: 'other', arguments: {'value': 'untouched'}),
  ]);
  final model = _ExecSequenceModel([
    Response(message: proposal),
    Response(message: Message.assistant('final')),
  ]);
  final options = CandidateOptions(
    model,
    scope: const ['echo', 'replacement', 'other'],
    tools: registry,
    maxParallelTools: 2,
  );
  options.policy = (_) => const Decision(allowed: true);
  options.middleware = [
    CandidateMiddleware(beforeTool: (call) {
      if (call.id != 'c1') return call;
      return const ToolCall(
        id: 'replacement-id',
        name: 'replacement',
        arguments: {'text': 'edited'},
      );
    }),
  ];
  final result =
      CandidateRunner(options).run(const Session(id: 'exec-01c'), 'go');
  check(result.output == 'final', 'EXEC-01c batch final output');
  check(originalCalls == 0 && replacementArguments?['text'] == 'edited',
      'EXEC-01c batch effective tool');
  check(proposal.toolCalls[0].id == 'c1', 'EXEC-01c proposal not mutated');
  final captured = model.requests.last;
  Message? assistant;
  final toolIds = <String?>[];
  for (final message in captured.messages) {
    if (message.role == roleAssistant && message.toolCalls.isNotEmpty) {
      assistant = message;
    }
    if (message.role == roleTool) toolIds.add(message.toolId);
  }
  check(assistant != null, 'EXEC-01c recorded calls missing');
  final recorded = assistant!;
  check(recorded.toolCalls.length == 2, 'EXEC-01c recorded call count');
  check(
    recorded.toolCalls[0].id == 'replacement-id' &&
        recorded.toolCalls[0].name == 'replacement' &&
        recorded.toolCalls[0].arguments['text'] == 'edited',
    'EXEC-01c batch effective first call',
  );
  check(recorded.toolCalls[1].id == 'c2' && recorded.toolCalls[1].name == 'other',
      'EXEC-01c batch untouched second call');
  check(toolIds.length == 2 && toolIds[0] == 'replacement-id' && toolIds[1] == 'c2',
      'EXEC-01c batch result pairing');
  stdout.writeln('dart execution test: EXEC-01 batch history');
}

void _exec02ModelMiddleware() {
  final order = <String>[];
  CandidateModelMiddleware entry(String name) {
    return (kind, request, onDelta, next) {
      order.add('$name:$kind');
      return next(kind, request, onDelta);
    };
  }

  final model = _ExecStreamingModel((onDelta) {
    onDelta('delta');
    return Response(message: Message.assistant('streamed'));
  });
  final plain = CandidateOptions(model, scope: const []);
  plain.policy = (_) => const Decision(allowed: true);
  plain.modelMiddleware = [entry('first'), entry('second')];
  final plainResult =
      CandidateRunner(plain).run(const Session(id: 'exec-02'), 'go');
  check(plainResult.output == 'streamed', 'EXEC-02 non-stream output');
  check(order.join(',') == 'first:generate,second:generate',
      'EXEC-02 non-stream order');

  order.clear();
  final streaming = CandidateOptions(model, scope: const []);
  streaming.policy = (_) => const Decision(allowed: true);
  streaming.modelMiddleware = [entry('first'), entry('second')];
  streaming.onDelta = (_) {};
  final streamedResult =
      CandidateRunner(streaming).run(const Session(id: 'exec-02b'), 'go');
  check(streamedResult.output == 'streamed', 'EXEC-02 stream output');
  check(order.join(',') == 'first:stream,second:stream',
      'EXEC-02 stream middleware order');
  stdout.writeln('dart execution test: EXEC-02 model middleware ordering');
}

void _exec03BatchOutcomes() {
  final native = StateError('tool failed');
  var failCalls = 0;
  var okCalls = 0;
  final registry = Registry()
    ..register(FuncTool('fail', 'fail', (arguments) {
      failCalls += 1;
      throw native;
    }))
    ..register(FuncTool('ok', 'ok', (arguments) {
      okCalls += 1;
      return 'ok-result';
    }));
  final model = _ExecSequenceModel([
    Response(
      message: Message.assistant('', [
        const ToolCall(id: 'one', name: 'fail'),
        const ToolCall(id: 'two', name: 'ok'),
      ]),
    ),
    Response(message: Message.assistant('done')),
  ]);
  final observed = <_ObservedResult>[];
  final options = CandidateOptions(
    model,
    scope: const ['fail', 'ok'],
    tools: registry,
    maxParallelTools: 2,
  );
  options.policy = (_) => const Decision(allowed: true);
  options.onToolResult = (call, value, error) =>
      observed.add(_ObservedResult(call.name, value, error));
  Object? failure;
  try {
    CandidateRunner(options).run(const Session(id: 'exec-03'), 'go');
  } catch (error) {
    failure = error;
  }
  check(failure is CandidateError && failure.code == 'TOOL_INVOCATION_FAILED',
      'EXEC-03 first error primary');
  check(identical((failure as CandidateError).cause, native),
      'EXEC-03 first cause retained');
  check(failCalls == 1 && okCalls == 1, 'EXEC-03 both started tools executed');
  check(observed.length == 2, 'EXEC-03 every outcome observed');
  final failed = observed[0];
  check(
    failed.name == 'fail' &&
        failed.error is CandidateError &&
        (failed.error as CandidateError).code == 'TOOL_INVOCATION_FAILED',
    'EXEC-03 failed outcome observed',
  );
  final ok = observed[1];
  check(ok.name == 'ok' && ok.value == 'ok-result' && ok.error == null,
      'EXEC-03 later outcome observed after earlier failure');
  stdout.writeln('dart execution test: EXEC-03 batch outcome observation');
}

void _exec04CancelCommit() {
  var cancelled = false;
  final preCommitSink = _ExecSink();
  final preCommitProjections = <dynamic>[];
  final preCommit = CandidateOptions(_ExecStaticModel('done'), scope: const []);
  preCommit.policy = (_) => const Decision(allowed: true);
  preCommit.cancellation = () => cancelled;
  preCommit.events = preCommitSink;
  preCommit.onStream = (part) {
    if (part.kind == 'values' &&
        part.data is Map &&
        (part.data as Map)['status'] != null) {
      preCommitProjections.add(part.data);
    }
  };
  preCommit.middleware = [
    CandidateMiddleware(afterRun: (result, error) {
      cancelled = true;
    }),
  ];
  Object? failure;
  try {
    CandidateRunner(preCommit).run(const Session(id: 'exec-04'), 'go');
  } catch (error) {
    failure = error;
  }
  check(failure is CandidateError && failure.code == 'AGENT_CANCELLED',
      'EXEC-04 pre-commit cancellation wins');
  check(preCommitSink.types.join(',') == 'run.started,run.failed',
      'EXEC-04 pre-commit terminal');
  check(_terminalCount(preCommitSink.types) == 1,
      'EXEC-04 pre-commit single terminal event');
  check(preCommitProjections.length == 1,
      'EXEC-04 pre-commit cancellation projection once');
  check(
      Json.equals(preCommitProjections.first,
          {'status': 'cancelled', 'reason': 'AGENT_CANCELLED'}),
      'EXEC-04 pre-commit cancellation projection payload');

  final throwingSink = _ExecSink();
  final throwing = CandidateOptions(_ExecStaticModel('done'), scope: const []);
  throwing.policy = (_) => const Decision(allowed: true);
  throwing.cancellation = () => true;
  throwing.events = throwingSink;
  throwing.onStream = (part) {
    if (part.kind == 'values' &&
        part.data is Map &&
        (part.data as Map)['status'] != null) {
      throw StateError('stream failed');
    }
  };
  Object? throwingFailure;
  try {
    CandidateRunner(throwing).run(const Session(id: 'exec-04c'), 'go');
  } catch (error) {
    throwingFailure = error;
  }
  check(
      throwingFailure is CandidateError &&
          throwingFailure.code == 'AGENT_CANCELLED' &&
          throwingFailure.operation == 'run.execute',
      'EXEC-04 stream failure preserves cancellation');
  check(throwingSink.types.join(',') == 'run.started,run.failed',
      'EXEC-04 stream failure still emits terminal');
  check(_terminalCount(throwingSink.types) == 1,
      'EXEC-04 stream failure single terminal event');

  cancelled = false;
  final committedSink = _ExecSink((event) {
    if (event.type == 'run.completed') cancelled = true;
  });
  final committed = CandidateOptions(_ExecStaticModel('done'), scope: const []);
  committed.policy = (_) => const Decision(allowed: true);
  committed.cancellation = () => cancelled;
  committed.events = committedSink;
  final result =
      CandidateRunner(committed).run(const Session(id: 'exec-04b'), 'go');
  check(result.output == 'done', 'EXEC-04 committed completion retained');
  check(committedSink.types.join(',') == 'run.started,run.completed',
      'EXEC-04 committed completion terminal');
  check(_terminalCount(committedSink.types) == 1,
      'EXEC-04 committed single terminal event');
  stdout.writeln('dart execution test: EXEC-04 cancellation commit ordering');
}

int _terminalCount(List<String> events) => events
    .where((type) => type == 'run.completed' || type == 'run.failed')
    .length;

void _exec05PrimarySurvives() {
  final native = StateError('tool failed');
  final registry = Registry()
    ..register(FuncTool('boom', 'boom', (arguments) {
      throw native;
    }));
  final model = _ExecSequenceModel([
    Response(
      message: Message.assistant('', [
        const ToolCall(id: 'one', name: 'boom'),
      ]),
    ),
    Response(message: Message.assistant('done')),
  ]);
  final sink = _ExecSink((event) {
    if (event.type == 'run.failed') throw StateError('report failed');
  });
  final options = CandidateOptions(model, scope: const ['boom'], tools: registry);
  options.policy = (_) => const Decision(allowed: true);
  options.events = sink;
  options.middleware = [
    CandidateMiddleware(afterRun: (result, error) {
      throw StateError('cleanup failed');
    }),
  ];
  Object? failure;
  try {
    CandidateRunner(options).run(const Session(id: 'exec-05'), 'go');
  } catch (error) {
    failure = error;
  }
  check(failure is CandidateError && failure.code == 'TOOL_INVOCATION_FAILED',
      'EXEC-05 primary survives cleanup and reporting');
  check(identical((failure as CandidateError).cause, native),
      'EXEC-05 primary cause retained');
  stdout.writeln('dart execution test: EXEC-05 primary error precedence');
}

void _exec06CompletionDelivery() {
  final sink = _ExecSink((event) {
    if (event.type == 'run.completed') throw StateError('delivery failed');
  });
  final options = CandidateOptions(_ExecStaticModel('done'), scope: const []);
  options.policy = (_) => const Decision(allowed: true);
  options.events = sink;
  Object? failure;
  try {
    CandidateRunner(options).run(const Session(id: 'exec-06'), 'go');
  } catch (error) {
    failure = error;
  }
  check(failure is CandidateError && failure.code == 'SINK_DELIVERY_FAILED',
      'EXEC-06 delivery failure reported');
  check(sink.types.join(',') == 'run.started,run.completed',
      'EXEC-06 no opposite terminal event');
  check(_terminalCount(sink.types) == 1, 'EXEC-06 single completed terminal event');
  stdout.writeln('dart execution test: EXEC-06 completion delivery');
}

void _err03EffectCertainty() {
  final cancellation = effects(code: 'AGENT_CANCELLED');
  check(cancellation.effectCertainty == 'unknown' && !cancellation.retryAuthorized,
      'ERR-03 code does not establish effects');
  final deadline = effects(code: 'AGENT_DEADLINE_EXCEEDED');
  check(deadline.effectCertainty == 'unknown' && !deadline.retryAuthorized,
      'ERR-03 deadline does not establish effects');
  final committed = effects(effectVerified: true);
  check(committed.effectCertainty == 'committed' && !committed.retryAuthorized,
      'ERR-03 verified effect committed without retry safety');
  final noEffect = effects(preEffectVerified: true);
  check(noEffect.effectCertainty == 'no-effect' && !noEffect.retryAuthorized,
      'ERR-03 verified pre-effect no-effect');
  final retry = effects(effectVerified: true, retrySafe: true);
  check(retry.effectCertainty == 'committed' && retry.retryAuthorized,
      'ERR-03 retry requires explicit safety');
  final retryWithoutEvidence = effects(retrySafe: true);
  check(
    retryWithoutEvidence.effectCertainty == 'unknown' &&
        !retryWithoutEvidence.retryAuthorized,
    'ERR-03 retry needs verified effect',
  );
  var contradictory = false;
  try {
    effects(effectVerified: true, preEffectVerified: true);
  } catch (_) {
    contradictory = true;
  }
  check(contradictory, 'ERR-03 contradictory effect evidence rejected');

  final failed = outcome(executionState: 'failed', reasonCode: 'AGENT_CANCELLED');
  check(
    failed.executionState == 'failed' &&
        failed.reasonCode == 'AGENT_CANCELLED' &&
        failed.effectCertainty == 'unknown' &&
        !failed.retryAuthorized,
    'ERR-03 outcome keeps state, reason and effects independent',
  );
  final verified = outcome(
    executionState: 'completed',
    reasonCode: 'TOOL_RESULT',
    effectVerified: true,
    retrySafe: true,
  );
  check(verified.effectCertainty == 'committed' && verified.retryAuthorized,
      'ERR-03 outcome explicit verified effect');
  check(
    executionStateValues.contains('failed') &&
        executionStateValues.contains('completed') &&
        executionStateValues.contains('cancelled'),
    'ERR-03 execution states',
  );
  check(
    effectCertaintyValues.contains('committed') &&
        effectCertaintyValues.contains('no-effect') &&
        effectCertaintyValues.contains('unknown'),
    'ERR-03 effect certainty values',
  );
  var invalidState = false;
  try {
    outcome(executionState: 'unknown', reasonCode: 'X');
  } catch (_) {
    invalidState = true;
  }
  check(invalidState, 'ERR-03 invalid execution state rejected');
  var missingReason = false;
  try {
    outcome(executionState: 'failed');
  } catch (_) {
    missingReason = true;
  }
  check(missingReason, 'ERR-03 missing reason code rejected');
  stdout.writeln('dart execution test: ERR-03 effect certainty');
}

void _obs01MetricLabels() {
  final labels = metricLabels({
    'code': 'AGENT_MAX_STEPS',
    'category': 'resource',
    'operation': 'run.execute',
  });
  check(
    labels.length == 3 &&
        labels['code'] == 'AGENT_MAX_STEPS' &&
        labels['category'] == 'resource' &&
        labels['operation'] == 'run.execute',
    'OBS-01 bounded labels',
  );
  for (final name in const [
    'run_id',
    'session_id',
    'message',
    'tool_name',
    'url',
    'arguments',
    'cause',
  ]) {
    var rejected = false;
    try {
      metricLabels({
        'code': 'AGENT_MAX_STEPS',
        'category': 'resource',
        'operation': 'run.execute',
        name: 'unbounded',
      });
    } catch (_) {
      rejected = true;
    }
    check(rejected, 'OBS-01 rejected unbounded label $name');
  }
  var missing = false;
  try {
    metricLabels({'code': 'AGENT_MAX_STEPS', 'category': 'resource'});
  } catch (_) {
    missing = true;
  }
  check(missing, 'OBS-01 missing metric label rejected');
  var wrongCategory = false;
  try {
    metricLabels({
      'code': 'AGENT_MAX_STEPS',
      'category': 'governance',
      'operation': 'run.execute',
    });
  } catch (_) {
    wrongCategory = true;
  }
  check(wrongCategory, 'OBS-01 mismatched category rejected');
  var wrongOperation = false;
  try {
    metricLabels({
      'code': 'AGENT_MAX_STEPS',
      'category': 'resource',
      'operation': 'tool.invoke',
    });
  } catch (_) {
    wrongOperation = true;
  }
  check(wrongOperation, 'OBS-01 mismatched operation rejected');
  var unknown = false;
  try {
    metricLabels({
      'code': 'NOT_A_CATALOG_CODE',
      'category': 'internal',
      'operation': 'run.execute',
    });
  } catch (_) {
    unknown = true;
  }
  check(unknown, 'OBS-01 unknown metric code rejected');
  stdout.writeln('dart execution test: OBS-01 bounded metric labels');
}

class _ExecStaticModel implements Model {
  final String content;

  _ExecStaticModel(this.content);

  @override
  Response generate(Request request) =>
      Response(message: Message.assistant(content));
}

class _ExecSequenceModel implements Model {
  final List<Response> responses;
  final List<Request> requests = [];
  var next = 0;

  _ExecSequenceModel(this.responses);

  @override
  Response generate(Request request) {
    requests.add(request);
    return responses[next++];
  }
}

class _ExecStreamingModel implements StreamingModel {
  final Response Function(void Function(String) onDelta) run;

  _ExecStreamingModel(this.run);

  @override
  Response generate(Request request) => run((_) {});

  @override
  Response generateStream(
          Request request, void Function(String) onDelta) =>
      run(onDelta);
}

class _ExecSink implements EventSink {
  final List<String> types = [];
  final void Function(Event event)? onEmit;

  _ExecSink([this.onEmit]);

  @override
  void emit(Event event) {
    types.add(event.type);
    onEmit?.call(event);
  }
}

class _ObservedResult {
  final String name;
  final dynamic value;
  final Object? error;

  const _ObservedResult(this.name, this.value, this.error);
}
