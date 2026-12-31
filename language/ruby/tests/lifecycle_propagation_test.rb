module LifecycleOtelTests
  module_function

  def pair(adapter, outcome: 'completed', error: nil)
    identity = { run_id: 'run-private', root_run_id: 'root-private',
                 parent_run_id: 'parent-private', session_id: 'session-private',
                 action_id: '', attempt_id: '', kind: 'run' }
    adapter.observe_lifecycle(L::Event.new(**identity, phase: 'start', at: Time.at(100).utc))
    adapter.observe_lifecycle(L::Event.new(**identity, phase: 'end', at: Time.at(102).utc,
                                         outcome: outcome, error: error))
  end

  def propagation_and_outcomes
    propagator = A::OtelW3CPropagator.new
    headers = { 'traceparent' => "00-#{'a' * 32}-#{'b' * 16}-00", 'tracestate' => 'vendor=state' }
    context = propagator.extract(headers.merge('baggage' => 'secret=private'))
    check(context.flags == '00' && propagator.inject(context) == headers, 'W3C roundtrip excludes baggage')
    check(propagator.extract({}).nil?, 'absent trace context')
    [
      { 'traceparent' => 'invalid' },
      { 'traceparent' => "00-#{'0' * 32}-#{'b' * 16}-01" },
      headers.merge('tracestate' => 'vendor=a,vendor=b'),
      headers.merge('traceparent' => headers['traceparent'] + "\r\ninjected: value"),
      headers.merge('Traceparent' => headers['traceparent'])
    ].each do |invalid|
      expect_error('AGENT_CORRELATION_INVALID') { propagator.extract(invalid) }
    end
    capture = Capture.new
    adapter = A::OtelLifecycle.new(
      transport: capture.method(:call), include_correlation_ids: true, metrics_enabled: false,
      links: ->(_event) { [context, { 'traceparent' => 'invalid' }] }
    )
    propagator.with_context(headers) { pair(adapter) }
    check(A::OtelW3CPropagator.current.nil?, 'trace context restored')
    adapter.flush
    span = capture.spans[0]
    check(span['traceId'] == context.trace_id && span['parentSpanId'] == context.span_id, 'incoming parent')
    check(span['traceState'] == 'vendor=state' && span['flags'] == 0, 'unsampled W3C context preserved')
    check(span['links'].length == 1 && span['links'][0]['spanId'] == context.span_id, 'validated links')
    check(attrs(span)['praxo.run.id'] == 'run-private' &&
          attrs(span)['praxo.session.id'] == 'session-private', 'correlation opt-in')
    check(capture.metrics.empty?, 'metrics opt-out')
    check(span['startTimeUnixNano'] == '100000000000' &&
          span['endTimeUnixNano'] == '102000000000', 'exact duration')
    {
      'completed' => 1, 'policy-denied' => 0, 'unknown' => 0,
      'failed' => 2, 'cancelled' => 2, 'timeout' => 2
    }.each do |outcome, status|
      capture = Capture.new
      adapter = A::OtelLifecycle.new(transport: capture.method(:call))
      pair(adapter, outcome: outcome)
      adapter.flush
      check(capture.spans[0]['status']['code'] == status, "outcome status #{outcome}")
      check(attrs(capture.spans[0])['praxo.outcome'] == outcome, "outcome #{outcome}")
      duration = capture.metrics.find { |metric| metric['name'] == 'praxo.execution.run.duration' }
      check(duration['histogram']['dataPoints'][0]['sum'] == 2.0, 'duration histogram seconds')
    end
    capture = Capture.new
    adapter = A::OtelLifecycle.new(transport: capture.method(:call))
    pair(adapter, outcome: 'failed', error: L::ErrorClass.new(
      code: 'credential-private', category: 'tenant-private', operation: 'URL-private'
    ))
    adapter.flush
    check(!JSON.generate(capture.requests).include?('private'), 'unbounded error metadata sanitized')
    legacy_dedup
    loopback_transport
  end

  def legacy_dedup
    sink = Object.new
    seen = []
    sink.define_singleton_method(:emit) { |event| seen << event }
    dedup = A::OtelLegacyProjectionDedup.new(sink, skip_lifecycle_covered_events: true, max_seen: 1)
    %w[run.started run.completed run.failed tool.call].each do |type|
      dedup.emit(M.event(type: type, session_id: 's', run_id: 'r'))
    end
    event = M.event(type: 'tool.interrupt', session_id: 's', run_id: 'r')
    dedup.emit(event)
    dedup.emit(event)
    check(seen == [event], 'covered legacy events suppressed and remaining event deduplicated')
    dedup.emit(M.event(type: 'custom.event', session_id: 's', run_id: 'r'))
    dedup.emit(event)
    check(seen.length == 3, 'bounded legacy dedup eviction')
  end

  def loopback_transport
    server = TCPServer.new('127.0.0.1', 0)
    port = server.addr[1]
    requests = []
    receiver = Thread.new do
      Timeout.timeout(10) do
        2.times do
          client = server.accept
          begin
            line = client.gets
            headers = {}
            while (header = client.gets) && header != "\r\n"
              key, value = header.split(':', 2)
              headers[key.downcase] = value.strip
            end
            body = client.read(headers.fetch('content-length').to_i)
            requests << [line, JSON.parse(body)]
            client.write "HTTP/1.1 200 OK\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
          ensure
            client.close
          end
        end
      end
    end
    adapter = A::OtelLifecycle.new(
      endpoint: "http://127.0.0.1:#{port}/v1/traces",
      metrics_endpoint: "http://127.0.0.1:#{port}/v1/metrics", timeout: 2
    )
    pair(adapter)
    check(adapter.flush == 2, 'default OTLP HTTP transport')
    receiver.value
    check(requests[0][0].start_with?('POST /v1/traces '), 'loopback traces route')
    check(requests[1][0].start_with?('POST /v1/metrics '), 'loopback metrics route')
    check(!JSON.generate(requests).include?('private'), 'loopback privacy')
  ensure
    server&.close
    receiver&.join(1)
  end
end
