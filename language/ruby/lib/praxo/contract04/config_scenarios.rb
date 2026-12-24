require 'json'
require_relative '../experimental/portable_config'
require_relative 'config_assembly'

module Praxo
  module Contract04
    module ConfigScenarios
      DECISIONS = {
        'CONFIG_CONTRACT_UNSUPPORTED' => 'contract-denied',
        'CONFIG_CAPABILITY_UNSUPPORTED' => 'capability-denied',
        'CONFIG_BINDING_UNRESOLVED' => 'binding-denied',
        'CONFIG_SCHEMA_INVALID' => 'schema-denied'
      }.freeze

      ScenarioResult = Struct.new(:id, :result, :created, :report, :stats, :error, keyword_init: true) do
        def accepted?
          result['decision'] == 'accepted'
        end

        def run(session_id = id)
          raise ArgumentError, 'scenario was not accepted' unless accepted? && created

          created.run(session_id, 'run')
        end
      end

      module_function

      def evaluate(fixture, case_spec)
        document = JSON.parse(JSON.generate(fixture['document']))
        server = document['mcpServers'][0]
        server['required'] = case_spec['required'] if case_spec.key?('required')
        server['command'] = case_spec['inlineCommand'] if case_spec.key?('inlineCommand')

        stats = { 'factories' => 0, 'model_calls' => 0 }
        model = Object.new
        model.define_singleton_method(:generate) do |_request|
          stats['model_calls'] += 1
          Praxo::Models.response(message: Praxo::Models.message_assistant('configured'))
        end
        model_factory = lambda do |_adapter, _name|
          stats['factories'] += 1
          model
        end
        policy_hook = ->(_action) { Praxo::Models.decision(allowed: true) }
        capabilities = case_spec.key?('hostCapabilities') ? case_spec['hostCapabilities'] : ['final-tool-reauthorization']
        binding_doc = fixture['binding']
        instance = MCPServerBinding.new(binding_doc['id'], binding_doc['binding'], Array(binding_doc['capabilities']))
        legacy_servers = {}
        planner = build_planner(case_spec['bindings'], instance, server, legacy_servers)

        base = Bindings.new(
          model: model_factory,
          policy: ->(_binding) { policy_hook },
          capabilities: capabilities,
          mcp_servers: legacy_servers
        )
        raw = JSON.generate(document)
        installed = case_spec.fetch('installedContract', SUPPORTED_CONTRACT)
        created = nil
        report = nil
        error = nil
        begin
          if installed == LEGACY_CONTRACT
            options, report = Praxo::PortableConfig.load(raw, base, allow_no_policy: false)
            created = LegacyAgent.new(options, report)
          elsif installed == SUPPORTED_CONTRACT
            created, report = ConfigLoader.load(raw, CandidateBindings.new(base, planner), allow_no_policy: false)
          else
            raise ArgumentError, "unhandled installedContract #{installed.inspect}"
          end
        rescue ConfigError, Praxo::PortableConfig::ConfigError => caught
          error = caught
        end

        result = { 'decision' => 'accepted', 'skipped' => report ? report.skipped_mcp_servers.dup : [] }
        if error
          code = error.diagnostics.first&.code
          decision = DECISIONS[code]
          raise ArgumentError, "unhandled refusal code #{code.inspect}" unless decision

          result = { 'decision' => decision, 'skipped' => [] }
        end
        ScenarioResult.new(
          id: case_spec['id'], result: result, created: error ? nil : created,
          report: report, stats: stats, error: error
        )
      end

      def build_planner(mode, instance, server, legacy_servers)
        case mode
        when 'matching'
          legacy_servers[server['binding']] = MCPServerBinding.new(instance.id, instance.binding, instance.capabilities.dup)
          ->(_id, _binding) { MCPPlan.new(MCPServerBinding.new(instance.id, instance.binding, instance.capabilities.dup), nil) }
        when 'absent'
          ->(_id, _binding) { raise MCPBindingAbsent, 'MCP binding is absent' }
        when 'mismatched'
          changed = MCPServerBinding.new(instance.id, 'mcp.other.v1', instance.capabilities.dup)
          legacy_servers[server['binding']] = changed
          ->(_id, _binding) { MCPPlan.new(MCPServerBinding.new(changed.id, changed.binding, changed.capabilities.dup), nil) }
        when 'missing-capability'
          reduced = MCPServerBinding.new(instance.id, instance.binding, ['tools.list'])
          legacy_servers[server['binding']] = reduced
          ->(_id, _binding) { MCPPlan.new(MCPServerBinding.new(reduced.id, reduced.binding, reduced.capabilities.dup), nil) }
        else
          raise ArgumentError, "unknown binding scenario #{mode.inspect}"
        end
      end

      class LegacyAgent
        def initialize(options, report)
          @options = options
          @report = report
        end

        def run(session, prompt)
          Praxo::Agent.run_agent(@options, session, prompt)
        end

        def release
          []
        end
      end
    end
  end
end
