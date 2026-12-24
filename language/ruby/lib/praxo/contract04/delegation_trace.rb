require 'json'
require_relative 'delegation_manager'

module Praxo
  module Contract04
    module DelegationTraces
      class TraceTool
        attr_reader :name, :description

        def initialize(name, counter)
          @name = name
          @description = name
          @counter = counter
        end

        def invoke(_arguments)
          @counter[:effects] += 1
          'done'
        end
      end

      class TracePolicy
        def initialize(denied = [], error = false)
          @denied = Array(denied)
          @error = error
        end

        def authorize(action)
          raise DelegationPolicyError, 'fixture policy error' if @error

          Praxo::Models.decision(allowed: !@denied.include?(action.tool_name))
        end
      end

      class QuietModel
        def generate(_request)
          Praxo::Models.response(message: Praxo::Models.message_assistant('done'))
        end
      end

      module_function

      def replay_case(fixture_root, case_spec)
        merged = JSON.parse(JSON.generate(fixture_root))
        JSON.parse(JSON.generate(case_spec['root'] || {})).each { |key, value| merged[key] = value }
        limits = DelegationInput.limits_from_root(merged)
        counter = { effects: 0 }
        tools = Array(merged['tools']).map { |name| TraceTool.new(name, counter) }
        policy = TracePolicy.new(merged['deniedTools'] || [], merged['policyError'] || false)
        root_node = DelegationNode.new_root(model_for_traces, tools, merged['delegable'], merged['ceiling'], policy, limits)

        gate_mutex = Mutex.new
        gate_cv = ConditionVariable.new
        gate_open = [false]
        before_claim = lambda do |_queued|
          gate_mutex.synchronize { gate_cv.wait(gate_mutex) until gate_open[0] }
        end
        manager = DelegationManager.new(root_node, 1, 32, before_claim: before_claim)
        handles = { 'root' => manager.root }
        reservations = {}
        outcomes = []
        begin
          Array(case_spec['steps']).each do |step|
            outcomes << run_step(step, manager, handles, reservations)
          end
        ensure
          gate_mutex.synchronize do
            gate_open[0] = true
            gate_cv.broadcast
          end
          manager.close(2.0)
        end
        used = root_node.usage
        {
          'id' => case_spec['id'],
          'outcomes' => outcomes,
          'consumed' => { 'childRuns' => used[0], 'modelCalls' => used[1], 'toolCalls' => used[2] },
          'effects' => counter[:effects]
        }
      end

      def model_for_traces
        @model_for_traces ||= QuietModel.new
      end

      def run_step(step, manager, handles, reservations)
        op = step['op']
        begin
          case op
          when 'launch'
            payload = { 'prompt' => 'fixture', 'tools' => step['tools'] || [] }
            (DelegationInput::RESET_FIELDS - ['parent']).each do |key|
              payload[key] = step[key] if step.key?(key)
            end
            parent = handles[step['parent']]
            handle = if step.key?('deniedTools')
                       prompt, scope = DelegationInput.parse_launch(JSON.generate(payload))
                       manager.launch(parent, prompt, scope, TracePolicy.new(step['deniedTools'], false))
                     else
                       manager.launch_json(parent, JSON.generate(payload))
                     end
            handles[step['id']] = handle
            'admitted'
          when 'cancel'
            manager.cancel(handles[step['id']])
            'cancelled'
          when 'reserve', 'call'
            handle = handles[step['id']]
            raise DelegationParentError, 'unknown node' if handle.nil?

            node = handle.node
            call = case step['unit']
                   when 'modelCalls' then node.prepare_model(Praxo::Models.request)
                   when 'toolCalls' then node.prepare_tool(step['tool'], {})
                   else raise DelegationInputError, "unknown unit #{step['unit'].inspect}"
                   end
            if op == 'reserve'
              reservations[step['reservation']] = call
              'reserved'
            else
              call.dispatch
              'dispatched'
            end
          when 'dispatch'
            call = reservations[step['reservation']]
            raise DelegationReservationError, 'unknown reservation' if call.nil?

            call.dispatch
            'dispatched'
          when 'release'
            call = reservations[step['reservation']]
            raise DelegationReservationError, 'unknown reservation' if call.nil?

            call.reservation.release
            'released'
          else
            raise ArgumentError, "unknown operation #{op.inspect}"
          end
        rescue StandardError => error
          outcome_for(error)
        end
      end

      def outcome_for(error)
        return error.reason if error.is_a?(DelegationError)
        return 'policy-error' if error.is_a?(Praxo::Error) && %w[POLICY_ERROR AGENT_POLICY_FAILED].include?(error.code)

        error.message
      end
    end
  end
end
