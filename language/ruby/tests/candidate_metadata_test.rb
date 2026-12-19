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
    binding_tests
  end

  def self.binding_tests
    [false, true].each do |allow_all|
      registry = A::ToolRegistry.new
      original_calls = 0
      replacement_calls = 0
      registry.register(A::FuncTool.new('echo', 'original', lambda do |_args|
        original_calls += 1
        'original'
      end))
      advertised = []
      step = 0
      model = model do |request|
        advertised << request.tools.map { |spec| [spec.name, spec.description] }
        step += 1
        if step == 1
          M.response(message: M.message_assistant('', [
            M.tool_call(id: 'c1', name: 'echo', arguments: {})
          ]))
        else
          M.response(message: M.message_assistant('done'))
        end
      end
      source = C::Options.new(model)
      source.policy = ->(_action) { M::Decision.new(allowed: true) }
      source.tools = registry
      if allow_all
        source.allowed_tools = nil
        source.allow_all_tools = true
      else
        source.allowed_tools = ['echo']
      end
      runner = C::Runner.new(source)
      registry.register(A::FuncTool.new('echo', 'replacement', lambda do |_args|
        replacement_calls += 1
        'replacement'
      end))
      result = runner.run(M.session(id: 'binding'), 'go')
      check(result.output == 'done', 'binding output')
      check(advertised.first == [['echo', 'original']], 'binding specs stay original')
      check(original_calls == 1 && replacement_calls.zero?, 'binding invokes original')
    end
  end
end
