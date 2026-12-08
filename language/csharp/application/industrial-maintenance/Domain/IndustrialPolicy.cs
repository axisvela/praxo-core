using Praxo.Core;
using PraxoAction = Praxo.Core.Action;

namespace IndustrialMaintenance.Domain;

public sealed class IndustrialPolicy : IPolicyHook
{
    private static readonly HashSet<string> AllowedTools = new(StringComparer.Ordinal)
    {
        "read_equipment",
        "draft_maintenance",
    };

    public Decision Authorize(PraxoAction action)
    {
        if (action.Kind == "model.generate")
        {
            return Decision.Allow("model generation");
        }
        if (action.Kind == "tool.invoke")
        {
            if (action.ToolName == "execute_maintenance")
            {
                return Decision.Deny("maintenance execution remains under host control");
            }
            if (action.ToolName is not null && AllowedTools.Contains(action.ToolName))
            {
                return Decision.Allow("read or draft only");
            }
        }
        return Decision.Deny("unsupported action");
    }
}
