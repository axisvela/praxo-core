require 'uri'

module Praxo
  module Contract04
    Diagnostic = Struct.new(:stage, :code, :path, :message) do
      def as_dict
        { 'stage' => stage, 'code' => code, 'path' => path.dup, 'message' => message }
      end

      def to_h
        as_dict
      end
    end

    module ConfigSchema
      MAX_PORTABLE_INT = 2_147_483_647
      STAGE_ORDER = { 'parse' => 0, 'schema' => 1, 'semantics' => 2, 'binding' => 3 }.freeze

      API_VERSION = 'praxo.config/v1'
      SEMVER = /\A[0-9]+\.[0-9]+\.[0-9]+\z/
      MCP_ID = /\A[a-z][a-z0-9-]*(\.[a-z0-9][a-z0-9-]*)*\.v[0-9]+\z/
      EXTENSION_ID = /\A[a-z][a-z0-9-]*(\.[a-z0-9][a-z0-9-]*)+\.v[0-9]+\z/
      ENV_NAME = /\A[A-Za-z_][A-Za-z0-9_]*\z/
      REQUIREMENT = /\A[a-z0-9][a-z0-9.-]*\z/

      module_function

      def schema_diagnostics(document)
        out = []
        add = ->(path, message) { out << Diagnostic.new('schema', 'CONFIG_SCHEMA_INVALID', path, message) }
        unless document.is_a?(Hash)
          add.call([], 'root must be an object')
          return out
        end

        check_root(document, add)
        check_agent(document['agent'], add) if document.key?('agent')
        check_extensions(document, add) if document.key?('extensions')
        check_mcp_servers(document, add) if document.key?('mcpServers')
        out
      end

      def check_root(document, add)
        check_keys(document, %w[apiVersion contractVersion agent extensions mcpServers],
                   %w[apiVersion contractVersion agent], [], add)
        add.call(['apiVersion'], 'unsupported apiVersion') unless document['apiVersion'] == API_VERSION
        unless document['contractVersion'].is_a?(String) && SEMVER.match?(document['contractVersion'])
          add.call(['contractVersion'], 'contractVersion must be semantic version string')
        end
      end

      def check_agent(agent, add)
        unless agent.is_a?(Hash)
          add.call(['agent'], 'agent must be an object')
          return
        end

        check_keys(agent, %w[model governance tools limits requirements], %w[model governance], ['agent'], add)
        check_model(agent['model'], add) if agent.key?('model')
        check_governance(agent['governance'], add) if agent.key?('governance')
        check_tools(agent, add) if agent.key?('tools')
        check_limits(agent, add) if agent.key?('limits')
        check_requirements(agent, add) if agent.key?('requirements')
      end

      def check_model(model, add)
        path = ['agent', 'model']
        unless model.is_a?(Hash)
          add.call(path, 'model must be an object')
          return
        end

        check_keys(model, %w[adapter model baseUrl credentials timeoutMs], %w[adapter model], path, add)
        %w[adapter model].each do |field|
          value = model[field]
          add.call(path + [field], "#{field} must be a non-empty string") unless non_empty_string?(value)
        end
        if model.key?('baseUrl')
          base = model['baseUrl']
          add.call(path + ['baseUrl'], 'baseUrl must be an http(s) uri') unless valid_base_url?(base)
        end
        if model.key?('credentials')
          check_credentials(model['credentials'], path + ['credentials'], add)
        end
        if model.key?('timeoutMs')
          add.call(path + ['timeoutMs'], 'timeoutMs outside range') unless portable_int?(model['timeoutMs'], min: 1)
        end
      end

      def check_credentials(credentials, path, add)
        unless credentials.is_a?(Hash)
          add.call(path, 'credentials must be an object')
          return
        end

        check_keys(credentials, %w[apiKeyEnv], %w[apiKeyEnv], path, add)
        key = credentials['apiKeyEnv']
        unless key.is_a?(String) && ENV_NAME.match?(key)
          add.call(path + ['apiKeyEnv'], 'apiKeyEnv must be an environment variable name')
        end
      end

      def check_governance(governance, add)
        path = ['agent', 'governance']
        unless governance.is_a?(Hash)
          add.call(path, 'governance must be an object')
          return
        end

        check_keys(governance, %w[policy toolScope], %w[toolScope], path, add)
        check_policy(governance['policy'], path + ['policy'], add) if governance.key?('policy')
        check_tool_scope(governance['toolScope'], path + ['toolScope'], add) if governance.key?('toolScope')
      end

      def check_policy(policy, path, add)
        unless policy.is_a?(Hash)
          add.call(path, 'policy must be an object')
          return
        end

        check_keys(policy, %w[mode binding], %w[mode], path, add)
        add.call(path + ['mode'], 'unsupported policy mode') unless %w[required none].include?(policy['mode']) && policy['mode'].is_a?(String)
        if policy.key?('binding') && !non_empty_string?(policy['binding'])
          add.call(path + ['binding'], 'binding must be a non-empty string')
        end
        if policy['mode'] == 'required'
          add.call(path + ['binding'], 'required policy needs a binding') unless policy.key?('binding')
        elsif policy.key?('binding')
          add.call(path + ['binding'], 'binding is not permitted for this policy mode')
        end
      end

      def check_tool_scope(scope, path, add)
        unless scope.is_a?(Hash)
          add.call(path, 'toolScope must be an object')
          return
        end

        check_keys(scope, %w[mode names], %w[mode], path, add)
        mode = scope['mode']
        unless mode.is_a?(String) && %w[none named all-registered].include?(mode)
          add.call(path + ['mode'], 'unsupported tool scope mode')
        end
        if scope.key?('names')
          names = scope['names']
          unless names.is_a?(Array) && !names.empty? && unique_items?(names) && names.all? { |name| non_empty_string?(name) }
            add.call(path + ['names'], 'names must be a non-empty unique array of strings')
          end
        end
        if mode == 'named'
          add.call(path + ['names'], 'named scope requires names') unless scope.key?('names')
        elsif scope.key?('names')
          add.call(path + ['names'], 'names are not permitted for this scope mode')
        end
      end

      def check_tools(agent, add)
        tools = agent['tools']
        path = ['agent', 'tools']
        unless tools.is_a?(Array)
          add.call(path, 'tools must be an array')
          return
        end

        tools.each_with_index do |tool, index|
          entry_path = path + [index]
          unless tool.is_a?(Hash)
            add.call(entry_path, 'tool entry must be an object')
            next
          end
          check_keys(tool, %w[name binding], %w[name binding], entry_path, add)
          %w[name binding].each do |field|
            add.call(entry_path + [field], "#{field} must be a non-empty string") unless non_empty_string?(tool[field])
          end
        end
      end

      def check_limits(agent, add)
        limits = agent['limits']
        path = ['agent', 'limits']
        unless limits.is_a?(Hash)
          add.call(path, 'limits must be an object')
          return
        end

        check_keys(limits, %w[maxSteps], [], path, add)
        if limits.key?('maxSteps') && !portable_int?(limits['maxSteps'], min: 1)
          add.call(path + ['maxSteps'], 'maxSteps outside range')
        end
      end

      def check_requirements(agent, add)
        requirements = agent['requirements']
        path = ['agent', 'requirements']
        unless requirements.is_a?(Array)
          add.call(path, 'requirements must be an array')
          return
        end

        add.call(path, 'requirements must be unique') unless unique_items?(requirements)
        requirements.each_with_index do |requirement, index|
          unless requirement.is_a?(String) && REQUIREMENT.match?(requirement)
            add.call(path + [index], 'invalid capability identifier')
          end
        end
      end

      def check_extensions(document, add)
        extensions = document['extensions']
        path = ['extensions']
        unless extensions.is_a?(Array)
          add.call(path, 'extensions must be an array')
          return
        end

        extensions.each_with_index do |extension, index|
          entry_path = path + [index]
          unless extension.is_a?(Hash)
            add.call(entry_path, 'extension must be an object')
            next
          end
          check_keys(extension, %w[id required config], %w[id], entry_path, add)
          id = extension['id']
          add.call(entry_path + ['id'], 'invalid extension id') unless id.is_a?(String) && EXTENSION_ID.match?(id)
          if extension.key?('required') && extension['required'] != true && extension['required'] != false
            add.call(entry_path + ['required'], 'required must be a boolean')
          end
          if extension.key?('config') && !extension['config'].is_a?(Hash)
            add.call(entry_path + ['config'], 'extension config must be an object')
          end
        end
      end

      def check_mcp_servers(document, add)
        servers = document['mcpServers']
        path = ['mcpServers']
        unless servers.is_a?(Array)
          add.call(path, 'mcpServers must be an array')
          return
        end

        allowed_caps = %w[tools.list tools.call tools.read]
        servers.each_with_index do |server, index|
          entry_path = path + [index]
          unless server.is_a?(Hash)
            add.call(entry_path, 'MCP server must be an object')
            next
          end
          check_keys(server, %w[id transport required capabilities binding], %w[id transport binding], entry_path, add)
          id = server['id']
          add.call(entry_path + ['id'], 'invalid MCP server id') unless id.is_a?(String) && MCP_ID.match?(id)
          add.call(entry_path + ['transport'], 'transport must be host-bound') unless server['transport'] == 'host-bound'
          if server.key?('required') && server['required'] != true && server['required'] != false
            add.call(entry_path + ['required'], 'required must be a boolean')
          end
          add.call(entry_path + ['binding'], 'binding must be a non-empty string') unless non_empty_string?(server['binding'])
          next unless server.key?('capabilities')

          caps = server['capabilities']
          unless caps.is_a?(Array) && unique_items?(caps) && caps.all? { |cap| cap.is_a?(String) && allowed_caps.include?(cap) }
            add.call(entry_path + ['capabilities'], 'unsupported or duplicate MCP capability')
          end
        end
      end

      def check_keys(object, allowed, required, path, add)
        required.each do |key|
          add.call(path + [key], 'required field is missing') unless object.key?(key)
        end
        object.each_key do |key|
          add.call(path + [key], 'unknown field') unless allowed.include?(key)
        end
      end

      def non_empty_string?(value)
        value.is_a?(String) && !value.empty?
      end

      def portable_int?(value, min: 0)
        value.is_a?(Integer) && value >= min && value <= MAX_PORTABLE_INT
      end

      def unique_items?(array)
        seen = {}
        array.each do |item|
          key = [item.class.name, item]
          return false if seen.key?(key)

          seen[key] = true
        end
        true
      end

      def valid_base_url?(value)
        return false unless value.is_a?(String) && (value.start_with?('http://') || value.start_with?('https://'))
        return false if value.match?(/[\s\x00-\x1f]/)

        uri = URI.parse(value)
        !uri.host.to_s.empty?
      rescue URI::InvalidURIError
        false
      end
    end
  end
end
