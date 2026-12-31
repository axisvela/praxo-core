import Foundation

extension CorrelationProfile {
    public static func validateSnapshot(_ snapshot: CorrelationSnapshot,
                                        untrusted: Bool = false) throws -> CorrelationSnapshot {
        snapshotFromValidated(try validateJSON(snapshot.toJSON(), untrusted: untrusted))
    }

    static func hostRef(_ ref: CorrelationRef?, type: String) throws -> CorrelationRef? {
        guard let ref = ref else { return nil }
        return try validateRef(ref.toJSON(), allowedTypes: [type], untrusted: false)
    }

    public static func startRun(parent: CorrelationSnapshot?,
                                runId: String,
                                sessionId: String? = nil,
                                host: CorrelationHostContext = CorrelationHostContext()) throws
        -> CorrelationSnapshot {
        let validatedRunId = try validID(runId)
        let scopeRef = try hostRef(host.scopeRef, type: "scope")
        let correlationRef = try hostRef(host.correlationRef, type: "correlation")
        let sessionRef = try hostRef(host.sessionRef, type: "session")
        let processRef = try hostRef(host.processRef, type: "process")
        var result = CorrelationSnapshot(runId: validatedRunId, rootRunId: validatedRunId)
        if let sessionId = sessionId { result.sessionId = sessionId }
        if let parent = parent {
            let validatedParent = try validateSnapshot(parent)
            guard let parentRunId = validatedParent.runId else {
                throw invalid("parent run has no runId")
            }
            if parentRunId == validatedRunId {
                throw invalid("spawn runId must differ from parent runId")
            }
            let root = (validatedParent.rootRunId?.isEmpty == false)
                ? validatedParent.rootRunId! : parentRunId
            var child = CorrelationSnapshot(runId: validatedRunId, rootRunId: root,
                                            parentRunId: parentRunId)
            child.scopeRef = validatedParent.scopeRef
            child.correlationRef = validatedParent.correlationRef
            child.processRef = validatedParent.processRef
            child.sessionRef = validatedParent.sessionRef
            if let sessionId = sessionId {
                child.sessionId = sessionId
            } else if let inherited = validatedParent.sessionId {
                child.sessionId = inherited
            }
            result = child
        }
        if let scopeRef = scopeRef { result.scopeRef = scopeRef }
        if let correlationRef = correlationRef { result.correlationRef = correlationRef }
        if let sessionRef = sessionRef { result.sessionRef = sessionRef }
        if let processRef = processRef { result.processRef = processRef }
        return try validateSnapshot(result)
    }

    public static func startAction(_ snapshot: CorrelationSnapshot,
                                   actionId: String) throws -> CorrelationSnapshot {
        var result = try validateSnapshot(snapshot)
        result.actionId = try validID(actionId)
        result.attemptId = nil
        return try validateSnapshot(result)
    }

    public static func startAttempt(_ snapshot: CorrelationSnapshot,
                                    attemptId: String) throws -> CorrelationSnapshot {
        var result = try validateSnapshot(snapshot)
        guard let actionId = result.actionId, !actionId.isEmpty else {
            throw invalid("attempt requires actionId")
        }
        let validatedAttempt = try validID(attemptId)
        if validatedAttempt == result.attemptId {
            throw invalid("attemptId must be fresh per dispatch")
        }
        result.attemptId = validatedAttempt
        return try validateSnapshot(result)
    }

    public static func authorizeRetry(_ input: CorrelationRetryInput) throws
        -> CorrelationRetryDecision {
        guard effectCertainties.contains(input.effectCertainty) else {
            throw invalid("unknown effectCertainty")
        }
        if input.effectCertainty == "committed" {
            return CorrelationRetryDecision(allowRetry: false, reason: "committed-effect")
        }
        if input.effectCertainty == "not-started" ||
            input.effectCertainty == "proven-no-effect" {
            return CorrelationRetryDecision(allowRetry: true, reason: "no-effect-evidence")
        }
        if input.reconciled && input.effectConfirmedAbsent {
            return CorrelationRetryDecision(allowRetry: true, reason: "reconciled-absent")
        }
        if input.idempotent && input.hasIdempotencyKey {
            return CorrelationRetryDecision(allowRetry: true, reason: "idempotency-key")
        }
        return CorrelationRetryDecision(allowRetry: false,
                                        reason: "unknown-effect-no-idempotency")
    }

