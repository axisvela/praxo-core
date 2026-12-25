function ledger = delegation_ledger(limits)
used = struct('childRuns', 0, 'modelCalls', 0, 'toolCalls', 0);
reserved = struct('childRuns', 0, 'modelCalls', 0, 'toolCalls', 0);
entries = containers.Map('KeyType', 'char', 'ValueType', 'any');
named = containers.Map('KeyType', 'char', 'ValueType', 'char');
used_keys = containers.Map('KeyType', 'char', 'ValueType', 'logical');
order = {};
sequence = 0;
ledger = struct();
ledger.limits = limits;
ledger.reserve = @reserve_auto;
ledger.reserveNamed = @reserve_named;
ledger.dispatch = @dispatch;
ledger.dispatchNamed = @dispatch_named;
ledger.release = @release;
ledger.releaseNamed = @release_named;
ledger.releaseCanceled = @release_canceled;
ledger.pending = @is_pending;
ledger.usage = @usage;

    function id = reserve_auto(owner, unit)
        id = reserve_common(owner, unit);
    end

    function id = reserve_named(owner, unit, key)
        if ~ischar(key) || isempty(key)
            fail('input-denied');
        end
        if used_keys.isKey(key)
            fail('reservation-denied');
        end
        id = reserve_common(owner, unit);
        used_keys(key) = true;
        named(key) = id;
    end

    function id = reserve_common(owner, unit)
        if ~ischar(unit) || ~any(strcmp({'childRuns', 'modelCalls', 'toolCalls'}, unit))
            fail('input-denied');
        end
        if ~isstruct(owner) || ~isfield(owner, 'cancelledFn')
            if isstruct(owner) && isfield(owner, 'isCancelled') && ...
                    isa(owner.isCancelled, 'function_handle')
                owner = struct('token', owner.id, 'cancelledFn', owner.isCancelled);
            else
                fail('input-denied');
            end
        end
        if owner.cancelledFn()
            fail('cancelled');
        end
        limit = limit_for(unit);
        if used.(unit) + reserved.(unit) >= limit
            fail('budget-denied');
        end
        sequence = sequence + 1;
        id = sprintf('r%d', sequence);
        entry = struct('id', id, 'owner', owner, 'unit', unit, 'state', 0);
        entries(id) = entry;
        order{end + 1} = id;
        reserved.(unit) = reserved.(unit) + 1;
    end

    function value = dispatch(id)
        if ~entries.isKey(id)
            fail('reservation-denied');
        end
        entry = entries(id);
        if entry.state ~= 0
            fail('reservation-denied');
        end
        if entry.owner.cancelledFn()
            release_entry(entry, 2);
            fail('cancelled');
        end
        reserved.(entry.unit) = reserved.(entry.unit) - 1;
        used.(entry.unit) = used.(entry.unit) + 1;
        entry.state = 1;
        entries(id) = entry;
        value = true;
    end

    function value = dispatch_named(key)
        if ~ischar(key) || ~named.isKey(key)
            fail('reservation-denied');
        end
        value = dispatch(named(key));
    end

    function value = release(id)
        if ~entries.isKey(id)
            fail('reservation-denied');
        end
        entry = entries(id);
        if entry.state ~= 0
            fail('reservation-denied');
        end
        release_entry(entry, 2);
        value = true;
    end

    function value = release_named(key)
        if ~ischar(key) || ~named.isKey(key)
            fail('reservation-denied');
        end
        value = release(named(key));
    end

    function release_entry(entry, state)
        reserved.(entry.unit) = reserved.(entry.unit) - 1;
        entry.state = state;
        entries(entry.id) = entry;
    end

    function value = release_canceled()
        for index = 1:numel(order)
            identifier = order{index};
            if entries.isKey(identifier)
                entry = entries(identifier);
                if entry.state == 0 && entry.owner.cancelledFn()
                    reserved.(entry.unit) = reserved.(entry.unit) - 1;
                    entry.state = 2;
                    entries(identifier) = entry;
                end
            end
        end
        value = true;
    end

    function tf = is_pending(id)
        tf = entries.isKey(id) && entries(id).state == 0;
    end

    function result = usage()
        result = struct('childRuns', used.childRuns, ...
            'modelCalls', used.modelCalls, 'toolCalls', used.toolCalls);
    end

    function limit = limit_for(unit)
        limit = limits.(unit);
    end
end

function fail(reason)
error('praxo:delegation', '%s', reason);
end
