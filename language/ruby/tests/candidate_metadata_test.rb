module CandidateTests
  def self.metadata_tests
    %i[registry name].each do |kind|
      model_calls = 0
      tool_calls = 0
      metadata_calls = 0
      native = RuntimeError.new('metadata credential')
      registry = A::ToolRegistry.new
      registry.register(A::FuncTool.new('echo', '', ->(_args) { tool_calls += 1 }))
      if kind == :registry
        registry.define_singleton_method(:specs) { metadata_calls += 1; raise native }
      else
        spec = Object.new
        spec.define_singleton_method(:name) { metadata_calls += 1; raise native }
        registry.define_singleton_method(:specs) { [spec] }
      end
      source = C::Options.new(model { |_request| model_calls += 1 })
      source.tools = registry
      source.allow_all_tools = true
      runner = C::Runner.new(source)
      invoke = -> { runner.run(M.session(id: 'metadata'), 'go') }
      source.model = nil
      failure('AGENT_MODEL_REQUIRED', 'run.validate', &invoke)
      source.model = model { |_request| model_calls += 1 }
      failure('AGENT_POLICY_REQUIRED', 'run.validate', &invoke)
      source.policy = ->(_action) { M::Decision.new(allowed: true) }
      source.require_tool_scope = true
      failure('AGENT_TOOL_SCOPE_REQUIRED', 'run.validate', &invoke)
      source.require_tool_scope = false
      source.allowed_tools = []
      failure('AGENT_INVALID_OPTIONS', 'run.validate', &invoke)
      source.allowed_tools = nil
      registry.define_singleton_method(:specs) { raise 'must not resnapshot' }
      2.times do
        error = failure('AGENT_INVALID_OPTIONS', 'run.validate', &invoke)
        check(error.cause.equal?(native), 'assembly metadata cause retained')
      end
      check(metadata_calls == 1, 'metadata enumerated once at assembly')
      check(model_calls.zero? && tool_calls.zero?, 'metadata failure invokes no model or tool')
    end
    source = C::Options.new(A::StaticModel.new('done'))
    source.allow_all_tools = true
    source.tools = Object.new
    interrupt = Interrupt.new('stop')
    source.tools.define_singleton_method(:specs) { raise interrupt }
    begin
      C::Runner.new(source)
      raise 'interrupt must escape assembly'
    rescue Interrupt => error
      check(error.equal?(interrupt), 'interrupt not captured')
    end
  end
end
