require_relative 'contract04_support'
require_relative 'contract04_config_test'
require_relative 'contract04_lifecycle_test'
require_relative 'contract04_delegation_test'
require_relative 'contract04_governance_test'

module Contract04Suite
  module_function

  def run
    Contract04ConfigTests.run
    Contract04LifecycleTests.run
    Contract04DelegationTests.run
    Contract04GovernanceTests.run
    true
  end
end
