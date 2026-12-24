require 'digest'
require_relative '../lib/praxo'
require_relative 'contract04_support'

module Contract04LifecycleTests
  C04 = Praxo::Contract04

  module_function

  def run
    preflight_before_open
    extension_preflight_and_ownership
    release_order_and_borrowed
    late_open_and_partial_open
    partial_install_activate_and_uncooperative_cleanup
    input_mutation_and_frozen_scope
    independent_ownership_and_ceiling
    puts 'ruby contract04 lifecycle tests passed'
  end

  def lifecycle_doc(extensions: false, servers: 2)
    root = Contract04Support.proposal_root
    doc = Contract04Support.read_json(File.join(root, 'valid/with-mcp-servers.json'))
    doc['contractVersion'] = '0.4.0'
    if servers == 2
      doc['mcpServers'] << {
        'id' => 'calendar.secondary.v1', 'transport' => 'host-bound',
        'binding' => 'calendar.other.v1', 'capabilities' => ['tools.list']
      }
    end
    if extensions
      extended = Contract04Support.read_json(File.join(root, 'valid/with-extensions.json'))
      doc['extensions'] = extended['extensions'].map do |entry|
        copy = Contract04Support.deep_copy(entry)
        copy['required'] = true
        copy
      end
    end
    doc
  end

  def build_host(log, installer: nil, model: nil, capabilities: ['final-tool-reauthorization'])
    stats = { factories: 0, model_calls: 0, tool_calls: [] }
    model ||= Contract04Support::HostModel.new([Contract04Support.tool_response('catalog.lookup'), Contract04Support.text_response('done')])
    tool = Contract04Support::HostTool.new('catalog.lookup', stats[:tool_calls]) { |args| args }
    installer ||= Contract04Support::FakeInstaller.new(log)
    base = C04::Bindings.new(
      model: lambda { |_a, _m|
        stats[:factories] += 1
        model
      },
      tool: lambda { |name, _binding|
        raise ArgumentError, 'missing tool' unless name == 'catalog.lookup'

        tool
      },
      policy: ->(_b) { ->(_action) { Praxo::Models.decision(allowed: true) } },
      capabilities: capabilities,
      extension_installer: installer
    )
    known = {
      'calendar.remote.v1' => ['calendar.calendar-read.v1', %w[tools.list tools.call]],
      'calendar.other.v1' => ['calendar.secondary.v1', %w[tools.list tools.call]]
    }
    opens = []
    planner = lambda do |identifier, binding|
      log << "mcp-plan:#{binding}"
      raise C04::MCPBindingAbsent, 'absent' if binding == 'mcp.missing.v1'
      raise RuntimeError, 'planner failure' if binding == 'mcp.error.v1'

      entry = known[binding]
      raise C04::MCPBindingAbsent, 'unknown binding' unless entry

      open_fn = lambda do
        opens << binding
        log << "open:#{binding}"
        Contract04Support::OwnedTransport.new(log, binding)
      end
      C04::MCPPlan.new(C04::MCPServerBinding.new(identifier || entry[0], binding, entry[1]), open_fn)
    end
    [base, planner, stats, installer, opens]
  end

  def preflight_before_open
    modes = %w[absent-server wrong-id wrong-binding missing-capability planner-error unsupported-capability missing-tool missing-policy missing-model]
    modes.each do |mode|
      log = []
      caps = mode == 'unsupported-capability' ? [] : ['final-tool-reauthorization']
      base, planner, stats, _installer, opens = build_host(log, capabilities: caps)
      doc = lifecycle_doc(extensions: true, servers: 2)
      doc['agent']['tools'] << { 'name' => 'missing.tool', 'binding' => 'tool.missing.v1' } if mode == 'missing-tool'
      doc['agent']['governance']['toolScope'] = { 'mode' => 'named', 'names' => ['catalog.lookup'] } if mode == 'missing-tool'
      case mode
      when 'absent-server' then doc['mcpServers'][1]['binding'] = 'mcp.missing.v1'
      when 'planner-error' then doc['mcpServers'][1]['binding'] = 'mcp.error.v1'
      end
      if mode == 'missing-policy'
        doc['agent']['governance']['policy'] = { 'mode' => 'required', 'binding' => 'policy.missing.v1' }
        base.policy_proc = ->(_b) { nil }
      end
      if mode == 'missing-model'
        base.model_proc = ->(_a, _m) { raise ArgumentError, 'no model' }
      end
      if mode == 'missing-tool'
        original_tool_proc = base.tool_proc
        base.tool_proc = lambda { |name, binding|
          raise ArgumentError, 'missing' if name == 'missing.tool'

          original_tool_proc.call(name, binding)
        }
      end
      inner_planner = planner
      planner = lambda do |id, binding|
        plan = inner_planner.call(id, binding)
        case mode
        when 'wrong-id'
          C04::MCPPlan.new(C04::MCPServerBinding.new('wrong.v1', plan.binding.binding, plan.binding.capabilities), plan.open)
        when 'wrong-binding'
          C04::MCPPlan.new(C04::MCPServerBinding.new(plan.binding.id, 'other.v1', plan.binding.capabilities), plan.open)
        when 'missing-capability'
          C04::MCPPlan.new(C04::MCPServerBinding.new(plan.binding.id, plan.binding.binding, ['tools.list']), plan.open)
        else
          plan
        end
      end
      if %w[wrong-id wrong-binding missing-capability].include?(mode)
        doc['mcpServers'][0]['capabilities'] = ['tools.list', 'tools.call']
        doc['mcpServers'][1]['capabilities'] = ['tools.list', 'tools.call']
      end

      error = Contract04Support.capture_error(C04::ConfigError) do
        C04.load_config(JSON.generate(doc), C04::CandidateBindings.new(base, planner))
      end
      expected_code = mode == 'unsupported-capability' ? 'CONFIG_CAPABILITY_UNSUPPORTED' : 'CONFIG_BINDING_UNRESOLVED'
      Contract04Support.check(error.diagnostics.first.code == expected_code,
                              "preflight #{mode} code #{error.diagnostics.map(&:code).inspect}")
      Contract04Support.check(opens.empty? && log.none? { |e| e.start_with?('open:') },
                              "preflight #{mode} opened transports: #{log.inspect}")
      Contract04Support.check(stats[:model_calls].zero? && stats[:tool_calls].empty?,
                              "preflight #{mode} executed model/tool: #{stats.inspect}")
      Contract04Support.check(error.report.nil? || error.report.release == [], 'failed preflight release clean')
      Contract04Support.check(log.none? { |e| e.start_with?('install:') || e.start_with?('close:') || e.start_with?('cleanup:') },
                              "preflight #{mode} had lifecycle side effects: #{log.inspect}")
    end
  end

  def extension_preflight_and_ownership
    ['verify', 'mismatch', 'required-plan'].each do |mode|
      log = []
      installer = Contract04Support::FakeInstaller.new(log)
      installer.fail_verify = 'memory.vector.v1' if mode == 'verify'
      installer.mismatch = 'memory.vector.v1' if mode == 'mismatch'
      installer.fail_plan = 'memory.vector.v1' if mode == 'required-plan'
      base, planner, _stats, = build_host(log, installer: installer)
      error = Contract04Support.capture_error(C04::ConfigError) do
        C04.load_config(JSON.generate(lifecycle_doc(extensions: true, servers: 2)),
                        C04::CandidateBindings.new(base, planner))
      end
      Contract04Support.check(%w[CONFIG_EXTENSION_UNRESOLVED CONFIG_EXTENSION_UNSUPPORTED].include?(error.diagnostics.first.code),
                              "extension preflight code: #{error.diagnostics.map(&:code).inspect}")
      Contract04Support.check(log.none? { |e| e.start_with?('open:', 'install:', 'activate:', 'close:', 'cleanup:') },
                              "extension preflight #{mode} leaked effects: #{log.inspect}")
    end

    partial = Object.new
    partial.define_singleton_method(:plan) { |id, _c| C04::ExtensionPlan.new(id) }
    partial.define_singleton_method(:install) { |_plan| raise 'must not install without cleanup' }
    base, _planner, = build_host([], installer: nil)
    base.extension_installer = partial
    doc = lifecycle_doc(extensions: true, servers: 1)
    doc['mcpServers'] = []
    error = Contract04Support.capture_error(C04::ConfigError) do
      C04.load_config(JSON.generate(doc), base)
    end
    Contract04Support.check(error.diagnostics.first.code == 'CONFIG_EXTENSION_LIFECYCLE_UNSUPPORTED',
                            "partial installer code #{error.diagnostics.map(&:code).inspect}")
  end

  def release_order_and_borrowed
    log = []
    installer = Contract04Support::FakeInstaller.new(log)
    base, planner, = build_host(log, installer: installer)
    borrowed_transport = Contract04Support::OwnedTransport.new(log, 'borrowed')
    doc = lifecycle_doc(extensions: true, servers: 2)
    doc['mcpServers'] << {
      'id' => 'borrowed.server.v1', 'transport' => 'host-bound',
      'binding' => 'borrowed.v1', 'capabilities' => ['tools.list']
    }
    raw = JSON.generate(doc)
    full_planner = lambda do |id, binding|
      if binding == 'borrowed.v1'
        C04::MCPPlan.new(C04::MCPServerBinding.new('borrowed.server.v1', binding, ['tools.list']), nil)
      else
        planner.call(id, binding)
      end
    end
    created, report = C04.load_config(raw, C04::CandidateBindings.new(base, full_planner))
    Contract04Support.check(!created.nil?, 'expected assembled agent')
    Contract04Support.check(report.revision == Digest::SHA256.hexdigest(raw), 'revision sha256 hex')

    threads = Array.new(16) { Thread.new { report.release } }
    threads.each { |t| Contract04Support.check(t.value == [], 'concurrent release diagnostics') }
    Contract04Support.check(report.release == [], 'subsequent release')

    events = log
    Contract04Support.check(events.index('cleanup:memory.vector.v1') < events.index('cleanup:middleware.pii-redaction.v1'),
                            'extension cleanup reverse order')
    Contract04Support.check(events.index('cleanup:middleware.pii-redaction.v1') < events.index('close:calendar.other.v1'),
                            'extensions before transports')
    Contract04Support.check(events.index('close:calendar.other.v1') < events.index('close:calendar.remote.v1'),
                            'transport close reverse order')
    Contract04Support.check(events.count { |e| e.start_with?('close:') } == 2, 'exactly two owned closes')
    Contract04Support.check(!events.include?('close:borrowed') && borrowed_transport.closes.zero?, 'borrowed never closed')
  end

  def late_open_and_partial_open
    log = []
    base, planner, = build_host(log)
    release_open = Queue.new
    closed_signal = Queue.new
    closes = 0
    close_mutex = Mutex.new
    transport = Object.new
    transport.define_singleton_method(:close) do
      close_mutex.synchronize { closes += 1 }
      log << 'close:late'
      closed_signal << true
    end
    slow_open = lambda do
      release_open.pop
      transport
    end
    custom_planner = lambda do |id, binding|
      plan = planner.call(id, binding)
      C04::MCPPlan.new(plan.binding, binding == 'calendar.remote.v1' ? slow_open : nil)
    end
    doc = lifecycle_doc(extensions: false, servers: 1)
    raw = JSON.generate(doc)
    start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    error = Contract04Support.capture_error(C04::ConfigError) do
      C04.load_config(raw, C04::CandidateBindings.new(base, custom_planner), open_timeout: 0.05, cleanup_timeout: 0.05)
    end
    elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - start
    codes = error.diagnostics.map(&:code)
    Contract04Support.check(codes.first == 'CONFIG_BINDING_UNRESOLVED' && codes.include?('CONFIG_CLEANUP_INCOMPLETE'),
                            "late open codes: #{codes.inspect}")
    Contract04Support.check(elapsed < 2.0 && error.report.revision == Digest::SHA256.hexdigest(raw), 'late open bounded')

    release_open << true
    Contract04Support.queue_take(closed_signal, 3.0)
    sleep 0.05
    Contract04Support.check(closes == 1, "late resource close count #{closes}")
    still = error.report.release
    Contract04Support.check(still.map(&:code).include?('CONFIG_CLEANUP_INCOMPLETE'), 'late cleanup retains incomplete diagnostic')
    Contract04Support.check(closes == 1, 'late close never retried')

    log2 = []
    base2, planner2, = build_host(log2)
    partial_transport = Contract04Support::OwnedTransport.new(log2, 'partial-open')
    failing_open = -> { raise C04::PartialResourceError.new(partial_transport) }
    planner_b = lambda do |id, binding|
      plan = planner2.call(id, binding)
      C04::MCPPlan.new(plan.binding, binding == 'calendar.other.v1' ? failing_open : plan.open)
    end
    err2 = Contract04Support.capture_error(C04::ConfigError) do
      C04.load_config(JSON.generate(lifecycle_doc(extensions: false, servers: 2)),
                      C04::CandidateBindings.new(base2, planner_b))
    end
    Contract04Support.check(err2.diagnostics.first.code == 'CONFIG_BINDING_UNRESOLVED', 'partial open primary code')
    Contract04Support.check(partial_transport.closes == 1, 'partial open transport closed once')
    Contract04Support.check(log2.include?('close:calendar.remote.v1'), 'prior opened transport closed')
    Contract04Support.check(err2.report.release == [], 'partial open failure release repeat clean')
    Contract04Support.check(partial_transport.closes == 1, 'partial open close not repeated')

    log_nil = []
    base_nil, planner_nil, = build_host(log_nil)
    nil_open = -> { nil }
    planner_nil2 = lambda do |id, binding|
      plan = planner_nil.call(id, binding)
      C04::MCPPlan.new(plan.binding, binding == 'calendar.remote.v1' ? nil_open : plan.open)
    end
    err_nil = Contract04Support.capture_error(C04::ConfigError) do
      C04.load_config(JSON.generate(lifecycle_doc(extensions: false, servers: 1)),
                      C04::CandidateBindings.new(base_nil, planner_nil2))
    end
    Contract04Support.check(err_nil.diagnostics.length == 1 && err_nil.diagnostics.first.code == 'CONFIG_BINDING_UNRESOLVED',
                            "nil transport diagnostics: #{err_nil.diagnostics.map(&:code).inspect}")
    Contract04Support.check(err_nil.report.release == [], 'nil transport release clean')
  end

  def partial_install_activate_and_uncooperative_cleanup
    ['partial-install', 'activate', 'unowned'].each do |mode|
      log = []
      installer = Contract04Support::FakeInstaller.new(log)
      if mode == 'partial-install'
        installer.partial_install = 'memory.vector.v1'
      elsif mode == 'activate'
        installer.fail_activate = 'memory.vector.v1'
      end
      base, planner, = build_host(log, installer: installer)
      if mode == 'unowned'
        unowned = Object.new
        %i[plan verify install activate].each do |method|
          unowned.define_singleton_method(method) { |*args| installer.public_send(method, *args) }
        end
        base.extension_installer = unowned
      end
      error = Contract04Support.capture_error(C04::ConfigError) do
        C04.load_config(JSON.generate(lifecycle_doc(extensions: true, servers: 2)),
                        C04::CandidateBindings.new(base, planner))
      end
      expected = mode == 'unowned' ? 'CONFIG_EXTENSION_LIFECYCLE_UNSUPPORTED' : 'CONFIG_EXTENSION_UNRESOLVED'
      Contract04Support.check(error.diagnostics.first.code == expected,
                              "#{mode} primary code #{error.diagnostics.map(&:code).inspect}")
      closes = log.count { |e| e == 'close:calendar.other.v1' || e == 'close:calendar.remote.v1' }
      Contract04Support.check(closes == (mode == 'unowned' ? 0 : 2), "#{mode} transport closes #{closes}")
      if mode != 'unowned'
        Contract04Support.check(log.include?('cleanup:middleware.pii-redaction.v1'), 'prior extension cleaned')
        Contract04Support.check(log.include?('cleanup:memory.vector.v1'), 'partial extension cleaned')
      end
    end

    log = []
    installer = Contract04Support::FakeInstaller.new(log)
    installer.fail_activate = 'memory.vector.v1'
    installer.block_cleanup = true
    base, planner, = build_host(log, installer: installer)
    start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    error = Contract04Support.capture_error(C04::ConfigError) do
      C04.load_config(JSON.generate(lifecycle_doc(extensions: true, servers: 2)),
                      C04::CandidateBindings.new(base, planner), cleanup_timeout: 0.05)
    end
    elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - start
    Contract04Support.check(elapsed < 3.0, 'uncooperative cleanup hung')
    codes = error.diagnostics.map(&:code)
    Contract04Support.check(codes.first == 'CONFIG_EXTENSION_UNRESOLVED' && codes.include?('CONFIG_CLEANUP_INCOMPLETE'),
                            "uncooperative cleanup codes #{codes.inspect}")
    Contract04Support.check(log.include?('close:calendar.other.v1') && log.include?('close:calendar.remote.v1'),
                            'blocked extension prevented transport closes')
    serialized = JSON.generate(error.diagnostics.map(&:as_dict))
    Contract04Support.check(!serialized.include?('SECRET'), 'cleanup diagnostics leaked detail')

    log_fail = []
    base_f, planner_f, = build_host(log_fail)
    fail_close_transport = Contract04Support::OwnedTransport.new(log_fail, 'failing', fail_close: true)
    p_fail = lambda do |id, binding|
      plan = planner_f.call(id, binding)
      open_fn = binding == 'calendar.remote.v1' ? -> { fail_close_transport } : plan.open
      C04::MCPPlan.new(plan.binding, open_fn)
    end
    created, report = C04.load_config(JSON.generate(lifecycle_doc(extensions: false, servers: 1)),
                                      C04::CandidateBindings.new(base_f, p_fail))
    Contract04Support.check(!created.nil?, 'failing close host assembled')
    first = report.release
    Contract04Support.check(first.map(&:code).include?('CONFIG_CLEANUP_FAILED'), "cleanup failed code #{first.map(&:code).inspect}")
    Contract04Support.check(!JSON.generate(first.map(&:as_dict)).include?('SECRET'), 'close error message sanitized')
    first[0].path[0] = 'mutated'
    second = report.release
    Contract04Support.check(second[0].path[0] == 'mcpServers', 'caller mutated retained cleanup evidence')
    Contract04Support.check(fail_close_transport.closes == 1, 'uncertain close retried')
  end

  def input_mutation_and_frozen_scope
    log = []
    base, planner, stats, = build_host(log)
    entered = Queue.new
    gate = Queue.new
    p_slow = lambda do |id, binding|
      plan = planner.call(id, binding)
      open_fn = lambda do
        entered << true
        gate.pop
        Contract04Support::OwnedTransport.new(log, binding)
      end
      C04::MCPPlan.new(plan.binding, binding == 'calendar.remote.v1' ? open_fn : nil)
    end
    raw = JSON.generate(lifecycle_doc(extensions: false, servers: 1))
    digest = Digest::SHA256.hexdigest(raw)
    result_box = Queue.new
    worker = Thread.new do
      begin
        result_box << [:ok, C04.load_config(raw, C04::CandidateBindings.new(base, p_slow))]
      rescue StandardError => e
        result_box << [:error, e]
      end
    end
    Contract04Support.queue_take(entered, 3.0)
    raw.replace(' ' * raw.bytesize)
    gate << true
    kind, value = Contract04Support.timeout_after(5) { result_box.pop }
    worker.join(2)
    Contract04Support.check(kind == :ok, "input mutation assembly failed: #{value.inspect}")
    created, report = value
    Contract04Support.check(report.revision == digest, 'effective revision changed after mutation')
    Contract04Support.check(!created.run('snapshot-run', 'run').nil?, 'run after input mutation failed')
    Contract04Support.check(report.release == [], 'release after mutation')

    doc = JSON.parse(File.read(File.join(Contract04Support.proposal_root, 'example.catalog-read.json')))
    doc['contractVersion'] = '0.4.0'
    doc['agent']['governance']['toolScope'] = { 'mode' => 'all-registered' }
    doc_raw = JSON.generate(doc)

    [true, false].each do |allowed|
      original_calls = []
      replacement_calls = []
      extra_calls = []
      original = Contract04Support::HostTool.new('catalog.lookup', original_calls) { |a| a }
      replacement = Contract04Support::HostTool.new('catalog.lookup', replacement_calls) { |a| a }
      extra = Contract04Support::HostTool.new('extra.tool', extra_calls) { |a| a }
      tools_table = { 'catalog.lookup' => original }
      policy_allowed = allowed
      model = Contract04Support::HostModel.new([
        Contract04Support.tool_response('catalog.lookup'), Contract04Support.text_response('done')
      ])
      policy = lambda do |action|
        ok = action.kind != 'tool.invoke' || policy_allowed
        Praxo::Models.decision(allowed: ok)
      end
      host = C04::Bindings.new(
        model: ->(_a, _m) { model },
        tool: ->(name, _b) { tools_table.fetch(name) },
        policy: ->(_b) { policy },
        capabilities: ['final-tool-reauthorization']
      )
      agent, rep = C04.load_config(doc_raw, host)
      Contract04Support.check(rep.revision == Digest::SHA256.hexdigest(doc_raw), 'scope revision digest')
      tools_table['catalog.lookup'] = replacement
      tools_table['extra.tool'] = extra
      host.tool_proc = ->(name, _b) { tools_table.fetch(name) }
      doc['agent']['governance']['toolScope']['names'] = ['extra.tool']

      if allowed
        result = agent.run('scope-allow', 'read')
        Contract04Support.check(result.output == 'done', 'frozen scope allow output')
        Contract04Support.check(original_calls.length == 1 && replacement_calls.empty? && extra_calls.empty?,
                                'frozen scope invoked wrong tool')
      else
        err = Contract04Support.capture_error(Praxo::Error) { agent.run('scope-deny', 'read') }
        Contract04Support.check(err.code == 'AGENT_POLICY_DENIED', "policy deny code #{err.code}")
        Contract04Support.check(original_calls.empty? && replacement_calls.empty?, 'denied policy executed tool')
      end
      Contract04Support.check(rep.release == [], 'scope report release')
    end

    hidden_calls = []
    hidden = Contract04Support::HostTool.new('extra.tool', hidden_calls)
    doc2 = JSON.parse(File.read(File.join(Contract04Support.proposal_root, 'valid/with-mcp-servers.json')))
    doc2['contractVersion'] = '0.4.0'
    raw2 = JSON.generate(doc2)
    host2 = C04::Bindings.new(
      model: ->(_a, _m) { Contract04Support::HostModel.new([Contract04Support.tool_response('extra.tool')]) },
      tool: ->(name, _b) { name == 'extra.tool' ? hidden : Praxo::Agent::FuncTool.new(name, name, ->(a) { a }) },
      policy: ->(_b) { ->(_action) { Praxo::Models.decision(allowed: true) } },
      capabilities: ['final-tool-reauthorization']
    )
    mcp_planner = ->(id, binding) { C04::MCPPlan.new(C04::MCPServerBinding.new(id, binding, %w[tools.list tools.call]), nil) }
    assembled2, rep2 = C04.load_config(raw2, C04::CandidateBindings.new(host2, mcp_planner))
    err2 = Contract04Support.capture_error(Praxo::Error) { assembled2.run('mcp-scope', 'delete') }
    Contract04Support.check(%w[AGENT_TOOL_NOT_ALLOWED TOOL_NOT_FOUND].include?(err2.code), "MCP widened authority: #{err2.code}")
    Contract04Support.check(hidden_calls.empty?, 'undeclared tool executed via MCP/scope')
    rep2.release
  end

  def independent_ownership_and_ceiling
    doc = lifecycle_doc(extensions: false, servers: 1)
    raw = JSON.generate(doc)
    sets = []
    planner = lambda do |id, binding|
      set_log = []
      opens = []
      transport = nil
      open_fn = lambda do
        transport = Contract04Support::OwnedTransport.new(set_log, "owned-#{sets.length}")
        opens << transport
        transport
      end
      sets << { log: set_log, opens: opens, transport: -> { transport } }
      C04::MCPPlan.new(C04::MCPServerBinding.new(id, binding, %w[tools.list tools.call]), open_fn)
    end
    base, = build_host([])
    a1, r1 = C04.load_config(raw, C04::CandidateBindings.new(base, planner))
    a2, r2 = C04.load_config(raw, C04::CandidateBindings.new(base, planner))
    Contract04Support.check(r1.revision == r2.revision, 'same bytes same revision')
    first_transport = sets[0][:transport].call
    second_transport = sets[1][:transport].call
    Contract04Support.check(r1.release == [], 'first assembly release')
    Contract04Support.check(first_transport.closes == 1 && second_transport.closes.zero?,
                            'first release closed another assembly resource')
    Contract04Support.check(!a2.run('second-owner', 'run').nil?, 'second assembly run after first release')
    Contract04Support.check(r2.release == [] && second_transport.closes == 1, 'second release closes own resource')
  end
end
