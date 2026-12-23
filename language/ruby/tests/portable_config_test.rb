require 'tmpdir'
require_relative '../lib/praxo/experimental/portable_config'

module PortableConfigTests
  module_function

  def run(check)
    root = nil
    directory = __dir__
    loop do
      candidate = File.join(directory, 'spec/proposals/portable-config')
      if Dir.exist?(candidate)
        root = candidate
        break
      end
      parent = File.dirname(directory)
      break if parent == directory
      directory = parent
    end
    root ||= File.expand_path('../../../spec/proposals/portable-config', __dir__)
    %w[manifest.json mcp-manifest.json].each do |manifest_name|
      manifest = JSON.parse(File.read(File.join(root, 'fixtures', manifest_name)))

      manifest['cases'].each do |item|
        diagnostics = Praxo::PortableConfig.validate_file(
          File.join(root, item['file']),
          allow_no_policy: item.fetch('hostAllowNoPolicy', false)
        )
        check.call(diagnostics.empty? == item['valid'],
                   "portable config manifest #{item['file']}: #{diagnostics.map(&:code)}")
        Array(item['expect']).each do |expected|
          key = "#{expected['stage']}/#{expected['code']}"
          found = diagnostics.any? { |item_diagnostic| "#{item_diagnostic.stage}/#{item_diagnostic.code}" == key }
          check.call(found, "portable config manifest #{item['file']} missing #{key}")
        end
      end
    end

    too_large = Praxo::PortableConfig.validate(' ' * ((1 << 20) + 1))
    check.call(too_large.any? { |item| item.code == 'CONFIG_JSON_TOO_LARGE' },
               'portable config input limit')
    oversized_path = File.join(Dir.tmpdir, "praxo-oversized-#{Process.pid}.json")
    File.binwrite(oversized_path, ' ' * ((1 << 20) + 1))
    begin
      oversized_file = Praxo::PortableConfig.validate_file(oversized_path)
    ensure
      File.delete(oversized_path) if File.exist?(oversized_path)
    end
    check.call(oversized_file.any? { |item| item.code == 'CONFIG_JSON_TOO_LARGE' },
               'portable config file limit')
    deep = '{"agent":' + ('[' * 65) + (']' * 65) + '}'
    too_deep = Praxo::PortableConfig.validate(deep)
    check.call(too_deep.any? { |item| item.code == 'CONFIG_JSON_TOO_DEEP' },
               'portable config depth limit')

    no_limits = JSON.parse(File.read(File.join(root, 'example.catalog-read.json')))
    no_limits['agent'].delete('limits')
    ceiling = TestBindings.new
    ceiling.model_instance = ScriptModel.new([content_response('done')])
    ceiling.tools = {
      'catalog.lookup' => Praxo::Agent::FuncTool.new('catalog.lookup', 'catalog.lookup',
                                                     ->(arguments) { arguments })
    }
    ceiling.policy_hook = ->(_action) { Praxo::Models.decision(allowed: true) }
    ceiling.capabilities = ['final-tool-reauthorization']
    ceiling_rejected = false
    begin
      Praxo::PortableConfig.load(JSON.generate(no_limits), ceiling, max_steps_ceiling: 4)
    rescue Praxo::PortableConfig::ConfigError => error
      ceiling_rejected = error.diagnostics.any? do |item|
        item.code == 'CONFIG_LIMIT_EXCEEDS_CEILING'
      end
    end
    check.call(ceiling_rejected, 'portable config default maxSteps ceiling')

    calls = []
    tool = Praxo::Agent::FuncTool.new('catalog.lookup', 'catalog.lookup', lambda { |arguments|
      calls << arguments
      arguments
    })
    bindings = TestBindings.new
    bindings.model_instance = ScriptModel.new([
      tool_call_response('catalog.lookup'),
      content_response('done')
    ])
    bindings.tools = { 'catalog.lookup' => tool }
    bindings.policy_hook = ->(_action) { Praxo::Models.decision(allowed: true) }
    bindings.capabilities = ['final-tool-reauthorization']
    options, = Praxo::PortableConfig.load(
      File.binread(File.join(root, 'example.catalog-read.json')), bindings
    )
    result = Praxo::Agent.run_agent(options, Praxo::Models.session(id: 's'), 'go')
    check.call(result.output == 'done' && calls.length == 1, 'portable config tool loop')

    denied_calls = []
    denied_tool = Praxo::Agent::FuncTool.new('catalog.lookup', 'catalog.lookup', lambda { |arguments|
      denied_calls << arguments
      arguments
    })
    denied = TestBindings.new
    denied.model_instance = ScriptModel.new([
      tool_call_response('catalog.lookup'),
      content_response('done')
    ])
    denied.tools = { 'catalog.lookup' => denied_tool }
    denied.policy_hook = lambda { |action|
      Praxo::Models.decision(allowed: action.kind != 'tool.invoke')
    }
    denied.capabilities = ['final-tool-reauthorization']
    denied_options, = Praxo::PortableConfig.load(
      File.binread(File.join(root, 'example.catalog-read.json')), denied
    )
    denied_error = nil
    begin
      Praxo::Agent.run_agent(denied_options, Praxo::Models.session(id: 's'), 'go')
    rescue Praxo::Error => error
      denied_error = error
    end
    check.call(denied_error&.code == 'AGENT_POLICY_DENIED' && denied_calls.empty?,
               'portable config policy denial')

    extension_data = File.binread(File.join(root, 'valid/with-extensions.json'))
    missing = TestBindings.new
    missing.model_instance = ScriptModel.new([content_response('done')])
    missing.policy_hook = ->(_action) { Praxo::Models.decision(allowed: true) }
    extension_rejected = false
    begin
      Praxo::PortableConfig.load(extension_data, missing)
    rescue Praxo::PortableConfig::ConfigError => error
      extension_rejected = error.diagnostics.any? { |item| item.code == 'CONFIG_EXTENSION_UNSUPPORTED' }
    end
    check.call(extension_rejected, 'portable config required extension')

    optional = TestBindings.new
    optional.model_instance = ScriptModel.new([content_response('done')])
    optional.policy_hook = ->(_action) { Praxo::Models.decision(allowed: true) }
    optional.extensions = { 'middleware.pii-redaction.v1' => ->(_config) {} }
    _, optional_report = Praxo::PortableConfig.load(extension_data, optional)
    check.call(optional_report.extensions == ['middleware.pii-redaction.v1'] &&
               optional_report.skipped_extensions == ['memory.vector.v1'],
               'portable config optional extension')

    resolved = TestBindings.new
    resolved.model_instance = ScriptModel.new([content_response('done')])
    resolved.policy_hook = ->(_action) { Praxo::Models.decision(allowed: true) }
    resolved.extensions = {
      'middleware.pii-redaction.v1' => ->(_config) {},
      'memory.vector.v1' => ->(_config) {}
    }
    _, resolved_report = Praxo::PortableConfig.load(extension_data, resolved)
    check.call(resolved_report.skipped_extensions.empty? &&
               resolved_report.extensions.include?('memory.vector.v1'),
               'portable config required extension resolved')

    mcp_data = File.binread(File.join(root, 'valid/with-mcp-servers.json'))
    mcp_missing = TestBindings.new
    mcp_missing.model_instance = ScriptModel.new([content_response('done')])
    mcp_missing.policy_hook = ->(_action) { Praxo::Models.decision(allowed: true) }
    mcp_missing.tools = {
      'catalog.lookup' => Praxo::Agent::FuncTool.new('catalog.lookup', 'catalog.lookup',
                                                     ->(arguments) { arguments })
    }
    mcp_missing.capabilities = ['final-tool-reauthorization']
    mcp_rejected = false
    begin
      Praxo::PortableConfig.load(mcp_data, mcp_missing)
    rescue Praxo::PortableConfig::ConfigError => error
      mcp_rejected = error.diagnostics.any? do |item|
        item.stage == 'binding' && item.code == 'CONFIG_BINDING_UNRESOLVED'
      end
    end
    check.call(mcp_rejected, 'portable config required MCP binding')
    mcp_missing.mcp_servers = {
      'calendar.remote.v1' => Praxo::PortableConfig::MCPServerBinding.new(
        id: 'calendar.calendar-read.v1',
        binding: 'calendar.remote.v1',
        capabilities: %w[tools.list tools.call]
      )
    }
    _, mcp_report = Praxo::PortableConfig.load(mcp_data, mcp_missing)
    check.call(mcp_report.mcp_servers == ['calendar.calendar-read.v1'] &&
               mcp_report.skipped_mcp_servers.empty?,
               'portable config MCP binding resolved')

    optional_mcp_document = JSON.parse(File.read(File.join(root, 'valid/with-mcp-servers.json')))
    optional_mcp_document['mcpServers'][0]['required'] = false
    optional_mcp = TestBindings.new
    optional_mcp.model_instance = ScriptModel.new([content_response('done')])
    optional_mcp.policy_hook = ->(_action) { Praxo::Models.decision(allowed: true) }
    optional_mcp.tools = {
      'catalog.lookup' => Praxo::Agent::FuncTool.new('catalog.lookup', 'catalog.lookup',
                                                     ->(arguments) { arguments })
    }
    optional_mcp.capabilities = ['final-tool-reauthorization']
    _, optional_mcp_report = Praxo::PortableConfig.load(JSON.generate(optional_mcp_document), optional_mcp)
    check.call(optional_mcp_report.mcp_servers.empty? &&
               optional_mcp_report.skipped_mcp_servers == ['calendar.calendar-read.v1'],
               'portable config optional MCP skipped')
  end

  def content_response(text)
    Praxo::Models.response(message: Praxo::Models.message_assistant(text))
  end

  def tool_call_response(name)
    Praxo::Models.response(message: Praxo::Models.message(
      role: Praxo::Models::ASSISTANT,
      content: '',
      tool_calls: [Praxo::Models.tool_call(id: 'c1', name: name, arguments: {})]
    ))
  end

  class ScriptModel
    def initialize(responses)
      @responses = responses.dup
    end

    def generate(_request)
      @responses.shift
    end
  end

  class TestBindings
    attr_accessor :model_instance, :tools, :policy_hook, :capabilities, :extensions, :mcp_servers

    def initialize
      @tools = {}
      @capabilities = []
      @extensions = {}
      @mcp_servers = {}
    end

    def model(_adapter, _name)
      @model_instance
    end

    def tool(name, _binding)
      @tools.fetch(name)
    end

    def policy(_binding)
      @policy_hook
    end

    def supports_capability?(id)
      @capabilities.include?(id)
    end

    def supports_extension?(id)
      @extensions.key?(id)
    end

    def extension(id, config)
      @extensions.fetch(id).call(config)
    end

    def mcp_server(binding)
      @mcp_servers[binding]
    end
  end
end
