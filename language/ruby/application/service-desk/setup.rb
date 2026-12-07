require_relative 'config/environment'
ActiveRecord::MigrationContext.new(File.join(__dir__, 'db/migrate')).migrate
puts 'Service desk database is ready.'
