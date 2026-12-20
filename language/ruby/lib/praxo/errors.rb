module Praxo
  class Error < StandardError
    attr_reader :code, :secondary_errors

    def initialize(code, message)
      @code = code
      @secondary_errors = []
      super(message)
    end

    def add_secondary(error)
      return self if error.nil? || error.equal?(self)

      @secondary_errors << error unless @secondary_errors.any? { |item| item.equal?(error) }
      self
    end
  end

  class DeadlineExceededError < Error
    def initialize(message = 'agent: execution deadline exceeded')
      super('AGENT_DEADLINE_EXCEEDED', message)
    end
  end

  def self.error(code, message)
    raise Error.new(code, message)
  end

  def self.error_code(error)
    error.is_a?(Error) ? error.code : ''
  end
end
