module praxo.contract04.config_types;

import praxo.agent : Model, Tool;
import praxo.candidate : Options, Runner;
import praxo.errors : PraxoError;
import praxo.json : JSONValue;
import praxo.models : Action, Decision, RunResult, Session;
import praxo.contract04.config_schema : Contract04Diagnostic;

alias Contract04Policy = Decision delegate(Action action);
alias Contract04ToolBinding = Tool delegate(string name, string binding);
alias Contract04PolicyBinding = Contract04Policy delegate(string binding);
alias Contract04ModelBinding = Model delegate(string adapter, string model, Contract04ModelHints hints);

class Contract04McpAbsentException : Exception {
    this(string message = "MCP binding is absent") {
        super(message);
    }
}

class Contract04PartialResourceException : Exception {
    Object resource;

    this(Object resource, string message = "candidate resource preparation failed with partial resource") {
        super(message);
        this.resource = resource;
    }
}

interface Contract04Closable {
    void close();
}

class Contract04McpServerBinding {
    string id;
    string binding;
    string[] capabilities;
    Object value;

    this(string id, string binding, string[] capabilities = [], Object value = null) {
        this.id = id;
        this.binding = binding;
        this.capabilities = capabilities.dup;
        this.value = value;
    }
}

class Contract04McpPlan {
    Contract04McpServerBinding binding;
    Object delegate() open;
    void delegate(Object) close;

    this(Contract04McpServerBinding binding, Object delegate() open = null,
            void delegate(Object) close = null) {
        this.binding = binding;
        this.open = open;
        this.close = close;
    }
}

class Contract04ExtensionPlan {
    string id;
    string version_ = "1.0.0";
    string digest = "";

    this(string id, string version_ = "1.0.0", string digest = "") {
        this.id = id;
        this.version_ = version_;
        this.digest = digest;
    }
}

class Contract04ExtensionInstaller {
    Contract04ExtensionPlan delegate(string id, JSONValue config) plan;
    bool delegate(Contract04ExtensionPlan plan) verify;
    Object delegate(Contract04ExtensionPlan plan) install;
    void delegate(Object installed) activate;
    void delegate(Object installed) cleanup;

    bool isComplete() {
        return plan !is null && verify !is null && install !is null &&
            activate !is null && cleanup !is null;
    }
}

class Contract04ModelHints {
    string baseUrl;
    string credentialEnv;
    long timeoutMs = 0;
}

class Contract04Bindings {
    Contract04ModelBinding model;
    Contract04ToolBinding tool;
    Contract04PolicyBinding policy;
    bool delegate(string id) supportsCapability;
    string[] capabilities;
    Contract04McpPlan delegate(string id, string binding) mcpPlanner;
    Contract04McpPlan[string] mcpServers;
    bool delegate(string id) supportsExtension;
    Contract04ExtensionInstaller extensionInstaller;

    this() {
        capabilities = ["final-tool-reauthorization"];
    }
}

class Contract04ConfigException : Exception {
    Contract04Diagnostic[] diagnostics;
    Contract04Diagnostic[] cleanupDiagnostics;
    Contract04AssemblyReport report;

    this(Contract04Diagnostic[] diagnostics, Contract04AssemblyReport report = null,
            Contract04Diagnostic[] cleanupDiagnostics = null) {
        string message = "contract04 configuration rejected";
        if (diagnostics.length > 0) message = diagnostics[0].toString();
        super(message);
        this.diagnostics = diagnostics.dup;
        this.report = report;
        this.cleanupDiagnostics = cleanupDiagnostics.dup;
    }

    string primaryCode() {
        return diagnostics.length > 0 ? diagnostics[0].code : "";
    }
}

class Contract04AssemblyReport {
    Contract04Diagnostic[] delegate() releaseOwned;
    string[] extensions;
    string[] skippedExtensions;
    string[] mcpServers;
    string[] skippedMcpServers;
    string revision;

    private bool released = false;
    private Contract04Diagnostic[] releaseCache;

    this(Contract04Diagnostic[] delegate() releaseOwned, string revision = "") {
        this.releaseOwned = releaseOwned;
        this.revision = revision;
    }

    Contract04Diagnostic[] release() {
        synchronized (this) {
            if (released) return releaseCache.dup;
            released = true;
            Contract04Diagnostic[] emptyList;
            releaseCache = releaseOwned is null ? emptyList : releaseOwned();
            return releaseCache.dup;
        }
    }

    Contract04Diagnostic[] close() {
        return release();
    }
}

class Contract04AssemblyHandle {
    Options options;
    Runner runner;
    Contract04AssemblyReport report;
    string revision;
    string definitionDigest;
    Object[string] mcpResources;

    private bool closed = false;
    private int activeRuns = 0;

    this(Options options, Runner runner, Contract04AssemblyReport report,
            string revision, string definitionDigest, Object[string] mcpResources) {
        this.options = options;
        this.runner = runner;
        this.report = report;
        this.revision = revision;
        this.definitionDigest = definitionDigest;
        this.mcpResources = mcpResources;
    }

    Runner agent() {
        return runner;
    }

    bool isClosed() {
        synchronized (this) {
            return closed;
        }
    }

    RunResult run(Session session, string prompt) {
        synchronized (this) {
            if (closed) {
                throw new PraxoError("AGENT_INVALID_OPTIONS",
                    "contract04 assembly handle is closed");
            }
            activeRuns++;
        }
        scope (exit) {
            synchronized (this) {
                activeRuns--;
            }
        }
        return runner.run(session, prompt);
    }

    Contract04Diagnostic[] close() {
        synchronized (this) {
            closed = true;
        }
        return report.release();
    }

    Contract04Diagnostic[] dispose() {
        return close();
    }

    Contract04Diagnostic[] release() {
        return close();
    }
}
