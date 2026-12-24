module Praxo
  module Contract04
    SUPPORTED_CONTRACT = '0.4.0'.freeze
    LEGACY_CONTRACT = '0.3.0'.freeze

    class MCPBindingAbsent < StandardError
    end

    class MCPServerBinding
      attr_accessor :id, :binding, :capabilities, :value

      def initialize(id = nil, binding = nil, capabilities = nil, value = nil, **kw)
        @id = kw.key?(:id) ? kw[:id] : id
        @binding = kw.key?(:binding) ? kw[:binding] : binding
        @capabilities = (kw.key?(:capabilities) ? kw[:capabilities] : capabilities) || []
        @value = kw.key?(:value) ? kw[:value] : value
      end
    end

    class MCPPlan
      attr_accessor :binding, :open

      def initialize(binding = nil, open = nil, **kw)
        @binding = kw.key?(:binding) ? kw[:binding] : binding
        @open = kw.key?(:open) ? kw[:open] : open
      end
    end

    class ExtensionPlan
      attr_accessor :id, :version, :digest

      def initialize(id = nil, version = '', digest = '', **kw)
        @id = kw.key?(:id) ? kw[:id] : id
        @version = kw.key?(:version) ? kw[:version] : version
        @digest = kw.key?(:digest) ? kw[:digest] : digest
      end
    end

    class ModelHints
      attr_accessor :base_url, :credential_env, :timeout_ms

      def initialize(base_url = nil, credential_env = nil, timeout_ms = nil, **kw)
        @base_url = kw.key?(:base_url) ? kw[:base_url] : base_url
        @credential_env = kw.key?(:credential_env) ? kw[:credential_env] : credential_env
        @timeout_ms = kw.key?(:timeout_ms) ? kw[:timeout_ms] : timeout_ms
      end
    end

    class CandidateBindings
      attr_accessor :base, :mcp_planner

      def initialize(base = nil, mcp_planner = nil, **kw)
        @base = kw.key?(:base) ? kw[:base] : base
        @mcp_planner = kw.key?(:mcp_planner) ? kw[:mcp_planner] : mcp_planner
      end
    end

    class ConfigError < StandardError
      attr_reader :diagnostics, :report

      def initialize(diagnostics, report = nil)
        super(diagnostics.map(&:code).join('; '))
        @diagnostics = diagnostics
        @report = report
      end
    end

    class CandidateError < ConfigError
      attr_reader :cleanup_diagnostics

      def initialize(diagnostics, report = nil, cleanup_diagnostics = [])
        super(diagnostics, report)
        @cleanup_diagnostics = cleanup_diagnostics
      end
    end

    class CandidateReport
      attr_reader :extensions, :skipped_extensions, :mcp_servers, :skipped_mcp_servers, :revision

      def initialize(revision: '', lifetime: nil)
        @revision = revision
        @extensions = []
        @skipped_extensions = []
        @mcp_servers = []
        @skipped_mcp_servers = []
        @lifetime = lifetime
      end

      def release(timeout = nil)
        @lifetime ? @lifetime.release(timeout) : []
      end

      alias release_context release
    end

    class AssembledAgent
      attr_reader :revision, :report, :runner

      def initialize(runner, report)
        @runner = runner
        @report = report
        @revision = report.revision
      end

      def run(session, prompt)
        target = if session.is_a?(String)
                   Praxo::Models.session(id: session)
                 elsif session.respond_to?(:messages) && session.messages.nil?
                   Praxo::Models.session(id: session.id)
                 else
                   session
                 end
        @runner.run(target, prompt)
      end

      def release(timeout = nil)
        @report.release(timeout)
      end
    end

    class Bindings
      attr_accessor :model_proc, :model_hints_proc, :tool_proc, :policy_proc,
                    :capabilities, :extensions, :mcp_servers, :extension_installer

      def initialize(model: nil, tool: nil, policy: nil, capabilities: [], extensions: {},
                     mcp_servers: {}, extension_installer: nil, model_with_hints: nil)
        @model_proc = model
        @tool_proc = tool
        @policy_proc = policy
        @model_hints_proc = model_with_hints
        @capabilities = capabilities || []
        @extensions = extensions || {}
        @mcp_servers = mcp_servers || {}
        @extension_installer = extension_installer
      end

      def model(adapter, name)
        raise ArgumentError, 'model binding is not configured' unless @model_proc

        @model_proc.call(adapter, name)
      end

      def model_with_hints(adapter, name, hints)
        return @model_hints_proc.call(adapter, name, hints) if @model_hints_proc

        model(adapter, name)
      end

      def tool(name, binding)
        raise ArgumentError, 'tool binding is not configured' unless @tool_proc

        @tool_proc.call(name, binding)
      end

      def policy(binding)
        @policy_proc ? @policy_proc.call(binding) : nil
      end

      def supports_capability?(id)
        Array(@capabilities).include?(id)
      end

      def supports_extension?(id)
        @extensions.key?(id)
      end

      def extension(id, config)
        entry = @extensions.fetch(id)
        entry.respond_to?(:call) ? entry.call(config) : entry
      end

      def mcp_server(binding)
        @mcp_servers[binding]
      end
    end
  end
end
