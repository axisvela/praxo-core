namespace IndustrialMaintenance.Domain;

public sealed record Identity(string UserId, string Tenant, string Role);

public sealed record EquipmentSnapshot(
    string Id,
    string Tenant,
    string Name,
    string Status,
    double TemperatureC,
    double VibrationMmS,
    string LastMaintenance);

public sealed class MaintenanceDraft
{
    public string Id { get; set; } = "";
    public string Tenant { get; set; } = "";
    public string EquipmentId { get; set; } = "";
    public string Diagnosis { get; set; } = "";
    public string Action { get; set; } = "";
    public bool ReviewOnly { get; set; } = true;
    public string Status { get; set; } = "pending";
    public string CreatedBy { get; set; } = "";
    public string CreatedAt { get; set; } = "";
    public string? ReviewedBy { get; set; }
    public string? ReviewedAt { get; set; }
    public string? ReviewNote { get; set; }
}

public sealed class MaintenanceAudit
{
    public string Id { get; set; } = "";
    public string Tenant { get; set; } = "";
    public string DraftId { get; set; } = "";
    public string Action { get; set; } = "";
    public string Actor { get; set; } = "";
    public string At { get; set; } = "";
    public string? Note { get; set; }
}

public sealed class ReviewKey
{
    public string DraftId { get; set; } = "";
    public string Decision { get; set; } = "";
}

public sealed class MaintenanceData
{
    public List<MaintenanceDraft> Drafts { get; set; } = new();
    public List<MaintenanceAudit> Audits { get; set; } = new();
    public Dictionary<string, string> CreateKeys { get; set; } = new();
    public Dictionary<string, ReviewKey> ReviewKeys { get; set; } = new();
}

public sealed class Effects
{
    public int MaintenanceCommands { get; set; }
}

public sealed class DraftContext
{
    public string? DraftId { get; set; }
    public bool Replayed { get; set; }
}

public sealed record TraceEntry(string Type, object? Data);

public sealed record CreateResult(MaintenanceDraft Draft, bool Replayed);

public sealed record ReviewResult(MaintenanceDraft Draft, bool Replayed);

public sealed record AssistantResult(
    string Output,
    MaintenanceDraft Draft,
    IReadOnlyList<TraceEntry> Trace,
    Effects Effects,
    bool Replayed);

public sealed record MaintenanceRequest(string EquipmentId, string Prompt);

public sealed record ReviewRequest(string DraftId, string Decision, string? Note);
