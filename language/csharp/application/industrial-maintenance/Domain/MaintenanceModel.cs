using System.Text.Json.Nodes;
using Praxo.Core;

namespace IndustrialMaintenance.Domain;

public sealed class MaintenanceModel : IModel
{
    private readonly string _equipmentId;
    private readonly DraftContext _context;
    private int _step;

    public MaintenanceModel(string equipmentId, DraftContext context)
    {
        _equipmentId = equipmentId;
        _context = context;
    }

    public Response Generate(Request request)
    {
        _step += 1;
        if (_step == 1)
        {
            return Call("read_equipment", new JsonObject { ["equipmentId"] = _equipmentId });
        }
        if (_step == 2)
        {
            return Call("draft_maintenance", new JsonObject
            {
                ["equipmentId"] = _equipmentId,
                ["diagnosis"] = "Elevated temperature and vibration trend",
                ["action"] = "Schedule inspection and lubrication",
            });
        }
        return new Response
        {
            Message = Message.Assistant(
                $"Maintenance draft {_context.DraftId ?? "(missing)"} is pending host review. No maintenance command was executed."),
        };
    }

    private Response Call(string name, JsonObject arguments) => new()
    {
        Message = Message.Assistant("", new[]
        {
            new ToolCall
            {
                Id = $"call-{_step}",
                Name = name,
                Arguments = arguments,
            },
        }),
    };
}
