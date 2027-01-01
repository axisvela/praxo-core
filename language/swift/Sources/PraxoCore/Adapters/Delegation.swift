public struct SubagentRequest {
    public var parentSessionID: String
    public var agentID: String
    public var prompt: String
    public var mode: String

    public init(parentSessionID: String,
                agentID: String,
                prompt: String,
                mode: String = "isolated") {
        self.parentSessionID = parentSessionID
        self.agentID = agentID
        self.prompt = prompt
        self.mode = mode
    }
}

public struct SubagentResult {
    public var taskID: String
    public var agentID: String
    public var output: String

    public init(taskID: String, agentID: String, output: String) {
        self.taskID = taskID
        self.agentID = agentID
        self.output = output
    }
}

public struct SubagentTask {
    public var id: String
    public var parentSessionID: String
    public var agentID: String
    public var mode: String
    public var status: String
    public var output: String
    public var error: String
    public var createdAt: String
    public var updatedAt: String

    public init(id: String,
                parentSessionID: String,
                agentID: String,
                mode: String,
                status: String,
                output: String,
                error: String,
                createdAt: String,
                updatedAt: String) {
        self.id = id
        self.parentSessionID = parentSessionID
        self.agentID = agentID
        self.mode = mode
        self.status = status
        self.output = output
        self.error = error
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

public typealias SubagentRunner = (SubagentRequest) throws -> SubagentResult
