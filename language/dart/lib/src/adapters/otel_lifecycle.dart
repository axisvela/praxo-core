import 'dart:convert';

import '../candidate/outcome.dart';
import '../lifecycle.dart';
import 'otel_lifecycle_propagation.dart';
import 'otel_sink.dart';

export 'otel_lifecycle_propagation.dart';

part 'otel_lifecycle_payload.dart';

class _ActiveSpan {
  final LifecycleRecord start;
  final String traceId;
  final String spanId;
  final String? parentSpanId;
  final String tracestate;
  _ActiveSpan(this.start, this.traceId, this.spanId, this.parentSpanId,
      this.tracestate);
}

class _ExportBatch {
  final Map<String, dynamic> traces;
  final Map<String, dynamic>? metrics;
  bool tracesSent = false;
  _ExportBatch(this.traces, this.metrics);
}

class OtelLifecycleObserver implements LifecycleObserver {
  final String endpoint;
  final String metricsEndpoint;
  final String serviceName;
  final OtelTransport transport;
  final bool includeCorrelationIds;
  final int maxQueue;
  final int maxActive;
  final OtelTraceContext? parent;
  final List<OtelTraceContext> links;
  final Map<String, _ActiveSpan> _active = {};
  final List<_ExportBatch> _queue = [];
  int dropped = 0;
  int exportFailures = 0;
  bool _flushing = false;

  OtelLifecycleObserver({
    this.endpoint = 'http://127.0.0.1:4318/v1/traces',
    this.metricsEndpoint = 'http://127.0.0.1:4318/v1/metrics',
    this.serviceName = 'praxo-core',
    required this.transport,
    this.includeCorrelationIds = false,
    this.maxQueue = 256,
    this.maxActive = 256,
    this.parent,
    List<OtelTraceContext> links = const [],
  }) : links = List.unmodifiable(links) {
    for (final url in [endpoint, metricsEndpoint]) {
      final uri = Uri.tryParse(url);
      if (uri == null ||
          !const ['http', 'https'].contains(uri.scheme) ||
          uri.host.isEmpty ||
          uri.userInfo.isNotEmpty ||
          uri.hasFragment) {
        throw ArgumentError('invalid OTLP endpoint');
      }
    }
    if (maxQueue < 1 ||
        maxQueue > 65536 ||
        maxActive < 1 ||
        maxActive > 65536 ||
        links.length > 16 ||
        serviceName.length > 128) {
      throw ArgumentError('invalid OTLP limits');
    }
  }

  int get pending => _queue.length;
  int get active => _active.length;

  @override
  void observe(LifecycleRecord record) {
    if (!lifecycleSpanNames.containsKey(record.kind)) return;
    if (record.phase == 'start') {
      if (_active.containsKey(record.id)) return;
      if (_active.length >= maxActive) {
        dropped++;
        return;
      }
      final ancestor = _active[record.parentId];
      if (record.parentId != null && ancestor == null) {
        dropped++;
        return;
      }
      _active[record.id] = _ActiveSpan(
          record,
          ancestor?.traceId ?? parent?.traceId ?? lifecycleId(),
          lifecycleId().substring(0, 16),
          ancestor?.spanId ?? parent?.spanId,
          ancestor?.tracestate ?? parent?.tracestate ?? '');
      return;
    }
    if (record.phase != 'end') return;
    final span = _active.remove(record.id);
    if (span == null) return;
    if (_queue.length >= maxQueue) {
      dropped++;
      return;
    }
    _queue.add(_ExportBatch(_traces(span, record), _metrics(span, record)));
  }

  bool flush({int maxBatches = 256}) {
    if (maxBatches < 1 || maxBatches > 65536) {
      throw ArgumentError('invalid flush bound');
    }
    if (_flushing) return false;
    _flushing = true;
    try {
      for (var count = 0; count < maxBatches && _queue.isNotEmpty; count++) {
        final batch = _queue.first;
        try {
          if (!batch.tracesSent) {
            if (!_send(endpoint, batch.traces)) return false;
            batch.tracesSent = true;
          }
          if (batch.metrics != null &&
              !_send(metricsEndpoint, batch.metrics!)) {
            return false;
          }
          _queue.removeAt(0);
        } catch (_) {
          exportFailures++;
          return false;
        }
      }
      return _queue.isEmpty;
    } finally {
      _flushing = false;
    }
  }

  bool _send(String url, Map<String, dynamic> payload) {
    final response = transport(
        'POST', url, jsonEncode(payload), {'content-type': 'application/json'});
    if (response.status >= 200 && response.status < 300) return true;
    exportFailures++;
    return false;
  }
}
