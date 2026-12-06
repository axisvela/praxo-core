require_relative '../praxo'
require_relative 'candidate/errors'
require_relative 'candidate/runner'

module Praxo
  module Candidate
    VERSION = '0.14.0'.freeze
    TARGET_SPEC_VERSION = '0.3.0'.freeze

    class Options < Agent::AgentOptions
      attr_accessor :allow_no_policy, :allow_all_tools

      def initialize(model = nil)
        super(model)
        @allowed_tools = nil
        @allow_no_policy = false
        @allow_all_tools = false
      end

      def all_registered_tools!
        @allowed_tools = (@tools ? @tools.specs.map { |spec| spec.name.dup.freeze } : []).freeze
        self
      end
    end
  end
end
