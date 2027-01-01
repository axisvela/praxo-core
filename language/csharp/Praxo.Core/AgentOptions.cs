namespace Praxo.Core;

public class AgentOptions
{
    public IModel Model { get; }

    public ToolRegistry? Tools { get; set; }

    public IEventSink? Events { get; set; }

    public IPolicyHook? Policy { get; set; }

    public string SystemPrompt { get; set; } = "";

    public List<string> MemoryFiles { get; set; } = new();

    public ContextBudget? Context { get; set; }

    public IContextCompactor? Compactor { get; set; }

    public List<IMiddleware> Middleware { get; set; } = new();

    public List<ModelMiddleware> ModelMiddleware { get; set; } = new();

    public StructuredOutput? StructuredOutput { get; set; }

    public List<string> AllowedTools { get; set; } = new();

    public IToolSelector? ToolSelector { get; set; }

    public PiiRedactor? PiiRedactor { get; set; }

    public int ModelCallLimit { get; set; }

    public int ToolCallLimit { get; set; }

    public IModel? FallbackModel { get; set; }

    public string? ToolChoice { get; set; }

    public ResponseFormat? ResponseFormat { get; set; }

    public int MaxSteps { get; set; } = 8;

    public int MaxParallelTools { get; set; }

    public CancellationToken CancellationToken { get; set; }

    public long MaxTokens { get; set; }

    public List<string> InterruptOn { get; set; } = new();

    public IInterruptHandler? OnInterruptDecision { get; set; }

    public IInterruptApproval? OnInterrupt { get; set; }

    public Action<StreamPart>? OnStream { get; set; }

    public bool RequirePolicy { get; set; }

    public bool RequireToolScope { get; set; }

    public bool AllowNoPolicy { get; set; }

    public ToolScope? Scope { get; set; }

    public TimeSpan Deadline { get; set; }

    public OutcomeLedger? OutcomeLedger { get; set; }

    public ILifecycleObserver? Lifecycle { get; set; }

    internal bool LegacyMode { get; set; }

    public AgentOptions(IModel model)
    {
        Model = model;
    }

    internal AgentOptions Snapshot()
    {
        var copy = (AgentOptions)MemberwiseClone();
        copy.MemoryFiles = MemoryFiles.ToList();
        copy.Middleware = Middleware.ToList();
        copy.ModelMiddleware = ModelMiddleware.ToList();
        copy.AllowedTools = AllowedTools.ToList();
        copy.InterruptOn = InterruptOn.ToList();
        copy.ResponseFormat = ResponseFormat == null ? null : new ResponseFormat
        {
            Name = ResponseFormat.Name,
            Schema = ResponseFormat.Schema?.DeepClone().AsObject(),
        };
        return copy;
    }

    public sealed class Legacy : AgentOptions
    {
        public Legacy(IModel model) : base(model)
        {
            LegacyMode = true;
        }
    }
}
