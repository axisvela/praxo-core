module praxo.contract04.delegation_agent;

import praxo.agent : Model, Registry, Tool, SpecProvider;
import praxo.candidate : Options, Runner, Cancellation;
import praxo.errors : PraxoError;
import praxo.hitl : InterruptHandler;
import praxo.json : JSONValue;
import praxo.models : Action, Decision, Request, Response, RunResult, Session, ToolSpec;
import praxo.contract04.config_types : Contract04Policy;
import praxo.contract04.delegation : Contract04Delegation, Contract04Parent,
    rejectDelegation;
import praxo.contract04.json_strict : copyContractJson;

private class DelegationCancellation : Cancellation {
    private Contract04Delegation manager;
    private Contract04Parent node;

    this(Contract04Delegation manager, Contract04Parent node) {
        this.manager = manager;
        this.node = node;
    }

    override bool isCancelled() {
        return super.isCancelled() || manager.isNodeCancelled(node);
    }
}

private class BudgetModel04 : Model {
    private Contract04Delegation manager;
    private Contract04Parent node;
    private Model inner;

    this(Contract04Delegation manager, Contract04Parent node, Model inner) {
        this.manager = manager;
        this.node = node;
        this.inner = inner;
    }

    Response generate(Request request) {
        auto outcome = manager.call(node, "modelCalls");
        if (outcome != "dispatched") rejectDelegation(outcome, "modelCalls");
        return inner.generate(request);
    }
}

private class BudgetTool04 : Tool, SpecProvider {
    private Contract04Delegation manager;
    private Contract04Parent node;
    private Tool inner;
    private string sessionId;
    private string nameValue;
    private ToolSpec specValue;

    this(Contract04Delegation manager, Contract04Parent node, Tool inner, string sessionId) {
        this.manager = manager;
        this.node = node;
        this.inner = inner;
        this.sessionId = sessionId;
        this.nameValue = inner.getName();
        if (auto provider = cast(SpecProvider) inner) {
            this.specValue = provider.getSpec();
            this.specValue.name = nameValue;
            this.specValue.parameters = copyContractJson(specValue.parameters);
        } else {
            this.specValue = ToolSpec(nameValue, inner.getDescription());
        }
    }

    string getName() { return nameValue; }
    string getDescription() { return specValue.description; }

    ToolSpec getSpec() { return specValue; }

    JSONValue invoke(JSONValue arguments) {
        auto snapshotArgs = copyContractJson(arguments);
        auto action = Action("tool.invoke", sessionId, nameValue, snapshotArgs);
        auto outcome = manager.call(node, "toolCalls", nameValue, action, true);
        if (outcome != "dispatched") rejectDelegation(outcome, "toolCalls");
        return inner.invoke(snapshotArgs);
    }
}

RunResult runDelegatedAgent(Contract04Delegation manager, Contract04Parent node,
        Model model, Session session, string prompt,
        InterruptHandler onInterruptDecision = null, string[] interruptOn = null) {
    if (!manager.hasNode(node)) rejectDelegation("parent-denied", "childRuns");
    if (model is null) throw new PraxoError("AGENT_MODEL_REQUIRED", "model required");
    auto registry = new Registry();
    foreach (name; node.toolNamesValue) {
        auto inner = manager.frozenTool(name);
        if (inner is null) continue;
        registry.register(new BudgetTool04(manager, node, inner, session.id));
    }
    auto boundManager = manager;
    auto boundNode = node;
    auto options = new Options(new BudgetModel04(manager, node, model));
    options.tools = registry;
    options.toolScopeProvided = true;
    options.toolScope = node.toolNamesValue.dup;
    options.allowAllTools = false;
    options.requireToolScope = false;
    options.requirePolicy = true;
    options.allowNoPolicy = false;
    options.policy = delegate Decision(Action action) {
        string unit = action.kind == "tool.invoke" ? "toolCalls" : "modelCalls";
        auto result = boundManager.authorizeCode(boundNode, unit, action.toolName, action, true);
        if (result == "allowed" || result == "cancelled") return Decision(true);
        rejectDelegation(result, unit);
        return Decision(false);
    };
    options.cancellation = new DelegationCancellation(manager, node);
    options.interruptOn = interruptOn.dup;
    options.onInterruptDecision = onInterruptDecision;
    options.maxSteps = 8;
    return (new Runner(options)).run(session, prompt);
}
