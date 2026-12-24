require 'digest'
require_relative '../candidate'
require_relative 'strict_json'
require_relative 'config_schema'
require_relative 'config_validator'
require_relative 'lifecycle'
require_relative 'config_types'
require_relative 'config_extensions'

module Praxo
  module Contract04
    module ConfigLoader
      CONTRACT_UNSUPPORTED_MESSAGE = 'execution contract is not supported by this implementation'.freeze
      REJECTION_MESSAGE = 'candidate preparation rejected the definition or host binding'.freeze

      module_function

      def validate(data, host_allow_no_policy: false)
        return [Diagnostic.new('parse', 'CONFIG_JSON_INVALID', [], 'configuration must be bytes or string')] unless data.is_a?(String)

        ConfigValidator.validate_bytes(data, host_allow_no_policy: host_allow_no_policy)
      end

      def validate_file(path, host_allow_no_policy: false)
        ConfigValidator.validate_file(path, host_allow_no_policy: host_allow_no_policy)
      end

      def refusal(code, path = [], stage = 'binding')
        ConfigError.new([Diagnostic.new(stage, code, Array(path), REJECTION_MESSAGE)])
      end

      def cancelled?(token)
        return false if token.nil?
        return token.cancelled? if token.respond_to?(:cancelled?)
        return token.call if token.respond_to?(:call)

        token == true
      end

      def positive_bound?(value)
        return false unless value.is_a?(Integer) || value.is_a?(Float)
        return value.positive? if value.is_a?(Integer)

        value.positive? && value.finite?
      end

      def load(data, bindings = nil, mcp_planner: nil, allow_no_policy: false, max_steps_ceiling: nil,
               open_timeout: 5.0, cleanup_timeout: 1.0, cancel: nil, **kw)
        bindings ||= kw[:bindings]
        if bindings.is_a?(CandidateBindings)
          mcp_planner ||= bindings.mcp_planner
          base = bindings.base
        else
          base = bindings
        end

        unless positive_bound?(open_timeout) && positive_bound?(cleanup_timeout)
          raise refusal('CONFIG_BINDING_UNRESOLVED')
        end
        unless data.is_a?(String)
          raise ConfigError.new([Diagnostic.new('parse', 'CONFIG_JSON_INVALID', [], 'configuration input must be bytes or string')])
        end

        raw = data.dup.force_encoding(Encoding::BINARY)
        if raw.bytesize > StrictJson::MAX_BYTES
          raise ConfigError.new([Diagnostic.new('parse', 'CONFIG_JSON_TOO_LARGE', [], 'configuration exceeds the input limit')])
        end
        begin
          document = ConfigValidator.parse_bytes(raw)
        rescue StrictJson::ParseError => error
          raise ConfigError.new([Diagnostic.new('parse', error.code, [], error.message)])
        end
        diagnostics = ConfigValidator.validate(document, host_allow_no_policy: allow_no_policy)
        raise ConfigError.new(diagnostics) unless diagnostics.empty?

        if document['contractVersion'] != SUPPORTED_CONTRACT
          raise ConfigError.new([
            Diagnostic.new('semantics', 'CONFIG_CONTRACT_UNSUPPORTED', ['contractVersion'], CONTRACT_UNSUPPORTED_MESSAGE)
          ])
        end

        revision = Digest::SHA256.hexdigest(raw)
        lifetime = ResourceLifetime.new(cleanup_timeout: cleanup_timeout)
        report = CandidateReport.new(revision: revision, lifetime: lifetime)
        begin
          raise refusal('CONFIG_BINDING_UNRESOLVED') if cancelled?(cancel)

          agent_spec = document['agent']
          limit = ConfigValidator.mapping(agent_spec['limits'])['maxSteps'] || 8
          if !max_steps_ceiling.nil?
            unless max_steps_ceiling.is_a?(Integer) && max_steps_ceiling.between?(1, ConfigSchema::MAX_PORTABLE_INT)
              raise refusal('CONFIG_HOST_LIMIT_INVALID', ['agent', 'limits', 'maxSteps'], 'semantics')
            end
            if limit > max_steps_ceiling
              raise refusal('CONFIG_LIMIT_EXCEEDS_CEILING', ['agent', 'limits', 'maxSteps'], 'semantics')
            end
          end

          mcp_plans = preflight_mcp(document, base, mcp_planner, report)
          preflight_capabilities(agent_spec, base)
          installer, extension_plans = ConfigExtensions.preflight(document, base, report)
          created = preflight_agent(agent_spec, base, limit, report)
          open_transports(mcp_plans, lifetime, open_timeout, cancel)
          ConfigExtensions.install(installer, extension_plans, lifetime, report, open_timeout, cancel: cancel)
          [created, report]
        rescue ConfigError => error
          cleanup = lifetime.release
          raise CandidateError.new(error.diagnostics + cleanup, report, cleanup)
        rescue StandardError
          cleanup = lifetime.release
          primary = refusal('CONFIG_ASSEMBLY_FAILED', ['agent']).diagnostics
          raise CandidateError.new(primary + cleanup, report, cleanup)
        end
      end

      def preflight_mcp(document, base, mcp_planner, report)
        servers = ConfigValidator.sequence(document['mcpServers'])
        plans = []
        servers.each_with_index do |server, index|
          path = ['mcpServers', index]
          absent = false
          plan = nil
          begin
            if mcp_planner
              plan = mcp_planner.call(server['id'], server['binding'])
            elsif base.respond_to?(:mcp_servers) && base.mcp_servers.respond_to?(:key?)
              table = base.mcp_servers
              if table.key?(server['binding'])
                instance = table[server['binding']]
                plan = instance.is_a?(MCPPlan) ? instance : MCPPlan.new(instance, nil)
              else
                absent = true
              end
            elsif base.respond_to?(:mcp_server)
              instance = base.mcp_server(server['binding'])
              if instance.nil?
                absent = true
              else
                plan = instance.is_a?(MCPPlan) ? instance : MCPPlan.new(instance, nil)
              end
            else
              absent = true
            end
          rescue MCPBindingAbsent
            absent = true
            plan = nil
          rescue StandardError
            raise refusal('CONFIG_BINDING_UNRESOLVED', path)
          end

          if absent
            required = server.key?('required') ? server['required'] : true
            raise refusal('CONFIG_BINDING_UNRESOLVED', path) if required

            report.skipped_mcp_servers << server['id']
            next
          end

          unless plan && plan.respond_to?(:binding) && plan.respond_to?(:open)
            raise refusal('CONFIG_BINDING_UNRESOLVED', path)
          end
          instance = plan.binding
          unless instance && instance.respond_to?(:id) && instance.respond_to?(:binding) && instance.respond_to?(:capabilities)
            raise refusal('CONFIG_BINDING_UNRESOLVED', path)
          end
          unless instance.id == server['id'] && instance.binding == server['binding']
            raise refusal('CONFIG_BINDING_UNRESOLVED', path)
          end
          requested_caps = Array(server['capabilities'])
          offered_caps = Array(instance.capabilities)
          unless (requested_caps - offered_caps).empty?
            raise refusal('CONFIG_BINDING_UNRESOLVED', path + ['capabilities'])
          end
          open_fn = plan.open
          raise refusal('CONFIG_BINDING_UNRESOLVED', path) if open_fn && !open_fn.respond_to?(:call)

          plans << [path, open_fn]
          report.mcp_servers << server['id']
        end
        plans
      end

      def lookup_mcp_instance(base, binding_key)
        return base.mcp_server(binding_key) if base.respond_to?(:mcp_server)
        return base.mcp_servers[binding_key] if base.respond_to?(:mcp_servers) && base.mcp_servers.respond_to?(:[])

        nil
      end

      def preflight_capabilities(agent_spec, base)
        requirements = Array(agent_spec['requirements'])
        return if requirements.empty?

        supported = requirements.all? do |requirement|
          if base.respond_to?(:supports_capability?)
            base.supports_capability?(requirement)
          elsif base.respond_to?(:capabilities)
            Array(base.capabilities).include?(requirement)
          else
            false
          end
        end
        raise refusal('CONFIG_CAPABILITY_UNSUPPORTED', ['agent', 'requirements'], 'semantics') unless supported
      end

      def preflight_agent(agent_spec, base, limit, report)
        model_spec = agent_spec['model']
        hints = ModelHints.new(model_spec['baseUrl'],
                               ConfigValidator.mapping(model_spec['credentials'])['apiKeyEnv'],
                               model_spec['timeoutMs'])
        model = begin
          if base.respond_to?(:model_with_hints)
            base.model_with_hints(model_spec['adapter'], model_spec['model'], hints)
          else
            base.model(model_spec['adapter'], model_spec['model'])
          end
        rescue StandardError
          nil
        end
        raise refusal('CONFIG_BINDING_UNRESOLVED', ['agent', 'model']) unless model && model.respond_to?(:generate)

        registry = Praxo::Agent::ToolRegistry.new
        declared_names = []
        Array(agent_spec['tools']).each do |item|
          tool = begin
            base.tool(item['name'], item['binding'])
          rescue StandardError
            nil
          end
          unless tool && tool.respond_to?(:invoke) && tool.respond_to?(:name) && tool.name == item['name']
            raise refusal('CONFIG_BINDING_UNRESOLVED', ['agent', 'tools'])
          end
          registry.register(tool)
          declared_names << item['name']
        end

        policy_spec = agent_spec['governance']['policy']
        mode = policy_spec['mode']
        policy_callable = nil
        if mode == 'required'
          raw_policy = begin
            base.respond_to?(:policy) ? base.policy(policy_spec['binding']) : nil
          rescue StandardError
            nil
          end
          policy_callable = wrap_policy(raw_policy)
          raise refusal('CONFIG_BINDING_UNRESOLVED', ['agent', 'governance', 'policy']) unless policy_callable
        end

        scope_spec = agent_spec['governance']['toolScope']
        scope_names = case scope_spec['mode']
                      when 'named' then Array(scope_spec['names']).dup
                      when 'all-registered' then declared_names.uniq
                      else []
                      end
        options = Praxo::Candidate::Options.new(model)
        options.tools = registry
        options.policy = policy_callable
        options.allow_no_policy = (mode == 'none')
        options.allowed_tools = scope_names.map(&:dup).freeze
        options.allow_all_tools = false
        options.max_steps = limit
        runner = begin
          Praxo::Candidate::Runner.new(options)
        rescue StandardError
          nil
        end
        raise refusal('CONFIG_ASSEMBLY_FAILED', ['agent']) unless runner

        AssembledAgent.new(runner, report)
      end

      def wrap_policy(raw_policy)
        return nil if raw_policy.nil?
        return ->(action) { normalize_decision(raw_policy.call(action)) } if raw_policy.respond_to?(:call)
        return ->(action) { normalize_decision(raw_policy.authorize(action)) } if raw_policy.respond_to?(:authorize)

        nil
      end

      def normalize_decision(decision)
        if decision.respond_to?(:allowed)
          Praxo::Models.decision(allowed: decision.allowed == true, reason: decision.respond_to?(:reason) ? decision.reason.to_s : '')
        elsif decision.is_a?(Hash)
          Praxo::Models.decision(allowed: (decision['allowed'] || decision[:allowed]) == true,
                                 reason: (decision['reason'] || decision[:reason]).to_s)
        else
          Praxo::Models.decision(allowed: false, reason: 'invalid policy decision')
        end
      end

      def open_transports(mcp_plans, lifetime, open_timeout, cancel)
        mcp_plans.each do |path, open_fn|
          next unless open_fn

          raise refusal('CONFIG_BINDING_UNRESOLVED', path) if cancelled?(cancel)
          lease = Lease.new(open_fn, nil)
          lifetime.own(path) { lease.release }
          ok = lease.wait_open(open_timeout) && lease.resource.respond_to?(:close)
          raise refusal('CONFIG_BINDING_UNRESOLVED', path) unless ok && !cancelled?(cancel)
        end
      end
    end
  end
end