    public static func resumeRun(previous: CorrelationSnapshot,
                                 newRunId: String,
                                 checkpointRef: CorrelationRef? = nil,
                                 relation: String = "resume-of",
                                 hostScopeRef: CorrelationRef? = nil) throws
        -> CorrelationSnapshot {
        let prior = try validateSnapshot(previous)
        guard let priorRunId = prior.runId else {
            throw invalid("previous run has no runId")
        }
        let validatedRunId = try validID(newRunId)
        if validatedRunId == priorRunId {
            throw invalid("resume must mint a new runId")
        }
        if relation != "resume-of" && relation != "retry-of" {
            throw invalid("resume relation must be resume-of or retry-of")
        }
        let priorTarget = CorrelationRef(source: "praxo-core", type: "run",
                                         id: priorRunId, version: nil, verified: true)
        var result = CorrelationSnapshot(
            runId: validatedRunId, rootRunId: validatedRunId,
            sessionId: prior.sessionId,
            correlationRef: prior.correlationRef,
            processRef: prior.processRef,
            causalLinks: [CorrelationCausalLink(type: relation, target: priorTarget)]
        )
        if let checkpointRef = checkpointRef {
            let cref = try validateRef(checkpointRef.toJSON(),
                                       allowedTypes: ["checkpoint"], untrusted: false)
            result.checkpointRef = cref
            result.causalLinks.append(CorrelationCausalLink(type: relation, target: cref))
        }
        if let hostScopeRef = hostScopeRef {
            result.scopeRef = try validateRef(hostScopeRef.toJSON(),
                                              allowedTypes: ["scope"], untrusted: false)
        }
        return try validateSnapshot(result)
    }

    public static func addCausalLink(_ snapshot: CorrelationSnapshot,
                                     link: CorrelationCausalLink,
                                     untrusted: Bool = false) throws -> CorrelationSnapshot {
        var result = try validateSnapshot(snapshot)
        let item = try validateLink(link.toJSON(), untrusted: untrusted)
        let key = linkKey(item)
        if result.causalLinks.contains(where: { linkKey($0) == key }) {
            return try validateSnapshot(result)
        }
        if result.causalLinks.count >= maxCausalLinks {
            throw invalid("causalLinks limit reached")
        }
        result.causalLinks.append(item)
        return try validateSnapshot(result)
    }

    public static func addDomainRef(_ snapshot: CorrelationSnapshot,
                                    ref: CorrelationRef,
                                    untrusted: Bool = false) throws -> CorrelationSnapshot {
        var result = try validateSnapshot(snapshot)
        let item = try validateRef(ref.toJSON(), allowedTypes: nil, untrusted: untrusted)
        let key = refKey(item)
        if let index = result.domainRefs.firstIndex(where: { refKey($0) == key }) {
            result.domainRefs[index].verified =
                result.domainRefs[index].verified && item.verified
            return try validateSnapshot(result)
        }
        if result.domainRefs.count >= maxDomainRefs {
            throw invalid("domainRefs limit reached")
        }
        result.domainRefs.append(item)
        return try validateSnapshot(result)
    }

