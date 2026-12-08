using System.Text.Json;

namespace IndustrialMaintenance.Domain;

public sealed class MaintenanceStore
{
    private readonly string _file;
    private readonly SemaphoreSlim _lock = new(1, 1);

    public MaintenanceStore(string root)
    {
        _file = Path.Combine(root, "store.json");
    }

    public async Task<IReadOnlyList<MaintenanceDraft>> ListDraftsAsync(string tenant)
    {
        await _lock.WaitAsync();
        try
        {
            var data = await LoadAsync();
            return data.Drafts
                .Where(draft => draft.Tenant == tenant)
                .OrderByDescending(draft => draft.CreatedAt, StringComparer.Ordinal)
                .ToList();
        }
        finally
        {
            _lock.Release();
        }
    }

    public async Task<IReadOnlyList<MaintenanceAudit>> ListAuditsAsync(
        string tenant,
        string? draftId = null)
    {
        await _lock.WaitAsync();
        try
        {
            var data = await LoadAsync();
            return data.Audits
                .Where(audit => audit.Tenant == tenant &&
                    (draftId is null || audit.DraftId == draftId))
                .ToList();
        }
        finally
        {
            _lock.Release();
        }
    }

    public async Task<MaintenanceDraft> GetDraftAsync(string tenant, string draftId)
    {
        await _lock.WaitAsync();
        try
        {
            var data = await LoadAsync();
            return data.Drafts.FirstOrDefault(draft =>
                draft.Tenant == tenant && draft.Id == draftId)
                ?? throw new AppException(404, "DRAFT_NOT_FOUND", "draft not found");
        }
        finally
        {
            _lock.Release();
        }
    }

    public async Task<CreateResult> CreateAsync(
        Identity identity,
        EquipmentSnapshot equipment,
        string diagnosis,
        string action,
        string? idempotencyKey)
    {
        diagnosis = diagnosis.Trim();
        action = action.Trim();
        if (diagnosis.Length is < 1 or > 500 || action.Length is < 1 or > 500)
        {
            throw new AppException(
                400, "INVALID_DRAFT", "diagnosis and action must be 1-500 characters");
        }
        var key = KeyOf(idempotencyKey);
        await _lock.WaitAsync();
        try
        {
            var data = await LoadAsync();
            if (key is not null &&
                data.CreateKeys.TryGetValue($"{identity.Tenant}:{key}", out var existingId))
            {
                var existing = data.Drafts.FirstOrDefault(draft =>
                    draft.Tenant == identity.Tenant && draft.Id == existingId);
                if (existing is not null)
                {
                    return new CreateResult(existing, true);
                }
            }
            var at = Now();
            var draft = new MaintenanceDraft
            {
                Id = NewId(),
                Tenant = identity.Tenant,
                EquipmentId = equipment.Id,
                Diagnosis = diagnosis,
                Action = action,
                ReviewOnly = true,
                Status = "pending",
                CreatedBy = identity.UserId,
                CreatedAt = at,
            };
            data.Drafts.Add(draft);
            data.Audits.Add(new MaintenanceAudit
            {
                Id = NewId(),
                Tenant = identity.Tenant,
                DraftId = draft.Id,
                Action = "created",
                Actor = identity.UserId,
                At = at,
            });
            if (key is not null)
            {
                data.CreateKeys[$"{identity.Tenant}:{key}"] = draft.Id;
            }
            await SaveAsync(data);
            return new CreateResult(draft, false);
        }
        finally
        {
            _lock.Release();
        }
    }

    public async Task<ReviewResult> ReviewAsync(
        Identity identity,
        string draftId,
        string decision,
        string? note,
        string? idempotencyKey)
    {
        if (identity.Role != "reviewer")
        {
            throw new AppException(403, "REVIEWER_REQUIRED", "reviewer role required");
        }
        if (decision is not ("approve" or "reject"))
        {
            throw new AppException(400, "INVALID_DECISION", "decision must be approve or reject");
        }
        note = note?.Trim();
        if (note is { Length: > 500 })
        {
            throw new AppException(400, "REVIEW_NOTE_TOO_LONG", "review note must be at most 500 characters");
        }
        var status = decision == "approve" ? "approved" : "rejected";
        var key = KeyOf(idempotencyKey);
        await _lock.WaitAsync();
        try
        {
            var data = await LoadAsync();
            var draft = data.Drafts.FirstOrDefault(candidate =>
                candidate.Tenant == identity.Tenant && candidate.Id == draftId)
                ?? throw new AppException(404, "DRAFT_NOT_FOUND", "draft not found");
            if (key is not null &&
                data.ReviewKeys.TryGetValue($"{identity.Tenant}:{key}", out var existing))
            {
                if (existing.DraftId == draft.Id && existing.Decision == status)
                {
                    return new ReviewResult(draft, true);
                }
                throw new AppException(
                    409, "IDEMPOTENCY_CONFLICT",
                    "idempotency key was used for a different decision");
            }
            if (draft.CreatedBy == identity.UserId)
            {
                throw new AppException(403, "SELF_REVIEW_DENIED", "the creator cannot review this draft");
            }
            if (draft.Status != "pending")
            {
                throw new AppException(409, "DRAFT_NOT_PENDING", "draft is no longer pending");
            }
            var at = Now();
            draft.Status = status;
            draft.ReviewedBy = identity.UserId;
            draft.ReviewedAt = at;
            if (note is not null)
            {
                draft.ReviewNote = note;
            }
            data.Audits.Add(new MaintenanceAudit
            {
                Id = NewId(),
                Tenant = identity.Tenant,
                DraftId = draft.Id,
                Action = status,
                Actor = identity.UserId,
                At = at,
                Note = note,
            });
            if (key is not null)
            {
                data.ReviewKeys[$"{identity.Tenant}:{key}"] = new ReviewKey
                {
                    DraftId = draft.Id,
                    Decision = status,
                };
            }
            await SaveAsync(data);
            return new ReviewResult(draft, false);
        }
        finally
        {
            _lock.Release();
        }
    }

    private async Task<MaintenanceData> LoadAsync()
    {
        try
        {
            var text = await File.ReadAllTextAsync(_file);
            return JsonSerializer.Deserialize<MaintenanceData>(text) ?? new MaintenanceData();
        }
        catch (FileNotFoundException)
        {
            return new MaintenanceData();
        }
        catch (DirectoryNotFoundException)
        {
            return new MaintenanceData();
        }
        catch (JsonException)
        {
            throw new AppException(500, "STORE_CORRUPT", "maintenance store is not valid JSON");
        }
    }

    private async Task SaveAsync(MaintenanceData data)
    {
        var directory = Path.GetDirectoryName(_file)!;
        Directory.CreateDirectory(directory);
        var temp = $"{_file}.{Guid.NewGuid():N}.tmp";
        await File.WriteAllTextAsync(temp, JsonSerializer.Serialize(data));
        File.Move(temp, _file, true);
    }

    private static string? KeyOf(string? value)
    {
        if (value is null) return null;
        var key = value.Trim();
        if (key.Length == 0) return null;
        if (key.Length > 120)
        {
            throw new AppException(
                400, "INVALID_IDEMPOTENCY_KEY",
                "idempotency key must be at most 120 characters");
        }
        return key;
    }

    private static string NewId() => $"draft-{Guid.NewGuid():N}";

    private static string Now() => DateTimeOffset.UtcNow.ToString("O");
}
