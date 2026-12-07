require 'concurrent-ruby'
require 'rails'
require 'action_controller/railtie'
require 'active_record/railtie'
require 'fileutils'
require 'securerandom'

FileUtils.mkdir_p(File.expand_path('../build', __dir__))

module ServiceDesk
  class Application < Rails::Application
    config.load_defaults 8.1
    config.root = File.expand_path('..', __dir__)
    config.eager_load = false
    config.secret_key_base = ENV.fetch('SECRET_KEY_BASE') { SecureRandom.hex(64) }
    config.logger = Logger.new(nil)
    config.hosts.clear
  end
end

require_relative '../lib/desk_agent'
require_relative '../lib/desk_store'
Rails.application.initialize!
