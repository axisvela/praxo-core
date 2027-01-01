module praxo.delegation;

import std.json : JSONValue;

import praxo.models : Message, Usage;

struct SubagentRequest {
    string parentSessionId;
    string agentId;
    string prompt;
    JSONValue context;
    string mode = "isolated";
    Message[] history;

    this(string parentSessionId, string agentId, string prompt,
         JSONValue context = JSONValue.init, string mode = "isolated",
         Message[] history = []) {
        this.parentSessionId = parentSessionId;
        this.agentId = agentId;
        this.prompt = prompt;
        this.context = context;
        this.mode = mode;
        this.history = history;
    }
}

struct SubagentResult {
    string taskId = "";
    string agentId = "";
    string output = "";
    Usage usage;

    this(string output, string taskId = "", string agentId = "",
         Usage usage = Usage.init) {
        this.taskId = taskId;
        this.agentId = agentId;
        this.output = output;
        this.usage = usage;
    }
}

struct SubagentTask {
    string id = "";
    string parentSessionId = "";
    string agentId = "";
    string mode = "isolated";
    string status = "running";
    string output = "";
    string error = "";
    string createdAt;
    string updatedAt;
}

alias SubagentRunner = SubagentResult delegate(SubagentRequest request);
