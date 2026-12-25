function prepared = delegation_prepared(reservation, ledger, authorize_fn, invoke_target)
prepared = struct();
prepared.reservation = reservation;
prepared.dispatch = @dispatch;
prepared.release = @release;

    function value = dispatch()
        if ~ledger.pending(reservation)
            fail('reservation-denied');
        end
        if ~isempty(authorize_fn)
            try
                if isstruct(authorize_fn) && isfield(authorize_fn, 'node')
                    authorize_fn.node.authorize(authorize_fn.action);
                elseif isa(authorize_fn, 'function_handle')
                    authorize_fn();
                end
            catch caught
                try
                    ledger.release(reservation);
                catch
                end
                rethrow(caught);
            end
        end
        ledger.dispatch(reservation);
        if isstruct(invoke_target) && isfield(invoke_target, 'handle')
            value = invoke_target.handle(invoke_target.argument);
        elseif isa(invoke_target, 'function_handle')
            value = invoke_target();
        else
            value = [];
        end
    end

    function value = release()
        value = ledger.release(reservation);
    end
end

function fail(reason)
error('praxo:delegation', '%s', reason);
end
