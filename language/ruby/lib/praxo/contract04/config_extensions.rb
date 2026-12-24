require_relative 'config_types'
require_relative 'config_validator'
require_relative 'lifecycle'

module Praxo
  module Contract04
    module ConfigExtensions
      LIFECYCLE_METHODS = %i[plan verify install activate cleanup].freeze

      module_function

      def installer_for(base)
        explicit = base.respond_to?(:extension_installer) ? base.extension_installer : nil
        return explicit if explicit
        return base if LIFECYCLE_METHODS.all? { |method| base.respond_to?(method) }

        nil
      end

      def full_lifecycle?(installer)
        installer && LIFECYCLE_METHODS.all? { |method| installer.respond_to?(method) }
      end

      def preflight(document, base, report)
        extensions = ConfigValidator.sequence(document['extensions'])
        return [nil, []] if extensions.empty?

        installer = installer_for(base)
        if installer && !full_lifecycle?(installer)
          raise ConfigLoader.refusal('CONFIG_EXTENSION_LIFECYCLE_UNSUPPORTED', ['extensions'], 'binding')
        end
        return preflight_legacy_declarations(extensions, base, report) if installer.nil?

        plans = []
        extensions.each do |extension|
          id = extension['id']
          required = extension.key?('required') ? extension['required'] : true
          plan = nil
          plan_failed = false
          begin
            plan = installer.plan(id, deep_copy(extension['config'] || {}))
          rescue StandardError
            plan_failed = true
          end
          if plan_failed || plan.nil?
            raise ConfigLoader.refusal('CONFIG_EXTENSION_UNSUPPORTED', ['extensions'], 'semantics') if required

            report.skipped_extensions << id
            next
          end
          unless plan.respond_to?(:id) && plan.id == id
            raise ConfigLoader.refusal('CONFIG_EXTENSION_UNRESOLVED', ['extensions'], 'binding')
          end

          verified = begin
            installer.verify(plan) != false
          rescue StandardError
            false
          end
          raise ConfigLoader.refusal('CONFIG_EXTENSION_UNRESOLVED', ['extensions'], 'binding') unless verified

          plans << plan
        end
        [installer, plans]
      end

      def install(installer, plans, lifetime, report, open_timeout, cancel: nil)
        return if plans.empty?

        plans.each do |plan|
          raise ConfigLoader.refusal('CONFIG_BINDING_UNRESOLVED', ['extensions'], 'binding') if ConfigLoader.cancelled?(cancel)

          prepare = lambda do
            installed = installer.install(plan)
            raise RuntimeError, 'extension installation returned no owned resource' if installed.nil?

            begin
              installer.activate(installed)
            rescue StandardError
              raise PartialResourceError.new(installed)
            end
            installed
          end
          lease = Lease.new(prepare, ->(value) { installer.cleanup(value) })
          lifetime.own(['extensions']) { lease.release }
          unless lease.wait_open(open_timeout)
            raise ConfigLoader.refusal('CONFIG_EXTENSION_UNRESOLVED', ['extensions'], 'binding')
          end

          report.extensions << plan.id
        end
      end

      def preflight_legacy_declarations(extensions, base, report)
        extensions.each do |extension|
          id = extension['id']
          required = extension.key?('required') ? extension['required'] : true
          unless supported_extension?(base, id)
            raise ConfigLoader.refusal('CONFIG_EXTENSION_UNSUPPORTED', ['extensions'], 'semantics') if required

            report.skipped_extensions << id
            next
          end
          raise ConfigLoader.refusal('CONFIG_EXTENSION_LIFECYCLE_UNSUPPORTED', ['extensions'], 'binding')
        end
        [nil, []]
      end

      def supported_extension?(base, id)
        return base.supports_extension?(id) if base.respond_to?(:supports_extension?)
        return base.extensions.key?(id) if base.respond_to?(:extensions) && base.extensions.respond_to?(:key?)

        false
      end

      def deep_copy(value)
        case value
        when Hash then value.each_with_object({}) { |(k, v), out| out[k] = deep_copy(v) }
        when Array then value.map { |item| deep_copy(item) }
        when String then value.dup
        else value
        end
      end
    end
  end
end
