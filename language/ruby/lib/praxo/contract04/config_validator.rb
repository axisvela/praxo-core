require_relative 'strict_json'
require_relative 'config_schema'

module Praxo
  module Contract04
    module ConfigValidator
      STAGE_ORDER = ConfigSchema::STAGE_ORDER
      MAX_INPUT_BYTES = StrictJson::MAX_BYTES
      MAX_PORTABLE_INT = ConfigSchema::MAX_PORTABLE_INT

      module_function

      def load_document(path)
        StrictJson.load_document_file(path)
      end

      def parse_bytes(bytes)
        StrictJson.load_document_bytes(bytes)
      end

      def validate_file(path, host_allow_no_policy: false)
        document = load_document(path)
        validate(document, host_allow_no_policy: host_allow_no_policy)
      rescue StrictJson::ParseError => error
        [Diagnostic.new('parse', error.code, [], error.message)]
      end

      def validate_bytes(bytes, host_allow_no_policy: false)
        document = parse_bytes(bytes)
        validate(document, host_allow_no_policy: host_allow_no_policy)
      rescue StrictJson::ParseError => error
        [Diagnostic.new('parse', error.code, [], error.message)]
      end

      def validate(document, host_allow_no_policy: false)
        diagnostics = ConfigSchema.schema_diagnostics(document) +
                      semantic_diagnostics(document, host_allow_no_policy)
        sort_diagnostics(diagnostics)
      end

      def sort_diagnostics(diagnostics)
        diagnostics.sort_by do |item|
          [STAGE_ORDER.fetch(item.stage, 9), item.path.map { |part| [part.class.name, part.to_s] }, item.code]
        end
      end

      def mapping(value)
        value.is_a?(Hash) ? value : {}
      end

      def sequence(value)
        value.is_a?(Array) ? value : []
      end

      def binding_is_safe?(value)
        return false unless value.is_a?(String) && !value.empty? && !value.start_with?('.')

        !['://', '/', '\\', ' ', "\t", "\n"].any? { |token| value.include?(token) }
      end

      def semantic_diagnostics(document, host_allow_no_policy)
        document = mapping(document)
        diagnostics = []
        add = lambda do |code, path, message|
          diagnostics << Diagnostic.new('semantics', code, path, message)
        end

        agent = mapping(document['agent'])
        governance = mapping(agent['governance'])
        if governance['policy'].nil?
          add.call('CONFIG_POLICY_REQUIRED', ['agent', 'governance', 'policy'],
                   'policy must be explicitly configured or explicitly opted out')
        end
        policy = mapping(governance['policy'])
        if policy['mode'] == 'none' && !host_allow_no_policy
          add.call('CONFIG_POLICY_NOT_PERMITTED', ['agent', 'governance', 'policy', 'mode'],
                   'no-policy mode requires a trusted host opt-in')
        end
        policy_binding = policy['binding']
        if policy_binding.is_a?(String) && !binding_is_safe?(policy_binding)
          add.call('CONFIG_BINDING_INVALID', ['agent', 'governance', 'policy', 'binding'],
                   'binding must be a stable identifier, not a URL or path')
        end

        declarations = {}
        duplicate_names = {}
        sequence(agent['tools']).each_with_index do |tool, index|
          entry = mapping(tool)
          name = entry['name']
          if name.is_a?(String)
            declarations.key?(name) ? duplicate_names[name] = true : declarations[name] = index
          end
          binding = entry['binding']
          if binding.is_a?(String) && !binding_is_safe?(binding)
            add.call('CONFIG_BINDING_INVALID', ['agent', 'tools', index, 'binding'],
                     'binding must be a stable identifier, not a URL or path')
          end
        end
        duplicate_names.keys.sort.each do |name|
          add.call('CONFIG_DUPLICATE_TOOL', ['agent', 'tools'], "duplicate tool name #{name.inspect}")
        end

        scope = mapping(governance['toolScope'])
        if scope['mode'] == 'named'
          sequence(scope['names']).each_with_index do |name, index|
            if name.is_a?(String) && !declarations.key?(name)
              add.call('CONFIG_SCOPE_UNKNOWN_TOOL', ['agent', 'governance', 'toolScope', 'names', index],
                       "named scope references undeclared tool #{name.inspect}")
            end
          end
        end

        declared_extensions = {}
        duplicate_extensions = {}
        sequence(document['extensions']).each do |entry|
          id = mapping(entry)['id']
          next unless id.is_a?(String)

          declared_extensions.key?(id) ? duplicate_extensions[id] = true : declared_extensions[id] = true
        end
        if duplicate_extensions.any?
          add.call('CONFIG_DUPLICATE_EXTENSION', ['extensions'], 'duplicate extension id')
        end

        declared_servers = {}
        duplicate_servers = {}
        sequence(document['mcpServers']).each_with_index do |entry, index|
          server = mapping(entry)
          id = server['id']
          if id.is_a?(String)
            declared_servers.key?(id) ? duplicate_servers[id] = true : declared_servers[id] = true
          end
          binding = server['binding']
          if binding.is_a?(String) && !binding.empty? && !binding_is_safe?(binding)
            add.call('CONFIG_BINDING_INVALID', ['mcpServers', index, 'binding'],
                     'binding must be a stable identifier, not a URL or path')
          end
        end
        if duplicate_servers.any?
          add.call('CONFIG_DUPLICATE_MCP_SERVER', ['mcpServers'], 'duplicate MCP server id')
        end
        diagnostics
      end
    end
  end
end
