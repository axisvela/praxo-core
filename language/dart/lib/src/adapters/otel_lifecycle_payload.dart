part of 'otel_lifecycle.dart';

Map<String, dynamic> _attribute(String key, String value) => {
      'key': key,
      'value': {'stringValue': value},
    };

extension _LifecyclePayload on OtelLifecycleObserver {
  Map<String, String> _labels(LifecycleRecord end) {
    if (end.code == 'OK') {
      return {
        'code': 'OK',
        'category': 'none',
        'operation': const {
          'run': 'run.execute',
          'policy': 'policy.authorize',
          'modelAction': 'model.generate',
          'modelAttempt': 'model.generate',
          'toolAction': 'tool.invoke',
          'toolAttempt': 'tool.invoke',
        }[end.kind]!,
      };
    }
    try {
      return metricLabels({
        'code': end.code,
        'category': end.category,
        'operation': end.operation,
      });
    } catch (_) {
      return {
        'code': 'EXECUTION_INTERNAL',
        'category': 'internal',
        'operation': 'run.execute',
      };
    }
  }

  Map<String, dynamic> _resource() => {
        'attributes': [_attribute('service.name', serviceName)],
      };

  Map<String, dynamic> _traces(_ActiveSpan span, LifecycleRecord end) {
    final labels = _labels(end);
    final outcome = const {
      'completed',
      'policy-denied',
      'failed',
      'cancelled',
      'timeout',
      'unknown',
    }.contains(end.outcome)
        ? end.outcome
        : 'unknown';
    final attributes = [
      _attribute('praxo.lifecycle.mode', 'lifecycle-v1'),
      _attribute('praxo.execution.outcome', outcome),
      for (final entry in labels.entries) _attribute(entry.key, entry.value),
    ];
    if (includeCorrelationIds) {
      attributes.addAll([
        _attribute('praxo.run.id', end.runId),
        _attribute('praxo.session.id', end.sessionId),
      ]);
    }
    final failed = const {'failed', 'timeout', 'cancelled'}.contains(outcome);
    final value = <String, dynamic>{
      'traceId': span.traceId,
      'spanId': span.spanId,
      if (span.parentSpanId != null) 'parentSpanId': span.parentSpanId,
      if (span.tracestate.isNotEmpty) 'traceState': span.tracestate,
      'name': lifecycleSpanNames[end.kind],
      'kind': 1,
      'startTimeUnixNano': span.start.timeUnixNano.toString(),
      'endTimeUnixNano': end.timeUnixNano.toString(),
      'attributes': attributes,
      'status': {
        'code': outcome == 'completed'
            ? 1
            : failed
                ? 2
                : 0,
        if (failed) 'message': labels['code'],
      },
      if (span.start.parentId == null && links.isNotEmpty)
        'links': [
          for (final link in links)
            {
              'traceId': link.traceId,
              'spanId': link.spanId,
              if (link.tracestate.isNotEmpty) 'traceState': link.tracestate,
            },
        ],
    };
    return {
      'resourceSpans': [
        {
          'resource': _resource(),
          'scopeSpans': [
            {
              'scope': {'name': 'praxo-core'},
              'spans': [value],
            },
          ],
        },
      ],
    };
  }

  Map<String, dynamic>? _metrics(_ActiveSpan span, LifecycleRecord end) {
    if (!const {'run', 'modelAttempt', 'toolAttempt'}.contains(end.kind)) {
      return null;
    }
    final point = <String, dynamic>{
      'attributes': [
        for (final entry in _labels(end).entries)
          _attribute(entry.key, entry.value),
      ],
      'startTimeUnixNano': span.start.timeUnixNano.toString(),
      'timeUnixNano': end.timeUnixNano.toString(),
    };
    final metrics = <Map<String, dynamic>>[
      {
        'name': end.kind == 'run'
            ? 'praxo.execution.runs'
            : 'praxo.execution.attempts',
        'sum': {
          'aggregationTemporality': 1,
          'isMonotonic': true,
          'dataPoints': [
            {...point, 'asInt': '1'}
          ],
        },
      },
    ];
    if (end.kind == 'run') {
      const bounds = [0.001, 0.01, 0.1, 1.0, 10.0, 60.0];
      final duration = end.durationNano / 1000000000;
      var bucket = bounds.indexWhere((bound) => duration <= bound);
      if (bucket < 0) bucket = bounds.length;
      metrics.add({
        'name': 'praxo.execution.run.duration',
        'unit': 's',
        'histogram': {
          'aggregationTemporality': 1,
          'dataPoints': [
            {
              ...point,
              'count': '1',
              'sum': duration,
              'explicitBounds': bounds,
              'bucketCounts': [
                for (var index = 0; index <= bounds.length; index++)
                  index == bucket ? '1' : '0',
              ],
            },
          ],
        },
      });
    }
    return {
      'resourceMetrics': [
        {
          'resource': _resource(),
          'scopeMetrics': [
            {
              'scope': {'name': 'praxo-core'},
              'metrics': metrics,
            },
          ],
        },
      ],
    };
  }
}
