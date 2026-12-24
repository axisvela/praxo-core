require_relative '../praxo'
require_relative 'candidate'
require_relative 'contract04/strict_json'
require_relative 'contract04/config_schema'
require_relative 'contract04/config_validator'
require_relative 'contract04/lifecycle'
require_relative 'contract04/config_types'
require_relative 'contract04/config_extensions'
require_relative 'contract04/config_assembly'
require_relative 'contract04/config_scenarios'
require_relative 'contract04/delegation_input'
require_relative 'contract04/delegation_ledger'
require_relative 'contract04/delegation_node'
require_relative 'contract04/delegation_manager'
require_relative 'contract04/delegation_trace'
require_relative 'contract04/governance'

module Praxo
  module Contract04
    SPEC_VERSION = '0.4.0'.freeze
    raise 'Contract04 SPEC_VERSION mismatch' unless Praxo::SPEC_VERSION == SPEC_VERSION

    module_function

    def validate_config(data, host_allow_no_policy: false)
      ConfigLoader.validate(data, host_allow_no_policy: host_allow_no_policy)
    end

    def validate_config_file(path, host_allow_no_policy: false)
      ConfigLoader.validate_file(path, host_allow_no_policy: host_allow_no_policy)
    end

    def load_config(data, bindings = nil, **kw)
      ConfigLoader.load(data, bindings, **kw)
    end

    def new_delegation_root(model, tools, delegable, ceiling, policy, limits)
      DelegationNode.new_root(model, tools, delegable, ceiling, policy, limits)
    end

    def new_delegation_manager(root, workers: 4, capacity: 64, **kw)
      DelegationManager.new(root, workers: workers, capacity: capacity, **kw)
    end

    def run_governance_vectors(fixture)
      Governance.run_common_vectors(fixture)
    end
  end
end
