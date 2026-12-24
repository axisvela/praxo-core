require 'json'

module Praxo
  # Experimental portable-configuration loader. Not required by praxo.rb and not
  # part of the declared public API snapshot.
  module PortableConfig
    API_VERSION = 'praxo.config/v1'
    SUPPORTED_CONTRACT = '0.3.0'
    MAX_PORTABLE_INT = 2_147_483_647
    MAX_INPUT_BYTES = 1 << 20
    MAX_DEPTH = 64
    SEMVER = /\A[0-9]+\.[0-9]+\.[0-9]+\z/.freeze
    ENV_NAME = /\A[A-Za-z_][A-Za-z0-9_]*\z/.freeze
    REQUIREMENT = /\A[a-z0-9][a-z0-9.-]*\z/.freeze
    EXTENSION_ID = /\A[a-z][a-z0-9-]*(\.[a-z0-9][a-z0-9-]*)+\.[v][0-9]+\z/.freeze
    MCP_SERVER_ID = /\A[a-z][a-z0-9-]*(\.[a-z0-9][a-z0-9-]*)*\.[v][0-9]+\z/.freeze
    STAGE_ORDER = {
      'parse' => 0, 'schema' => 1, 'semantics' => 2, 'binding' => 3, 'run' => 4
    }.freeze

    Diagnostic = Struct.new(:stage, :code, :path, :message)
    AssemblyReport = Struct.new(:extensions, :skipped_extensions, :mcp_servers, :skipped_mcp_servers)
    MCPServerBinding = Struct.new(:id, :binding, :capabilities, keyword_init: true)

    class ConfigError < StandardError
      attr_reader :diagnostics

      def initialize(diagnostics)
        super(diagnostics.map(&:code).join('; '))
        @diagnostics = diagnostics
      end
    end

    class ParseError < StandardError
      attr_reader :code

      def initialize(code, message)
        super(message)
        @code = code
      end
    end

    module_function

    def validate(data, allow_no_policy: false)
      document = parse_document(data)
      diagnostics = schema_diagnostics(document) + semantic_diagnostics(document, allow_no_policy)
      diagnostics.sort_by do |item|
        [STAGE_ORDER.fetch(item.stage, 9), item.path.map(&:to_s), item.code]
      end
    rescue ParseError => error
      [Diagnostic.new('parse', error.code, [], error.message)]
    end

    def validate_file(path, allow_no_policy: false)
      if File.size(path) > MAX_INPUT_BYTES
        return [Diagnostic.new('parse', 'CONFIG_JSON_TOO_LARGE', [],
                               'configuration exceeds the input limit')]
      end
      validate(File.binread(path), allow_no_policy: allow_no_policy)
    end

    def load(data, bindings, allow_no_policy: false, max_steps_ceiling: nil)
      diagnostics = validate(data, allow_no_policy: allow_no_policy)
      raise ConfigError.new(diagnostics) unless diagnostics.empty?

      document = parse_document(data)
      if document['contractVersion'] != SUPPORTED_CONTRACT
        raise ConfigError.new([
          Diagnostic.new('semantics', 'CONFIG_CONTRACT_UNSUPPORTED', ['contractVersion'],
                         'execution contract is not supported by this implementation')
        ])
      end
      agent = document['agent']
      report = AssemblyReport.new([], [], [], [])

      Array(document['mcpServers']).each_with_index do |server, index|
        required = server.key?('required') ? server['required'] : true
        instance = bindings.respond_to?(:mcp_server) ? bindings.mcp_server(server['binding']) : nil
        matched = instance &&
                  instance.respond_to?(:id) && instance.id == server['id'] &&
                  instance.respond_to?(:binding) && instance.binding == server['binding']
        unless matched
          if required
            raise ConfigError.new([
              binding_diagnostic('CONFIG_BINDING_UNRESOLVED', ['mcpServers', index.to_s],
                                 'MCP server binding is not supplied by the host')
            ])
          end
          report.skipped_mcp_servers << server['id']
          next
        end
        supplied = Array(instance.respond_to?(:capabilities) ? instance.capabilities : [])
        missing = Array(server['capabilities']).find { |capability| !supplied.include?(capability) }
        if missing
          if required
            raise ConfigError.new([
              binding_diagnostic('CONFIG_BINDING_UNRESOLVED',
                                 ['mcpServers', index.to_s, 'capabilities'],
                                 'MCP server capability is not supplied by the host')
            ])
          end
          report.skipped_mcp_servers << server['id']
          next
        end
        report.mcp_servers << server['id']
      end

      Array(agent['requirements']).each do |requirement|
        next if bindings.supports_capability?(requirement)

        raise ConfigError.new([
          semantic('CONFIG_CAPABILITY_UNSUPPORTED', ['agent', 'requirements'],
                   'mandatory capability is not supported by the selected implementation')
        ])
      end

      pending_extensions = []
      Array(document['extensions']).each do |extension|
        id = extension['id']
        required = extension.key?('required') ? extension['required'] : true
        unless bindings.supports_extension?(id)
          if required
            raise ConfigError.new([
              semantic('CONFIG_EXTENSION_UNSUPPORTED', ['extensions'],
                       'required extension is not supported by the selected implementation')
            ])
          end
          report.skipped_extensions << id
          next
        end
        pending_extensions << [id, extension['config'] || {}]
      end

      model = bindings.model(agent.dig('model', 'adapter'), agent.dig('model', 'model'))
      registry = Praxo::Agent::ToolRegistry.new
      Array(agent['tools']).each do |item|
        tool = bindings.tool(item['name'], item['binding'])
        unless tool.name == item['name']
          raise ConfigError.new([
            semantic('CONFIG_BINDING_UNRESOLVED', ['agent', 'tools'],
                     'declared tool binding is not supplied by the host')
          ])
        end
        registry.register(tool)
      end

      policy_spec = agent.dig('governance', 'policy')
      policy = nil
      if policy_spec.is_a?(Hash) && policy_spec['mode'] == 'required'
        policy = bindings.policy(policy_spec['binding'])
        if policy.nil?
          raise ConfigError.new([
            semantic('CONFIG_BINDING_UNRESOLVED', ['agent', 'governance', 'policy'],
                     'policy binding is not supplied by the host')
          ])
        end
      end

      pending_extensions.each do |id, config|
        begin
          bindings.extension(id, config)
        rescue StandardError
          raise ConfigError.new([
            semantic('CONFIG_EXTENSION_UNRESOLVED', ['extensions'],
                     'extension binding is not supplied by the host')
          ])
        end
        report.extensions << id
      end

      options = Praxo::Agent::AgentOptions.new(model)
      options.tools = registry
      options.policy = policy
      options.scope = build_scope(agent.dig('governance', 'toolScope'), registry)
      limit = agent.dig('limits', 'maxSteps') || 8
      if max_steps_ceiling && limit > max_steps_ceiling
        raise ConfigError.new([
          semantic('CONFIG_LIMIT_EXCEEDS_CEILING', ['agent', 'limits', 'maxSteps'],
                   'maxSteps exceeds the host ceiling')
        ])
      end
      options.max_steps = limit
      [options, report]
    end

    def build_scope(spec, registry)
      return nil unless spec.is_a?(Hash)

      case spec['mode']
      when 'none'
        Praxo::Agent::ToolScope.new(:none, [])
      when 'named'
        Praxo::Agent::ToolScope.new(:named, Array(spec['names']).dup)
      when 'all-registered'
        Praxo::Agent::ToolScope.new(:named, registry.specs.map(&:name))
      end
    end

    def parse_document(data)
      text = data.is_a?(String) ? data.dup : data.to_s.dup
      raise ParseError.new('CONFIG_JSON_TOO_LARGE', 'configuration exceeds the input limit') if text.bytesize > MAX_INPUT_BYTES

      text.force_encoding(Encoding::UTF_8)
      raise ParseError.new('CONFIG_JSON_INVALID_UTF8', 'input is not valid UTF-8') unless text.valid_encoding?

      case scan(text)
      when :duplicate
        raise ParseError.new('CONFIG_JSON_DUPLICATE_KEY', 'duplicate JSON object key')
      when :trailing
        raise ParseError.new('CONFIG_JSON_TRAILING', 'trailing data after the JSON object')
      end

      begin
        document = JSON.parse(text, allow_nan: false, max_nesting: MAX_DEPTH)
      rescue JSON::NestingError
        raise ParseError.new('CONFIG_JSON_TOO_DEEP', 'configuration exceeds the nesting limit')
      rescue JSON::ParserError
        raise ParseError.new('CONFIG_JSON_INVALID', 'configuration is not valid JSON')
      end
      unless document.is_a?(Hash)
        raise ParseError.new('CONFIG_JSON_NOT_OBJECT', 'configuration must be a JSON object')
      end
      document
    end

    def scan(text)
      stack = []
      index = 0
      finished = false
      while index < text.length
        character = text[index]
        if finished
          return :trailing unless character.match?(/\s/)

          index += 1
          next
        end
        if character == '"'
          start = index
          finish = index + 1
          while finish < text.length
            if text[finish] == '\\'
              finish += 2
              next
            end
            break if text[finish] == '"'

            finish += 1
          end
          return :ok if finish >= text.length

          raw = text[start..finish]
          decoded = begin
            JSON.parse(raw)
          rescue JSON::ParserError
            nil
          end
          return :ok if decoded.nil?

          index = finish + 1
          top = stack.last
          if top && top[:object] && top[:expect_key]
            lookahead = index
            lookahead += 1 while lookahead < text.length && text[lookahead].match?(/\s/)
            if text[lookahead] == ':'
              return :duplicate if top[:keys].include?(decoded)

              top[:keys] << decoded
              top[:expect_key] = false
            end
          end
          next
        end
        case character
        when '{'
          stack << { object: true, keys: [], expect_key: true }
        when '['
          stack << { object: false, keys: [], expect_key: false }
        when '}', ']'
          stack.pop
          finished = true if stack.empty?
        when ','
          top = stack.last
          top[:expect_key] = true if top && top[:object]
        end
        index += 1
      end
      :ok
    end

    def schema_diagnostics(document)
      out = []
      add = ->(path, message) { out << Diagnostic.new('schema', 'CONFIG_SCHEMA_INVALID', path, message) }
      unknown = lambda do |value, allowed, path|
        next unless value.is_a?(Hash)

        value.each_key do |key|
          add.call(path + [key], 'unknown field') unless allowed.include?(key)
        end
      end

      unknown.call(document, %w[apiVersion contractVersion agent extensions mcpServers], [])
      add.call([], 'null is not a supported value') if has_null?(document)
      add.call(['apiVersion'], 'unsupported apiVersion') unless document['apiVersion'] == API_VERSION
      unless document['contractVersion'].is_a?(String) && SEMVER.match?(document['contractVersion'])
        add.call(['contractVersion'], 'contractVersion must be a semantic version')
      end

      agent = document['agent']
      unless agent.is_a?(Hash)
        add.call(['agent'], 'agent is required')
        return out
      end
      unknown.call(agent, %w[model governance tools limits requirements], ['agent'])

      model = agent['model'].is_a?(Hash) ? agent['model'] : {}
      add.call(['agent', 'model'], 'model is required') unless agent['model'].is_a?(Hash)
      unknown.call(model, %w[adapter model baseUrl credentials timeoutMs], ['agent', 'model'])
      add.call(['agent', 'model', 'adapter'], 'adapter is required') unless non_empty_string?(model['adapter'])
      add.call(['agent', 'model', 'model'], 'model is required') unless non_empty_string?(model['model'])
      if model.key?('baseUrl')
        base = model['baseUrl']
        unless base.is_a?(String) && (base.start_with?('http://') || base.start_with?('https://'))
          add.call(['agent', 'model', 'baseUrl'], 'baseUrl must be an HTTP(S) URL')
        end
      end
      if model.key?('credentials')
        credentials = model['credentials']
        if !credentials.is_a?(Hash)
          add.call(['agent', 'model', 'credentials'], 'credentials must be an object')
        else
          unknown.call(credentials, %w[apiKeyEnv], ['agent', 'model', 'credentials'])
          unless credentials['apiKeyEnv'].is_a?(String) && ENV_NAME.match?(credentials['apiKeyEnv'])
            add.call(['agent', 'model', 'credentials', 'apiKeyEnv'],
                     'apiKeyEnv must be an environment variable name')
          end
        end
      end
      if model.key?('timeoutMs') && !portable_int?(model['timeoutMs'])
        add.call(['agent', 'model', 'timeoutMs'], 'timeoutMs is outside the portable range')
      end

      governance = agent['governance'].is_a?(Hash) ? agent['governance'] : {}
      add.call(['agent', 'governance'], 'governance is required') unless agent['governance'].is_a?(Hash)
      unknown.call(governance, %w[policy toolScope], ['agent', 'governance'])
      if governance.key?('policy')
        policy = governance['policy']
        if !policy.is_a?(Hash)
          add.call(['agent', 'governance', 'policy'], 'policy must be an object')
        else
          unknown.call(policy, %w[mode binding], ['agent', 'governance', 'policy'])
          case policy['mode']
          when 'required'
            unless non_empty_string?(policy['binding'])
              add.call(['agent', 'governance', 'policy', 'binding'], 'required policy needs a binding')
            end
          when 'none'
            if policy['binding'].is_a?(String) && !policy['binding'].empty?
              add.call(['agent', 'governance', 'policy', 'binding'], 'no-policy mode must not set a binding')
            end
          else
            add.call(['agent', 'governance', 'policy', 'mode'], 'unsupported policy mode')
          end
        end
      end
      scope = governance['toolScope'].is_a?(Hash) ? governance['toolScope'] : {}
      add.call(['agent', 'governance', 'toolScope'], 'toolScope is required') unless governance['toolScope'].is_a?(Hash)
      unknown.call(scope, %w[mode names], ['agent', 'governance', 'toolScope'])
      case scope['mode']
      when 'none', 'all-registered'
        if scope['names'].is_a?(Array) && !scope['names'].empty?
          add.call(['agent', 'governance', 'toolScope', 'names'], 'names are not valid for this scope mode')
        end
      when 'named'
        names = scope['names']
        unless names.is_a?(Array) && !names.empty? && names.all? { |name| non_empty_string?(name) }
          add.call(['agent', 'governance', 'toolScope', 'names'], 'named scope needs non-empty names')
        end
      else
        add.call(['agent', 'governance', 'toolScope', 'mode'], 'unsupported tool scope mode')
      end

      if agent.key?('tools')
        tools = agent['tools']
        if !tools.is_a?(Array)
          add.call(['agent', 'tools'], 'tools must be an array')
        else
          tools.each_with_index do |tool, index|
            unless tool.is_a?(Hash)
              add.call(['agent', 'tools', index.to_s], 'tool entry must be an object')
              next
            end
            unknown.call(tool, %w[name binding], ['agent', 'tools', index.to_s])
            add.call(['agent', 'tools', index.to_s, 'name'], 'tool name is required') unless non_empty_string?(tool['name'])
            add.call(['agent', 'tools', index.to_s, 'binding'], 'tool binding is required') unless non_empty_string?(tool['binding'])
          end
        end
      end
      if agent.key?('limits')
        limits = agent['limits']
        if !limits.is_a?(Hash)
          add.call(['agent', 'limits'], 'limits must be an object')
        else
          unknown.call(limits, %w[maxSteps], ['agent', 'limits'])
          if limits.key?('maxSteps') && !portable_int?(limits['maxSteps'])
            add.call(['agent', 'limits', 'maxSteps'], 'maxSteps is outside the portable range')
          end
        end
      end
      if agent.key?('requirements')
        requirements = agent['requirements']
        if !requirements.is_a?(Array)
          add.call(['agent', 'requirements'], 'requirements must be an array')
        else
          seen = {}
          requirements.each_with_index do |requirement, index|
            unless requirement.is_a?(String) && REQUIREMENT.match?(requirement)
              add.call(['agent', 'requirements', index.to_s], 'invalid capability identifier')
              next
            end
            if seen[requirement]
              add.call(['agent', 'requirements', index.to_s], 'duplicate capability identifier')
            end
            seen[requirement] = true
          end
        end
      end
      if document.key?('extensions')
        extensions = document['extensions']
        if !extensions.is_a?(Array)
          add.call(['extensions'], 'extensions must be an array')
        else
          extensions.each_with_index do |extension, index|
            unless extension.is_a?(Hash)
              add.call(['extensions', index.to_s], 'extension entry must be an object')
              next
            end
            unknown.call(extension, %w[id required config], ['extensions', index.to_s])
            unless extension['id'].is_a?(String) && EXTENSION_ID.match?(extension['id'])
              add.call(['extensions', index.to_s, 'id'], 'extension id must be a versioned stable identifier')
            end
            if extension.key?('required') && ![true, false].include?(extension['required'])
              add.call(['extensions', index.to_s, 'required'], 'required must be a boolean')
            end
            if extension.key?('config') && !extension['config'].is_a?(Hash)
              add.call(['extensions', index.to_s, 'config'], 'extension config must be a JSON object')
            end
          end
        end
      end
      if document.key?('mcpServers')
        servers = document['mcpServers']
        if !servers.is_a?(Array)
          add.call(['mcpServers'], 'mcpServers must be an array')
        else
          allowed_capabilities = %w[tools.list tools.call tools.read]
          servers.each_with_index do |server, index|
            unless server.is_a?(Hash)
              add.call(['mcpServers', index.to_s], 'MCP server entry must be an object')
              next
            end
            unknown.call(server, %w[id transport required capabilities binding], ['mcpServers', index.to_s])
            unless server['id'].is_a?(String) && MCP_SERVER_ID.match?(server['id'])
              add.call(['mcpServers', index.to_s, 'id'],
                       'MCP server id must be a versioned stable identifier')
            end
            unless server['transport'] == 'host-bound'
              add.call(['mcpServers', index.to_s, 'transport'],
                       'only host-bound MCP transport is supported')
            end
            if server.key?('required') && ![true, false].include?(server['required'])
              add.call(['mcpServers', index.to_s, 'required'], 'required must be a boolean')
            end
            unless non_empty_string?(server['binding'])
              add.call(['mcpServers', index.to_s, 'binding'], 'MCP server binding is required')
            end
            next unless server.key?('capabilities')

            capabilities = server['capabilities']
            if !capabilities.is_a?(Array)
              add.call(['mcpServers', index.to_s, 'capabilities'], 'capabilities must be an array')
            else
              seen_caps = {}
              capabilities.each_with_index do |capability, cap_index|
                if !allowed_capabilities.include?(capability)
                  add.call(['mcpServers', index.to_s, 'capabilities', cap_index.to_s],
                           'unsupported MCP capability')
                elsif seen_caps[capability]
                  add.call(['mcpServers', index.to_s, 'capabilities', cap_index.to_s],
                           'duplicate MCP capability')
                end
                seen_caps[capability] = true if capability.is_a?(String)
              end
            end
          end
        end
      end
      out
    end

    def semantic_diagnostics(document, allow_no_policy)
      out = []
      add = ->(code, path, message) { out << semantic(code, path, message) }
      agent = document['agent'].is_a?(Hash) ? document['agent'] : {}
      governance = agent['governance'].is_a?(Hash) ? agent['governance'] : {}
      policy = governance['policy']
      if policy.nil?
        add.call('CONFIG_POLICY_REQUIRED', ['agent', 'governance', 'policy'],
                 'policy must be explicitly configured or explicitly opted out')
      elsif policy.is_a?(Hash)
        if policy['mode'] == 'none' && !allow_no_policy
          add.call('CONFIG_POLICY_NOT_PERMITTED', ['agent', 'governance', 'policy', 'mode'],
                   'no-policy mode requires a trusted host opt-in')
        end
        binding = policy['binding']
        if binding.is_a?(String) && !binding.empty? && !binding_safe?(binding)
          add.call('CONFIG_BINDING_INVALID', ['agent', 'governance', 'policy', 'binding'],
                   'binding must be a stable identifier, not a URL or path')
        end
      end

      declared = {}
      duplicates = {}
      Array(agent['tools']).each_with_index do |tool, index|
        next unless tool.is_a?(Hash)

        name = tool['name']
        if name.is_a?(String)
          if declared[name]
            duplicates[name] = true
          else
            declared[name] = true
          end
        end
        binding = tool['binding']
        if binding.is_a?(String) && !binding.empty? && !binding_safe?(binding)
          add.call('CONFIG_BINDING_INVALID', ['agent', 'tools', index.to_s, 'binding'],
                   'binding must be a stable identifier, not a URL or path')
        end
      end
      duplicates.keys.sort.each do |_name|
        add.call('CONFIG_DUPLICATE_TOOL', ['agent', 'tools'], 'duplicate tool name')
      end

      scope = governance['toolScope']
      if scope.is_a?(Hash) && scope['mode'] == 'named' && scope['names'].is_a?(Array)
        scope['names'].each_with_index do |name, index|
          next unless name.is_a?(String) && !declared[name]

          add.call('CONFIG_SCOPE_UNKNOWN_TOOL',
                   ['agent', 'governance', 'toolScope', 'names', index.to_s],
                   'named scope references an undeclared tool')
        end
      end

      declared_extensions = {}
      duplicate_extension = false
      Array(document['extensions']).each do |extension|
        next unless extension.is_a?(Hash) && extension['id'].is_a?(String)

        if declared_extensions[extension['id']]
          duplicate_extension = true
        else
          declared_extensions[extension['id']] = true
        end
      end
      if duplicate_extension
        add.call('CONFIG_DUPLICATE_EXTENSION', ['extensions'], 'duplicate extension id')
      end
      declared_servers = {}
      duplicate_server = false
      Array(document['mcpServers']).each_with_index do |server, index|
        next unless server.is_a?(Hash)

        if server['id'].is_a?(String)
          if declared_servers[server['id']]
            duplicate_server = true
          else
            declared_servers[server['id']] = true
          end
        end
        binding = server['binding']
        if binding.is_a?(String) && !binding.empty? && !binding_safe?(binding)
          add.call('CONFIG_BINDING_INVALID', ['mcpServers', index.to_s, 'binding'],
                   'binding must be a stable identifier, not a URL or path')
        end
      end
      if duplicate_server
        add.call('CONFIG_DUPLICATE_MCP_SERVER', ['mcpServers'], 'duplicate MCP server id')
      end
      out
    end

    def semantic(code, path, message)
      Diagnostic.new('semantics', code, path, message)
    end

    def binding_diagnostic(code, path, message)
      Diagnostic.new('binding', code, path, message)
    end

    def non_empty_string?(value)
      value.is_a?(String) && !value.empty?
    end

    def portable_int?(value)
      value.is_a?(Integer) && value >= 1 && value <= MAX_PORTABLE_INT
    end

    def binding_safe?(value)
      !value.empty? &&
        !value.start_with?('.') &&
        !value.include?('://') &&
        !value.include?('/') &&
        !value.include?('\\') &&
        !value.include?(' ') &&
        !value.include?("\t") &&
        !value.include?("\n")
    end

    def has_null?(value)
      case value
      when nil
        true
      when Hash
        value.any? { |_key, item| has_null?(item) }
      when Array
        value.any? { |item| has_null?(item) }
      else
        false
      end
    end
  end
end
