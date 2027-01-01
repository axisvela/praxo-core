import 'dart:io';

import '../lib/praxo_core.dart';
import '../lib/candidate.dart';
import 'lifecycle_otel.dart' as otel;

void check(bool value, String name) {
  if (!value) throw StateError(name);
}

class Recorder implements LifecycleObserver {
  final records = <LifecycleRecord>[];
  bool fail = false;
  @override
  void observe(LifecycleRecord record) {
    records.add(record);
    if (fail) throw StateError('private-observer-message');
  }

  List<LifecycleRecord> ends(String kind) =>
      records.where((r) => r.phase == 'end' && r.kind == kind).toList();

  void balanced() {
    final starts = records.where((r) => r.phase == 'start').toList();
    final ends = records.where((r) => r.phase == 'end').toList();
    check(starts.length == ends.length, 'all starts terminate');
    for (final start in starts) {
      final end = ends.singleWhere((r) => r.id == start.id);
      check(end.timeUnixNano >= start.timeUnixNano, 'ordered time');
      check(end.durationNano >= 0, 'nonnegative duration');
      if (start.parentId != null) {
        final parent = starts.singleWhere((r) => r.id == start.parentId);
        final parentEnd = ends.singleWhere((r) => r.id == parent.id);
        check(parent.timeUnixNano <= start.timeUnixNano,
            'parent starts first ${start.kind} p=${parent.kind} st=${start.timeUnixNano} pt=${parent.timeUnixNano}');
        check(parentEnd.timeUnixNano >= end.timeUnixNano, 'parent ends last');
      }
    }
  }
}

class FunctionModel implements Model {
  final Response Function(Request) body;
  FunctionModel(this.body);
  @override
  Response generate(Request request) => body(request);
}

Response toolResponse({int count = 1}) => Response(
    message: Message(
        role: roleAssistant,
        toolCalls: [
          for (var i = 0; i < count; i++)
            ToolCall(id: 'call-$i', name: 'echo', arguments: {'secret': 'private'}),
        ]));

void throwsCode(void Function() body, String code) {
  try {
    body();
    throw StateError('expected $code');
  } on PraxoError catch (error) {
    check(error.code == code, 'expected $code got ${error.code}');
  }
}