    public static func resolveContext(explicit: CorrelationSnapshot?,
                                      ambient: CorrelationSnapshot?,
                                      untrustedExplicit: Bool = false) throws
        -> CorrelationSnapshot {
        if explicit == nil && ambient == nil {
            throw invalid("no context provided")
        }
        let a = try ambient.map { try validateSnapshot($0) }
        let e = try explicit.map { try validateSnapshot($0, untrusted: untrustedExplicit) }
        if e == nil { return a! }
        if a == nil { return e! }
        let ambientSnapshot = a!
        let explicitSnapshot = e!
        let stringFields: [(String, String?, String?)] = [
            ("runId", ambientSnapshot.runId, explicitSnapshot.runId),
            ("rootRunId", ambientSnapshot.rootRunId, explicitSnapshot.rootRunId),
            ("sessionId", ambientSnapshot.sessionId, explicitSnapshot.sessionId),
            ("parentRunId", ambientSnapshot.parentRunId, explicitSnapshot.parentRunId),
        ]
        for (name, left, right) in stringFields {
            if let left = left, let right = right, !left.isEmpty, !right.isEmpty,
               left != right {
                throw conflict("explicit and ambient disagree on \(name)")
            }
        }
        let refFields: [(String, CorrelationRef?, CorrelationRef?)] = [
            ("scopeRef", ambientSnapshot.scopeRef, explicitSnapshot.scopeRef),
            ("correlationRef", ambientSnapshot.correlationRef, explicitSnapshot.correlationRef),
            ("sessionRef", ambientSnapshot.sessionRef, explicitSnapshot.sessionRef),
            ("processRef", ambientSnapshot.processRef, explicitSnapshot.processRef),
            ("checkpointRef", ambientSnapshot.checkpointRef, explicitSnapshot.checkpointRef),
        ]
        for (name, left, right) in refFields {
            if let left = left, let right = right, refKey(left) != refKey(right) {
                throw conflict("explicit and ambient disagree on \(name)")
            }
        }
        var merged = ambientSnapshot
        merged.runId = ambientSnapshot.runId ?? explicitSnapshot.runId
        merged.rootRunId = ambientSnapshot.rootRunId ?? explicitSnapshot.rootRunId
        merged.sessionId = ambientSnapshot.sessionId ?? explicitSnapshot.sessionId
        merged.parentRunId = ambientSnapshot.parentRunId ?? explicitSnapshot.parentRunId
        if let actionId = explicitSnapshot.actionId { merged.actionId = actionId }
        if let attemptId = explicitSnapshot.attemptId { merged.attemptId = attemptId }
        func mergePair(_ left: CorrelationRef?, _ right: CorrelationRef?) -> CorrelationRef? {
            if let left = left, let right = right {
                var item = right
                item.verified = left.verified && right.verified
                return item
            }
            return right ?? left
        }
        merged.scopeRef = mergePair(ambientSnapshot.scopeRef, explicitSnapshot.scopeRef)
        merged.correlationRef = mergePair(ambientSnapshot.correlationRef,
                                          explicitSnapshot.correlationRef)
        merged.sessionRef = mergePair(ambientSnapshot.sessionRef,
                                      explicitSnapshot.sessionRef)
        merged.processRef = mergePair(ambientSnapshot.processRef,
                                      explicitSnapshot.processRef)
        merged.checkpointRef = mergePair(ambientSnapshot.checkpointRef,
                                         explicitSnapshot.checkpointRef)
        var domainKeys: [CorrelationRefKey] = []
        var domainMap: [CorrelationRefKey: CorrelationRef] = [:]
        for ref in ambientSnapshot.domainRefs {
            let key = refKey(ref)
            if domainMap[key] == nil { domainKeys.append(key) }
            domainMap[key] = ref
        }
        for ref in explicitSnapshot.domainRefs {
            let key = refKey(ref)
            if var existing = domainMap[key] {
                existing.verified = existing.verified || ref.verified
                domainMap[key] = existing
            } else {
                domainKeys.append(key)
                domainMap[key] = ref
            }
        }
        merged.domainRefs = domainKeys.map { domainMap[$0]! }
        var linkKeys: [CorrelationLinkKey] = []
        var linkMap: [CorrelationLinkKey: CorrelationCausalLink] = [:]
        for link in ambientSnapshot.causalLinks + explicitSnapshot.causalLinks {
            let key = linkKey(link)
            if linkMap[key] == nil { linkKeys.append(key) }
            linkMap[key] = link
        }
        merged.causalLinks = linkKeys.map { linkMap[$0]! }
        return try validateSnapshot(merged)
    }

    public static func project(_ snapshot: CorrelationSnapshot,
                               includeScopeRef: Bool = false,
                               includeDomainRefs: Bool = false) throws -> [String: Any] {
        let snap = try validateSnapshot(snapshot)
        var result: [String: Any] = ["specVersion": specVersion]
        if let runId = snap.runId { result["runId"] = runId }
        if let rootRunId = snap.rootRunId { result["rootRunId"] = rootRunId }
        if let parentRunId = snap.parentRunId { result["parentRunId"] = parentRunId }
        if let actionId = snap.actionId { result["actionId"] = actionId }
        if let attemptId = snap.attemptId { result["attemptId"] = attemptId }
        if let sessionId = snap.sessionId { result["sessionId"] = sessionId }
        if let ref = snap.correlationRef { result["correlationRef"] = projectRef(ref) }
        if let ref = snap.sessionRef { result["sessionRef"] = projectRef(ref) }
        if let ref = snap.processRef { result["processRef"] = projectRef(ref) }
        if let ref = snap.checkpointRef { result["checkpointRef"] = projectRef(ref) }
        if includeScopeRef, let ref = snap.scopeRef { result["scopeRef"] = projectRef(ref) }
        if includeDomainRefs, !snap.domainRefs.isEmpty {
            result["domainRefs"] = snap.domainRefs.map { projectRef($0) as Any }
        }
        if !snap.causalLinks.isEmpty {
            result["causalLinks"] = snap.causalLinks.map {
                $0.toJSON(includeVerified: false) as Any
            }
        }
        return result
    }
}
