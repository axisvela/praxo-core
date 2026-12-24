require_relative 'delegation_input'

module Praxo
  module Contract04
    class BudgetLedger
      attr_reader :limits, :mutex

      def initialize(limits)
        @limits = limits
        @mutex = Mutex.new
        @used = { 'childRuns' => 0, 'modelCalls' => 0, 'toolCalls' => 0 }
        @reserved = { 'childRuns' => 0, 'modelCalls' => 0, 'toolCalls' => 0 }
        @pending = {}
        @named_pending = {}
        @used_keys = {}
      end

      def reserve(owner, unit)
        @mutex.synchronize { reserve_locked(owner, unit) }
      end

      def reserve_named(owner, unit, key)
        @mutex.synchronize do
          raise DelegationReservationError, 'reservation key was already used' if @used_keys.key?(key)

          reservation = reserve_locked(owner, unit)
          @used_keys[key] = true
          @named_pending[key] = reservation
          reservation
        end
      end

      def dispatch_named(key)
        @mutex.synchronize do
          reservation = @named_pending.delete(key)
          raise DelegationReservationError, 'unknown named reservation' if reservation.nil?

          dispatch_reservation_locked(reservation)
        end
      end

      def release_named(key)
        @mutex.synchronize do
          reservation = @named_pending.delete(key)
          raise DelegationReservationError, 'unknown named reservation' if reservation.nil?
          raise DelegationReservationError, 'reservation cannot be released' if reservation.state != 0

          release_locked(reservation)
        end
      end

      def reserve_locked(owner, unit)
        CandidateLimits::UNITS.include?(unit) || raise(DelegationInputError, "unknown budget unit #{unit.inspect}")
        raise DelegationCancelledError, 'owner is canceled' if owner.cancelled?

        limit = @limits.limit_for(unit)
        raise DelegationBudgetError, 'shared delegation budget exhausted' if @used[unit] + @reserved[unit] >= limit

        reservation = Reservation.new(self, owner, unit)
        @reserved[unit] += 1
        @pending[reservation] = true
        reservation
      end

      def usage
        @mutex.synchronize { [@used['childRuns'], @used['modelCalls'], @used['toolCalls']] }
      end

      def release_canceled
        @mutex.synchronize { release_canceled_locked }
      end

      def release_canceled_locked
        @pending.keys.each do |reservation|
          release_locked(reservation) if reservation.owner.cancelled?
        end
        @named_pending.delete_if { |_key, reservation| reservation.state != 0 }
      end

      def release_locked(reservation)
        @reserved[reservation.unit] -= 1
        @pending.delete(reservation)
        reservation.state = 2
      end

      def dispatch_reservation(reservation)
        @mutex.synchronize { dispatch_reservation_locked(reservation) }
      end

      def dispatch_reservation_locked(reservation)
        raise DelegationReservationError, 'reservation is no longer pending' if reservation.state != 0
        if reservation.owner.cancelled?
          release_locked(reservation)
          raise DelegationCancelledError, 'owner is canceled'
        end

        @reserved[reservation.unit] -= 1
        @used[reservation.unit] += 1
        @pending.delete(reservation)
        reservation.state = 1
      end

      def release_reservation(reservation)
        @mutex.synchronize do
          raise DelegationReservationError, 'reservation cannot be released' if reservation.state != 0

          release_locked(reservation)
        end
      end
    end

    class Reservation
      attr_reader :ledger, :owner, :unit
      attr_accessor :state

      def initialize(ledger, owner, unit)
        @ledger = ledger
        @owner = owner
        @unit = unit
        @state = 0
      end

      def dispatch
        @ledger.dispatch_reservation(self)
      end

      def release
        @ledger.release_reservation(self)
      end
    end

    class PreparedCall
      attr_reader :reservation

      def initialize(reservation, invoke: nil, authorize: nil, &block)
        @reservation = reservation
        @invoke = invoke || block
        @authorize = authorize
      end

      def dispatch
        if @authorize
          begin
            @authorize.call
          rescue StandardError
            if @reservation.state == 0
              begin
                @reservation.release
              rescue DelegationReservationError
                nil
              end
            end
            raise
          end
        end
        @reservation.dispatch
        @invoke.call
      end
    end
  end
end