void main() {
  final success = Recorder();
  var calls = 0;
  final registry = Registry()
    ..register(FuncTool('echo', '', (_) {
      sleep(const Duration(milliseconds: 2));
      return 'secret-result';
    }));
  final result = Agent(AgentOptions(
    FunctionModel((_) => calls++ == 0
        ? toolResponse()
        : Response(message: Message.assistant('private-output'))),
    tools: registry,
    policy: (_) => Decision(allowed: true),
    lifecycleObserver: success,
  )).run(Session(id: 'private-session'), 'private-prompt');
  check(result.output == 'private-output', 'unchanged result');
  success.balanced();
  for (final kind in lifecycleSpanNames.keys) {
    check(success.ends(kind).isNotEmpty, 'all six scopes $kind');
  }
  check(success.ends('toolAttempt').single.durationNano > 0, 'real duration');
  final action = success.ends('modelAction').first;
  check(success.ends('policy').first.parentId == action.id, 'policy under action');
  check(success.ends('modelAttempt').first.parentId == action.id,
      'attempt under model action');

  final denied = Recorder();
  throwsCode(
      () => Agent(AgentOptions(StaticModel('unused'),
              policy: (_) => Decision(allowed: false),
              lifecycleObserver: denied))
          .run(Session(id: 's'), 'p'),
      'AGENT_POLICY_DENIED');
  denied.balanced();
  check(denied.ends('modelAttempt').isEmpty, 'denial has no fake attempts');
  check(denied.ends('run').single.outcome == 'policy-denied', 'denied outcome');

  final brokenObserver = Recorder()..fail = true;
  check(
      Agent(AgentOptions(StaticModel('ok'), lifecycleObserver: brokenObserver))
              .run(Session(id: 's'), 'p')
              .output ==
          'ok',
      'observer cannot change success');
  final original = StateError('private-model-message');
  try {
    Agent(AgentOptions(FunctionModel((_) => throw original),
            lifecycleObserver: brokenObserver))
        .run(Session(id: 's'), 'p');
    throw StateError('expected original error');
  } catch (error) {
    check(identical(error, original), 'observer cannot replace error');
  }
  check(brokenObserver.ends('run').last.code == 'EXECUTION_INTERNAL',
      'unknown run errors bounded');
  brokenObserver.balanced();

  for (final entry in {
    'AGENT_CANCELLED': 'cancelled',
    'AGENT_DEADLINE_EXCEEDED': 'timeout',
    'MODEL_HTTP': 'failed',
  }.entries) {
    final recorder = Recorder();
    throwsCode(
        () => Agent(AgentOptions(
                FunctionModel((_) => throw PraxoError(entry.key, 'private')),
                lifecycleObserver: recorder))
            .run(Session(id: 's'), 'p'),
        entry.key);
    recorder.balanced();
    check(recorder.ends('run').single.outcome == entry.value, 'error outcome');
  }
  final timeout = Recorder();
  throwsCode(
      () => Agent(AgentOptions(StaticModel('unused'),
              deadline: Duration.zero, lifecycleObserver: timeout))
          .run(Session(id: 's'), 'p'),
      'AGENT_DEADLINE_EXCEEDED');
  timeout.balanced();
  check(timeout.ends('run').single.outcome == 'timeout', 'zero deadline');

  final retried = Recorder();
  var providerCalls = 0;
  final retryOptions = CandidateOptions(
    FunctionModel((_) {
      providerCalls++;
      if (providerCalls == 1) throw const PraxoError('MODEL_HTTP', 'private');
      return Response(message: Message.assistant('retried'));
    }),
    scope: [],
    allowWithoutPolicy: true,
    lifecycleObserver: retried,
    modelMiddleware: [
      (kind, request, onDelta, next) {
        try {
          return next(kind, request, onDelta);
        } catch (_) {
          return next(kind, request, onDelta);
        }
      },
    ],
  );
  check(
      CandidateRunner(retryOptions).run(Session(id: 's'), 'p').output == 'retried',
      'native retry middleware');
  retried.balanced();
  check(retried.ends('modelAction').length == 1, 'retry one action');
  check(retried.ends('modelAttempt').length == 2, 'two real provider attempts');
  final bypass = Recorder();
  CandidateRunner(CandidateOptions(StaticModel('unused'),
          scope: [],
          allowWithoutPolicy: true,
          lifecycleObserver: bypass,
          modelMiddleware: [
            (_, request, onDelta, next) =>
                Response(message: Message.assistant('cached')),
          ]))
      .run(Session(id: 's'), 'p');
  check(bypass.ends('modelAttempt').isEmpty, 'cache is not provider attempt');
  bypass.balanced();

  final batch = Recorder();
  var authorizations = 0;
  var toolCalls = 0;
  final batchRegistry = Registry()
    ..register(FuncTool('echo', '', (_) => ++toolCalls));
  throwsCode(
      () => CandidateRunner(CandidateOptions(
            FunctionModel((_) => toolResponse(count: 2)),
            scope: ['echo'],
            tools: batchRegistry,
            policy: (action) => Decision(
                allowed: action.kind != 'tool.invoke' || ++authorizations < 2),
            maxParallelTools: 2,
            lifecycleObserver: batch,
          )).run(Session(id: 's'), 'p'),
      'AGENT_POLICY_DENIED');
  batch.balanced();
  check(batch.ends('toolAction').length == 2, 'all prepared actions closed');
  check(batch.ends('toolAttempt').isEmpty && toolCalls == 0,
      'batch preparation denial has no attempts');

  final provider = Recorder();
  throwsCode(
      () => Agent(AgentOptions(
              OpenAICompatibleModel(baseUrl: '', model: 'test'),
              lifecycleObserver: provider))
          .run(Session(id: 's'), 'p'),
      'PROVIDER_HTTP');
  check(provider.ends('modelAttempt').isEmpty, 'provider validation no attempt');
  provider.balanced();
  otel.main();
  print('lifecycle-v1 tests passed');
}
