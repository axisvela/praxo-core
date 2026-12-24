namespace Praxo.Core.Delegation;

internal sealed class DelegationLedger04
{
    private readonly object _gate = new();
    private readonly DelegationLimits04 _limits;
    private readonly int[] _used = new int[3];
    private readonly int[] _reserved = new int[3];
    private readonly List<Reservation04> _pending = new();

    public DelegationLedger04(DelegationLimits04 limits)
    {
        _limits = limits;
    }

    public DelegationLimits04 Limits => _limits;

    public object Gate => _gate;

    public Reservation04 Reserve(DelegationNode04 owner, int unit)
    {
        lock (_gate)
        {
            if (owner.IsCancelled)
            {
                throw new DelegationException04("cancelled", "delegation node is canceled");
            }
            var limit = unit switch
            {
                0 => _limits.ChildRuns,
                1 => _limits.ModelCalls,
                _ => _limits.ToolCalls,
            };
            if (_used[unit] + _reserved[unit] >= limit)
            {
                var code = unit switch
                {
                    1 => "AGENT_MODEL_CALL_LIMIT",
                    2 => "AGENT_TOOL_CALL_LIMIT",
                    _ => "AGENT_INVALID_OPTIONS",
                };
                throw new DelegationException04("budget-denied", "shared delegation budget exhausted", code);
            }
            var reservation = new Reservation04(this, owner, unit);
            _reserved[unit]++;
            _pending.Add(reservation);
            return reservation;
        }
    }

    public void ReleaseLocked(Reservation04 reservation)
    {
        if (reservation.State != 0)
        {
            return;
        }
        _reserved[reservation.Unit]--;
        _pending.Remove(reservation);
        reservation.State = 2;
    }

    public void ReleaseCanceled()
    {
        lock (_gate)
        {
            foreach (var reservation in _pending.ToArray())
            {
                if (reservation.Owner.IsCancelled)
                {
                    ReleaseLocked(reservation);
                }
            }
        }
    }

    public DelegationUsage04 Usage()
    {
        lock (_gate)
        {
            return new DelegationUsage04(_used[0], _used[1], _used[2]);
        }
    }

    internal void DispatchLocked(Reservation04 reservation)
    {
        if (reservation.State != 0)
        {
            throw new DelegationException04("reservation-denied", "reservation is no longer pending");
        }
        _reserved[reservation.Unit]--;
        _used[reservation.Unit]++;
        _pending.Remove(reservation);
        reservation.State = 1;
    }
}

internal sealed class Reservation04
{
    private readonly DelegationLedger04 _ledger;

    public Reservation04(DelegationLedger04 ledger, DelegationNode04 owner, int unit)
    {
        _ledger = ledger;
        Owner = owner;
        Unit = unit;
    }

    public DelegationNode04 Owner { get; }

    public int Unit { get; }

    public int State { get; set; }

    public void Dispatch(CancellationToken cancellationToken)
    {
        lock (_ledger.Gate)
        {
            if (State != 0)
            {
                throw new DelegationException04("reservation-denied", "reservation is no longer pending");
            }
            if (Owner.IsCancelled || cancellationToken.IsCancellationRequested)
            {
                _ledger.ReleaseLocked(this);
                throw new DelegationException04("cancelled", "reservation owner is canceled");
            }
            _ledger.DispatchLocked(this);
        }
    }

    public void Release()
    {
        lock (_ledger.Gate)
        {
            if (State != 0)
            {
                throw new DelegationException04("reservation-denied", "reservation cannot be released");
            }
            _ledger.ReleaseLocked(this);
        }
    }

    public void ReleaseIfPending()
    {
        lock (_ledger.Gate)
        {
            _ledger.ReleaseLocked(this);
        }
    }
}

public sealed class PreparedDelegationCall04
{
    private readonly Reservation04 _reservation;
    private readonly System.Action? _authorize;
    private readonly Func<object?> _invoke;

    internal PreparedDelegationCall04(Reservation04 reservation, System.Action? authorize, Func<object?> invoke)
    {
        _reservation = reservation;
        _authorize = authorize;
        _invoke = invoke;
    }

    public object? Dispatch(CancellationToken cancellationToken = default)
    {
        if (_authorize != null)
        {
            try
            {
                _authorize();
            }
            catch
            {
                _reservation.ReleaseIfPending();
                throw;
            }
        }
        _reservation.Dispatch(cancellationToken);
        return _invoke();
    }

    public void Release() => _reservation.Release();
}
