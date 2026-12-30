import Foundation
@testable import PraxoCore
#if !PRAXO_NO_XCTEST
import XCTest
#endif

private final class Spec04CallbackModel: Model {
    let callback: (Request) throws -> Response

    init(_ callback: @escaping (Request) throws -> Response) {
        self.callback = callback
    }

    func generate(_ request: Request) throws -> Response {
        try callback(request)
    }
}

func delegationAgent04Tests() throws -> Int {
    var tests = 0
    var effects = 0
    let registry = ToolRegistry()
    registry.register(FuncTool("read", "read") { _ in
        effects += 1
        return "read"
    })
    registry.register(FuncTool("write", "write") { _ in
        effects += 1
        return "write"
    })
    func manager(
        _ registry: ToolRegistry,
        children: Int = 2, models: Int = 4, toolCalls: Int = 2,
        policies: [Contract04Policy] = [],
        denied: [String] = [],
        policyError: Bool = false,
        workers: Int = 1,
        queueCapacity: Int = 64
    ) throws -> Contract04Delegation {
        try Contract04Delegation(
            maxDepth: 2,
            limits: ["childRuns": children, "modelCalls": models,
                     "toolCalls": toolCalls],
            tools: ["read", "write"], delegable: ["read"],
            ceiling: ["read", "write"], registry: registry,
            policies: policies, deniedTools: denied,
            policyError: policyError, workers: workers,
            queueCapacity: queueCapacity)
    }

    do {
        let good = try manager(registry)
        let task = try good.launchAgent(
            parent: good.root, tools: ["read"], model: oneTool04("read"),
            session: Session(id: "child"), prompt: "go")
        let first = task.wait()
        try check04(first.state == "completed" && effects == 1,
                    "real Agent child succeeds")
        try equal04(good.consumed,
                    ["childRuns": 1, "modelCalls": 2, "toolCalls": 1],
                    "actual model/tool budget")
        let descendant = try good.launchAgent(
            parent: task.parent, tools: ["read"], model: oneTool04("read"),
            session: Session(id: "descendant"), prompt: "go")
        try check04(descendant.wait().state == "completed" && effects == 2,
                    "real descendant shares budget")
        try equal04(good.consumed,
                    ["childRuns": 2, "modelCalls": 4, "toolCalls": 2],
                    "root ledger shared")
        var deniedLaunch = false
        let untouched = oneTool04("read")
        do {
            _ = try good.launchAgent(
                parent: good.root, tools: ["read"], model: untouched,
                session: Session(id: "overflow"), prompt: "go")
        } catch {
            deniedLaunch = Spec04FailureInfo.code(error) == "AGENT_INVALID_OPTIONS"
        }
        try check04(deniedLaunch && untouched.calls == 0 && effects == 2,
                    "exhausted admission has no effects")
        good.shutdown()
        tests += 1
    }
    do {
        let budgets = try manager(registry, models: 2, toolCalls: 1)
        let first = try budgets.launchAgent(
            parent: budgets.root, tools: ["read"], model: oneTool04("read"),
            session: Session(id: "a"), prompt: "go")
        try check04(first.wait().state == "completed", "first sibling completes")
        let secondModel = oneTool04("read")
        let second = try budgets.launchAgent(
            parent: budgets.root, tools: ["read"], model: secondModel,
            session: Session(id: "b"), prompt: "go")
        let blocked = second.wait()
        try check04(Spec04FailureInfo.code(blocked.error) == "AGENT_MODEL_CALL_LIMIT" &&
                    secondModel.calls == 0,
                    "shared actual model limit")
        budgets.shutdown()
        tests += 1
    }
    do {
        let toolBudget = try manager(registry, models: 4, toolCalls: 1)
        let first = try toolBudget.launchAgent(
            parent: toolBudget.root, tools: ["read"], model: oneTool04("read"),
            session: Session(id: "t1"), prompt: "go")
        _ = first.wait()
        let before = effects
        let second = try toolBudget.launchAgent(
            parent: toolBudget.root, tools: ["read"], model: oneTool04("read"),
            session: Session(id: "t2"), prompt: "go")
        let blocked = second.wait()
        try check04(Spec04FailureInfo.code(blocked.error) == "AGENT_TOOL_CALL_LIMIT" &&
                    effects == before,
                    "tool limit before actual invocation")
        toolBudget.shutdown()
        tests += 1
    }
    for errorBackend in [false, true] {
        let before = effects
        let inherited: Contract04Policy = { action in
            if action.kind == "tool.invoke" {
                if errorBackend {
                    throw NSError(domain: "spec04-policy", code: 1,
                                  userInfo: [NSLocalizedDescriptionKey: "backend failed"])
                }
                return Decision(allowed: false, reason: "parent denied")
            }
            return Decision(allowed: true)
        }
        let denied = try manager(registry, policies: [inherited])
        let child = try denied.launchAgent(
            parent: denied.root, tools: ["read"],
            model: oneTool04("read"), session: Session(id: "deny"), prompt: "go",
            policy: allow04)
        let result = child.wait()
        let expectedCode = errorBackend ? "POLICY_ERROR" : "AGENT_POLICY_DENIED"
        try check04(Spec04FailureInfo.code(result.error) == expectedCode &&
                    effects == before,
                    "inherited policy cannot be replaced: \(Spec04FailureInfo.code(result.error) ?? "nil")")
        denied.shutdown()
        tests += 1
    }
    do {
        let narrowed = try manager(registry)
        let narrow = try narrowed.launchAgent(
            parent: narrowed.root, tools: ["read"],
            model: oneTool04("read"), session: Session(id: "narrow"), prompt: "go",
            policy: denyTools04)
        try check04(narrow.wait().state == "failed", "child policy narrows")
        let empty = try narrowed.launchAgent(
            parent: narrowed.root, tools: [], model: StaticModel("empty"),
            session: Session(id: "empty"), prompt: "go")
        try check04(empty.wait().result?.output == "empty",
                    "empty tool scope is valid")
        let widened = narrowed.admit(parent: narrowed.root, tools: ["write"])
        try check04(widened.outcome == "scope-denied",
                    "widening rejected before budget")
        narrowed.shutdown()
        tests += 1
    }
    do {
        let frozen = try manager(registry)
        var replacement = 0
        registry.register(FuncTool("read", "replaced") { _ in
            replacement += 1
            return "replaced"
        })
        registry.register(FuncTool("new", "new") { _ in
            replacement += 1
            return "new"
        })
        let frozenTask = try frozen.launchAgent(
            parent: frozen.root, tools: ["read"], model: oneTool04("read"),
            session: Session(id: "frozen"), prompt: "go")
        try check04(frozenTask.wait().state == "completed" && replacement == 0,
                    "tool identity frozen")
        try check04(frozen.admit(parent: frozen.root, tools: ["new"]).outcome == "scope-denied",
                    "registry cannot widen")
        frozen.shutdown()
        tests += 1
    }
    do {
        let failed = try manager(registry, models: 1)
        let entered = Spec04AtomicCounter()
        let bad = try failed.launchAgent(
            parent: failed.root, tools: [],
            model: Spec04CallbackModel { _ in
                _ = entered.increment()
                throw NSError(domain: "spec04-model", code: 1,
                              userInfo: [NSLocalizedDescriptionKey: "model failed"])
            },
            session: Session(id: "bad"), prompt: "go")
        try check04(bad.wait().state == "failed", "child failure observed")
        let sibling = try failed.launchAgent(
            parent: failed.root, tools: [],
            model: Spec04CallbackModel { _ in
                _ = entered.increment()
                return Response(message: Message.assistant("no"))
            },
            session: Session(id: "sibling"), prompt: "go")
        let siblingResult = sibling.wait()
        try check04(siblingResult.state == "failed" &&
                    entered.value == 1 &&
                    failed.consumed["modelCalls"] == 1,
                    "failed dispatch never refunds sibling budget")
        failed.shutdown()
        tests += 1
    }
    do {
        let edited = try manager(registry, policies: [{ action in
            Decision(
                allowed: action.kind != "tool.invoke" ||
                    action.arguments?["text"] as? String == "hello",
                reason: "denied")
        }])
        let edit = try edited.launchAgent(
            parent: edited.root, tools: ["read"], model: oneTool04("read"),
            session: Session(id: "edit"), prompt: "go",
            onInterruptDecision: { _ in
                InterruptDecision(action: INTERRUPT_EDIT,
                                  arguments: ["text": "changed"])
            },
            interruptOn: ["read"])
        let editResult = edit.wait()
        try check04(Spec04FailureInfo.code(editResult.error) == "AGENT_POLICY_DENIED" &&
                    edited.consumed["toolCalls"] == 0,
                    "final child HITL edit reauthorized")
        edited.shutdown()
        tests += 1
    }
    do {
        let canceled = try manager(registry)
        canceled.pause()
        let queuedModel = oneTool04("read")
        let queued = try canceled.launchAgent(
            parent: canceled.root, tools: ["read"], model: queuedModel,
            session: Session(id: "queued"), prompt: "go")
        _ = canceled.cancel(queued.parent)
        canceled.resume()
        try check04(queued.wait().state == "cancelled" &&
                    queuedModel.calls == 0 &&
                    canceled.consumed["childRuns"] == 1,
                    "queued cancel has zero runner entries")
        canceled.shutdown()
        tests += 1
    }
    do {
        let running = try manager(registry)
        running.pause()
        var runningTask: Contract04Task?
        let task = try running.launchAgent(
            parent: running.root, tools: [],
            model: Spec04CallbackModel { _ in
                if let parent = runningTask?.parent {
                    _ = running.cancel(parent)
                }
                return Response(message: Message.assistant("remote completed"))
            },
            session: Session(id: "running"), prompt: "go")
        runningTask = task
        running.resume()
        let result = task.wait()
        try check04(result.state == "cancelled" &&
                    running.consumed["modelCalls"] == 1,
                    "running cancellation keeps dispatch debit")
        try check04(task.wait().state == "cancelled",
                    "single terminal result")
        running.shutdown()
        tests += 1
    }
    do {
        let running = try manager(registry, children: 4, models: 4, toolCalls: 0)
        let started = Spec04Gate()
        let release = Spec04Gate()
        let model = Spec04CallbackModel { _ in
            _ = started.complete("started")
            _ = release.wait()
            return Response(message: Message.assistant("late"))
        }
        let task = try running.launchAgent(
            parent: running.root, tools: [], model: model,
            session: Session(id: "running-deferred"), prompt: "go")
        started.wait()
        _ = running.cancel(task.parent)
        try check04(task.state == "running" && task.completed == nil,
                    "running cancel is not terminal before runner exit")
        release.complete("release")
        let result = task.wait()
        try check04(result.state == "cancelled" &&
                    result.result == nil && result.error == nil &&
                    running.consumed["modelCalls"] == 1,
                    "running cancel suppresses late result")
        running.shutdown()
        tests += 1
    }
    do {
        let capacity = try manager(
            registry, children: 4, models: 4, toolCalls: 0,
            queueCapacity: 1)
        let started = Spec04Gate()
        let release = Spec04Gate()
        let secondCalls = Spec04AtomicCounter()
        let thirdCalls = Spec04AtomicCounter()
        let first = try capacity.launchAgent(
            parent: capacity.root, tools: [],
            model: Spec04CallbackModel { _ in
                _ = started.complete("started")
                _ = release.wait()
                return Response(message: Message.assistant("first"))
            },
            session: Session(id: "capacity-first"), prompt: "go")
        started.wait()
        let second = try capacity.launchAgent(
            parent: capacity.root, tools: [],
            model: Spec04CallbackModel { _ in
                _ = secondCalls.increment()
                return Response(message: Message.assistant("second"))
            },
            session: Session(id: "capacity-second"), prompt: "go")
        _ = capacity.cancel(second.parent)
        try check04(second.wait().state == "cancelled",
                    "queued capacity cancel terminal")
        let third = try capacity.launchAgent(
            parent: capacity.root, tools: [],
            model: Spec04CallbackModel { _ in
                _ = thirdCalls.increment()
                return Response(message: Message.assistant("third"))
            },
            session: Session(id: "capacity-third"), prompt: "go")
        release.complete("release")
        let firstResult = first.wait()
        let thirdResult = third.wait()
        try check04(firstResult.state == "completed" &&
                    thirdResult.state == "completed" &&
                    secondCalls.value == 0 &&
                    capacity.consumed["childRuns"] == 3 &&
                    capacity.consumed["modelCalls"] == 2,
                    "queued cancel releases capacity without refund")
        _ = capacity.cancel(first.parent)
        let preserved = first.wait()
        try check04(preserved.state == "completed" &&
                    preserved.result?.output == "first",
                    "completed terminal snapshot preserved")
        capacity.shutdown()
        tests += 1
    }
    do {
        let concurrent = try manager(
            registry, children: 4, models: 4, toolCalls: 0, workers: 4)
        let enteredConcurrent = Spec04AtomicCounter()
        let finished = Spec04AtomicCounter()
        let lock = NSLock()
        var accepted: [Contract04Task] = []
        var refused = 0
        var unexpected: String?
        let gate = Spec04Gate()
        for index in 0..<24 {
            let thread = Thread {
                _ = gate.wait()
                do {
                    let task = try concurrent.launchAgent(
                        parent: concurrent.root, tools: [],
                        model: Spec04CallbackModel { _ in
                            _ = enteredConcurrent.increment()
                            return Response(message: Message.assistant("ok"))
                        },
                        session: Session(id: "parallel-\(index)"), prompt: "go")
                    lock.lock()
                    accepted.append(task)
                    lock.unlock()
                } catch {
                    let code = Spec04FailureInfo.code(error)
                    lock.lock()
                    if code == "AGENT_INVALID_OPTIONS" {
                        refused += 1
                    } else if unexpected == nil {
                        unexpected = "concurrent refusal code \(code ?? "nil")"
                    }
                    lock.unlock()
                }
                _ = finished.increment()
            }
            thread.start()
        }
        Thread.sleep(forTimeInterval: 0.05)
        gate.complete("go")
        try check04(waitUntil04(5.0) { finished.value == 24 },
                    "concurrent launch threads completed")
        try check04(unexpected == nil, unexpected ?? "")
        let outcomes = accepted.map { $0.wait() }
        try check04(accepted.count == 4 && refused == 20 &&
                    enteredConcurrent.value == 4 &&
                    outcomes.allSatisfy { $0.state == "completed" },
                    "atomic concurrent admission exact capacity accepted=\(accepted.count) refused=\(refused) entered=\(enteredConcurrent.value)")
        try equal04(concurrent.consumed,
                    ["childRuns": 4, "modelCalls": 4, "toolCalls": 0],
                    "no concurrent oversubscription")
        concurrent.shutdown()
        tests += 1
        print("SPEC04 real Agent tests=\(tests) concurrency=1 admitted=4 denied=20 passed")
        return tests
    }
}
