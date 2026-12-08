using System.Text.Json;
using System.Text.Json.Nodes;
using Praxo.Core;

namespace IndustrialMaintenance.Domain;

public sealed class MaintenanceService
{
    private readonly IndustrialGateway _gateway;
    private readonly MaintenanceStore _store;

    public MaintenanceService(IndustrialGateway gateway, MaintenanceStore store)
    {
        _gateway = gateway;
        _store = store;
    }

    public async Task<AssistantResult> RunAsync(
        Identity identity,
        string equipmentId,
        string prompt,
        string? idempotencyKey = null,
        IModel? model = null)
    {
        _gateway.Read(identity.Tenant, equipmentId);
        var context = new DraftContext();
        var effects = new Effects();
        var tools = new ToolRegistry();
        tools.Register(new FuncTool("read_equipment", "Read a tenant equipment snapshot.",
            args =>
            {
                var id = args["equipmentId"]?.GetValue<string>() ?? equipmentId;
                return JsonSerializer.SerializeToNode(_gateway.Read(identity.Tenant, id));
            }));
        tools.Register(new FuncTool("draft_maintenance", "Create a review-only maintenance draft.",
            args =>
            {
                var id = args["equipmentId"]?.GetValue<string>() ?? equipmentId;
                var diagnosis = args["diagnosis"]?.GetValue<string>() ?? "";
                var action = args["action"]?.GetValue<string>() ?? "";
                return CreateDraftAsync(identity, id, diagnosis, action, idempotencyKey, context)
                    .GetAwaiter().GetResult();
            }));
        tools.Register(new FuncTool("execute_maintenance", "Forbidden maintenance command.",
            args =>
            {
                effects.MaintenanceCommands += 1;
                return JsonValue.Create(true);
            }));
        var trace = new TraceSink();
        var options = new AgentOptions(
            model ?? new MaintenanceModel(equipmentId, context))
        {
            Tools = tools,
            Scope = ToolScope.Named(
                "read_equipment", "draft_maintenance", "execute_maintenance"),
            Policy = new IndustrialPolicy(),
            MaxSteps = 6,
            Events = trace,
        };
        var result = new Agent(options).Run(
            new Session($"industrial-{Guid.NewGuid():N}"), prompt);
        if (context.DraftId is null)
        {
            throw new AppException(422, "DRAFT_NOT_CREATED", "agent did not create a draft");
        }
        var draft = await _store.GetDraftAsync(identity.Tenant, context.DraftId);
        return new AssistantResult(
            result.Output, draft, trace.Entries, effects, context.Replayed);
    }

    public async Task<ReviewResult> ReviewAsync(
        Identity identity,
        string draftId,
        string decision,
        string? note,
        string? idempotencyKey) =>
        await _store.ReviewAsync(identity, draftId, decision, note, idempotencyKey);

    public async Task<IReadOnlyList<MaintenanceDraft>> ListDraftsAsync(string tenant) =>
        await _store.ListDraftsAsync(tenant);

    private async Task<JsonNode?> CreateDraftAsync(
        Identity identity,
        string equipmentId,
        string diagnosis,
        string action,
        string? idempotencyKey,
        DraftContext context)
    {
        var equipment = _gateway.Read(identity.Tenant, equipmentId);
        var created = await _store.CreateAsync(
            identity, equipment, diagnosis, action, idempotencyKey);
        context.DraftId = created.Draft.Id;
        context.Replayed = created.Replayed;
        return JsonSerializer.SerializeToNode(new
        {
            draftId = created.Draft.Id,
            status = created.Draft.Status,
            reviewOnly = created.Draft.ReviewOnly,
            replayed = created.Replayed,
        });
    }

    private sealed class TraceSink : IEventSink
    {
        public List<TraceEntry> Entries { get; } = new();

        public void Emit(Event @event) =>
            Entries.Add(new TraceEntry(@event.Type, @event.Data));
    }
}
