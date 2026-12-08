namespace IndustrialMaintenance.Domain;

public sealed record TelemetryTick(int Tick, string At);

public sealed class IndustrialGateway
{
    private readonly List<EquipmentSnapshot> _equipment = new()
    {
        new("press-100", "acme", "Hydraulic press", "degraded", 92.4, 7.2, "2026-10-12"),
        new("conveyor-200", "acme", "Sorting conveyor", "running", 61.8, 3.1, "2026-11-03"),
        new("oven-900", "other", "Other-tenant oven", "running", 180.0, 1.4, "2026-09-28"),
    };

    private int _tick;

    public IReadOnlyList<EquipmentSnapshot> List(string tenant) =>
        _equipment
            .Where(item => item.Tenant == tenant)
            .OrderBy(item => item.Id, StringComparer.Ordinal)
            .ToList();

    public EquipmentSnapshot Read(string tenant, string equipmentId)
    {
        var equipment = _equipment.FirstOrDefault(item => item.Id == equipmentId);
        if (equipment is null)
        {
            throw new AppException(404, "EQUIPMENT_NOT_FOUND", "equipment not found");
        }
        if (equipment.Tenant != tenant)
        {
            throw new AppException(403, "TENANT_MISMATCH", "equipment is outside the caller tenant");
        }
        return equipment;
    }

    public TelemetryTick Tick() =>
        new(Interlocked.Increment(ref _tick), DateTimeOffset.UtcNow.ToString("O"));
}
