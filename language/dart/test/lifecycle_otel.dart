import 'dart:convert';

import '../lib/praxo_core.dart';

void check(bool value, String name) {
  if (!value) throw StateError(name);
}

void rejects(void Function() body) {
  var rejected = false;
  try {
    body();
  } on ArgumentError {
    rejected = true;
  }
  check(rejected, 'invalid propagation rejected');
}

List<dynamic> spans(List<Map<String, dynamic>> payloads) => [
      for (final payload in payloads)
        if (payload.containsKey('resourceSpans'))
          ...payload['resourceSpans'][0]['scopeSpans'][0]['spans'],
    ];

void main() {
  const trace = '0123456789abcdef0123456789abcdef';
  const span = '0123456789abcdef';
  const parentHeader = '00-$trace-$span-01';
  final parent =
      OtelTraceContext.parse(parentHeader, tracestate: 'vendor=value,a=b');
  check(parent.traceparent == parentHeader, 'traceparent roundtrip');
  for (final value in [
    parentHeader.toUpperCase(),
    '01-$trace-$span-01',
    '00-00000000000000000000000000000000-$span-01',
    '00-$trace-0000000000000000-01',
    '$parentHeader-extra',
    ' $parentHeader',
    '$parentHeader\n',
  ]) {
    rejects(() => OtelTraceContext.parse(value));
  }
  for (final state in [
    'a=one,a=two',
    'Upper=value',
    'a=',
    'a=b=c',
    'a=\nprivate',
    '${'a' * 257}=b',
    List.generate(33, (i) => 'a$i=b').join(','),
    'a=${'x' * 257}',
  ]) {
    rejects(() => OtelTraceContext.parse(parentHeader, tracestate: state));
  }
  final link = OtelTraceContext.parse(
      '00-abcdef0123456789abcdef0123456789-abcdef0123456789-00');
  final payloads = <Map<String, dynamic>>[];
  final observer = OtelLifecycleObserver(
    parent: parent,
    links: [link],
    transport: (_, url, body, headers) {
      payloads.add(jsonDecode(body) as Map<String, dynamic>);
      return const OtelResponse(200, '');
    },
  );
  Agent(AgentOptions(StaticModel('private-output'),
          lifecycleObserver: observer,
          policy: (_) => Decision(allowed: true)))
      .run(Session(id: 'private-session'), 'private-prompt');
  check(payloads.isEmpty, 'execution never exports synchronously');
  check(observer.active == 0, 'active spans reclaimed');
  check(observer.flush(), 'explicit flush');
  final exported = spans(payloads);
  check(exported.length == 4, 'run policy model action and attempt');
  final run = exported.singleWhere((s) => s['name'] == 'agent.run');
  check(run['traceId'] == trace && run['parentSpanId'] == span, 'remote parent');
  check(run['traceState'] == parent.tracestate, 'tracestate preserved');
  check(run['links'][0]['traceId'] == link.traceId, 'links preserved');
  for (final value in exported) {
    check(value['traceId'] == trace, 'same trace');
    if (value != run) {
      check(exported.any((p) => p['spanId'] == value['parentSpanId']),
          'real exported parent');
    }
  }
  final serialized = jsonEncode(payloads);
  for (final private in ['private-output', 'private-session', 'private-prompt']) {
    check(!serialized.contains(private), 'default privacy $private');
  }
  final names = <String>[];
  for (final payload in payloads) {
    if (!payload.containsKey('resourceMetrics')) continue;
    for (final metric
        in payload['resourceMetrics'][0]['scopeMetrics'][0]['metrics']) {
      names.add(metric['name'] as String);
      final data = metric['sum'] ?? metric['histogram'];
      for (final point in data['dataPoints']) {
        check(
            (point['attributes'] as List)
                    .map((a) => a['key'])
                    .toSet()
                    .difference({'code', 'category', 'operation'})
                    .isEmpty,
            'bounded metric label keys');
      }
    }
  }
  check(names.contains('praxo.execution.runs'), 'run counter');
  check(names.contains('praxo.execution.run.duration'), 'duration histogram');
  check(names.contains('praxo.execution.attempts'), 'attempt counter');
  check(!names.contains('praxo.execution.failures'), 'no legacy double count');

  final ids = <String>[];
  final optIn = OtelLifecycleObserver(
      includeCorrelationIds: true,
      transport: (_, url, body, headers) {
        ids.add(body);
        return const OtelResponse(200, '');
      });
  Agent(AgentOptions(StaticModel('private-output'), lifecycleObserver: optIn))
      .run(Session(id: 'private-session'), 'private-prompt');
  optIn.flush();
  check(ids.join().contains('private-session'), 'ID opt-in');
  check(!ids.join().contains('private-output'), 'ID opt-in not content opt-in');

  var shouldFail = true;
  var sends = 0;
  final queue = OtelLifecycleObserver(
      maxQueue: 1,
      transport: (_, url, body, headers) {
        sends++;
        if (shouldFail) return const OtelResponse(503, 'private-provider-body');
        return const OtelResponse(200, '');
      });
  Agent(AgentOptions(StaticModel('ok'), lifecycleObserver: queue))
      .run(Session(id: 's'), 'p');
  check(queue.pending == 1 && queue.dropped == 2, 'bounded drop-newest queue');
  check(!queue.flush() && sends == 1, 'one failed export no busy retries');
  check(queue.pending == 1 && queue.exportFailures == 1, 'failed export retained');
  shouldFail = false;
  check(queue.flush() && queue.pending == 0, 'host retry flush succeeds');

  var metricFailure = true;
  var traceSends = 0;
  final staged = OtelLifecycleObserver(
      transport: (_, url, body, headers) {
        if (url.endsWith('/traces')) traceSends++;
        if (url.endsWith('/metrics') && metricFailure) {
          throw StateError('private-transport');
        }
        return const OtelResponse(200, '');
      });
  withLifecycleObserver(staged, () => lifecycleScope('run', 'run.execute', () {}));
  check(!staged.flush() && staged.exportFailures == 1, 'throwing transport');
  metricFailure = false;
  check(staged.flush() && traceSends == 1, 'retry does not resend accepted trace');

  final bounded = OtelLifecycleObserver(
      maxActive: 1,
      transport: (_, url, body, headers) => const OtelResponse(200, ''));
  Agent(AgentOptions(StaticModel('ok'), lifecycleObserver: bounded))
      .run(Session(id: 's'), 'p');
  check(bounded.active == 0 && bounded.dropped == 2, 'bounded active spans');
  rejects(() => OtelLifecycleObserver(
      transport: (_, url, body, headers) => const OtelResponse(200, ''),
      links: List.filled(17, parent)));
  rejects(() => observer.flush(maxBatches: 0));
  print('OTLP lifecycle tests passed');
}
