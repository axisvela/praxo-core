package correlation

func StartRun(parent *Snapshot, runID, sessionID string, host HostContext) (Snapshot, error) {
	validatedRunID, err := ValidateID(runID)
	if err != nil {
		return Snapshot{}, err
	}
	scopeRef, err := hostRef(host.ScopeRef, []string{RefTypeScope})
	if err != nil {
		return Snapshot{}, err
	}
	correlationRef, err := hostRef(host.CorrelationRef, []string{RefTypeCorrelation})
	if err != nil {
		return Snapshot{}, err
	}
	sessionRef, err := hostRef(host.SessionRef, []string{RefTypeSession})
	if err != nil {
		return Snapshot{}, err
	}
	processRef, err := hostRef(host.ProcessRef, []string{RefTypeProcess})
	if err != nil {
		return Snapshot{}, err
	}
	result := Snapshot{RunID: validatedRunID, RootRunID: validatedRunID}
	if sessionID != "" {
		result.SessionID = sessionID
	}
	if parent != nil {
		validatedParent, err := ValidateSnapshot(*parent)
		if err != nil {
			return Snapshot{}, err
		}
		if validatedParent.RunID == "" {
			return Snapshot{}, invalid("parent run has no runId")
		}
		if validatedParent.RunID == validatedRunID {
			return Snapshot{}, invalid("spawn runId must differ from parent runId")
		}
		result = Snapshot{
			RunID: validatedRunID, RootRunID: validatedParent.RootRunID,
			ParentRunID: validatedParent.RunID,
		}
		if result.RootRunID == "" {
			result.RootRunID = validatedParent.RunID
		}
		result.ScopeRef = cloneRef(validatedParent.ScopeRef)
		result.CorrelationRef = cloneRef(validatedParent.CorrelationRef)
		result.ProcessRef = cloneRef(validatedParent.ProcessRef)
		result.SessionRef = cloneRef(validatedParent.SessionRef)
		if sessionID != "" {
			result.SessionID = sessionID
		} else {
			result.SessionID = validatedParent.SessionID
		}
	}
	if scopeRef != nil {
		result.ScopeRef = scopeRef
	}
	if correlationRef != nil {
		result.CorrelationRef = correlationRef
	}
	if sessionRef != nil {
		result.SessionRef = sessionRef
	}
	if processRef != nil {
		result.ProcessRef = processRef
	}
	return ValidateSnapshot(result)
}

func hostRef(ref *Ref, allowed []string) (*Ref, error) {
	if ref == nil {
		return nil, nil
	}
	validated, err := validateRef(*ref, allowed, false)
	if err != nil {
		return nil, err
	}
	return &validated, nil
}

func StartAction(snapshot Snapshot, actionID string) (Snapshot, error) {
	result, err := ValidateSnapshot(snapshot)
	if err != nil {
		return Snapshot{}, err
	}
	result.ActionID = actionID
	result.AttemptID = ""
	return ValidateSnapshot(result)
}

func StartAttempt(snapshot Snapshot, attemptID string) (Snapshot, error) {
	result, err := ValidateSnapshot(snapshot)
	if err != nil {
		return Snapshot{}, err
	}
	if result.ActionID == "" {
		return Snapshot{}, invalid("attempt requires actionId")
	}
	if attemptID == "" || attemptID == result.AttemptID {
		return Snapshot{}, invalid("attemptId must be fresh per dispatch")
	}
	if _, err := ValidateID(attemptID); err != nil {
		return Snapshot{}, err
	}
	result.AttemptID = attemptID
	return ValidateSnapshot(result)
}

func AuthorizeRetry(input RetryInput) (RetryDecision, error) {
	if !containsString(EffectCertainties, input.EffectCertainty) {
		return RetryDecision{}, invalid("unknown effectCertainty")
	}
	if input.EffectCertainty == EffectCommitted {
		return RetryDecision{AllowRetry: false, Reason: "committed-effect"}, nil
	}
	if input.EffectCertainty == EffectNotStarted || input.EffectCertainty == EffectProvenNoEffect {
		return RetryDecision{AllowRetry: true, Reason: "no-effect-evidence"}, nil
	}
	if input.Reconciled && input.EffectConfirmedAbsent {
		return RetryDecision{AllowRetry: true, Reason: "reconciled-absent"}, nil
	}
	if input.Idempotent && input.HasIdempotencyKey {
		return RetryDecision{AllowRetry: true, Reason: "idempotency-key"}, nil
	}
	return RetryDecision{AllowRetry: false, Reason: "unknown-effect-no-idempotency"}, nil
}

func ResumeRun(previous Snapshot, newRunID string, checkpointRef *Ref, relation string, hostScopeRef *Ref) (Snapshot, error) {
	previous, err := ValidateSnapshot(previous)
	if err != nil {
		return Snapshot{}, err
	}
	if previous.RunID == "" {
		return Snapshot{}, invalid("previous run has no runId")
	}
	if _, err := ValidateID(newRunID); err != nil {
		return Snapshot{}, err
	}
	if newRunID == previous.RunID {
		return Snapshot{}, invalid("resume must mint a new runId")
	}
	if relation == "" {
		relation = EdgeResumeOf
	}
	if relation != EdgeResumeOf && relation != EdgeRetryOf {
		return Snapshot{}, invalid("resume relation must be resume-of or retry-of")
	}
	result := Snapshot{
		RunID: newRunID, RootRunID: newRunID,
		SessionID: previous.SessionID,
		CausalLinks: []CausalLink{{
			Type:   relation,
			Target: Ref{Source: "praxo-core", Type: RefTypeRun, ID: previous.RunID, Verified: true},
		}},
	}
	if previous.CorrelationRef != nil {
		copied := *previous.CorrelationRef
		result.CorrelationRef = &copied
	}
	if previous.ProcessRef != nil {
		copied := *previous.ProcessRef
		result.ProcessRef = &copied
	}
	if checkpointRef != nil {
		cref, err := validateRef(*checkpointRef, []string{RefTypeCheckpoint}, false)
		if err != nil {
			return Snapshot{}, err
		}
		result.CheckpointRef = &cref
		result.CausalLinks = append(result.CausalLinks, CausalLink{Type: relation, Target: cref})
	}
	if hostScopeRef != nil {
		sref, err := validateRef(*hostScopeRef, []string{RefTypeScope}, false)
		if err != nil {
			return Snapshot{}, err
		}
		result.ScopeRef = &sref
	}
	return ValidateSnapshot(result)
}

func AddCausalLink(snapshot Snapshot, link CausalLink, untrusted bool) (Snapshot, error) {
	result, err := ValidateSnapshot(snapshot)
	if err != nil {
		return Snapshot{}, err
	}
	item, err := validateLink(link, untrusted)
	if err != nil {
		return Snapshot{}, err
	}
	key := linkKey(item)
	for _, existing := range result.CausalLinks {
		if linkKey(existing) == key {
			return ValidateSnapshot(result)
		}
	}
	if len(result.CausalLinks) >= MaxCausalLinks {
		return Snapshot{}, invalid("causalLinks limit reached")
	}
	result.CausalLinks = append(append([]CausalLink(nil), result.CausalLinks...), item)
	return ValidateSnapshot(result)
}

func AddDomainRef(snapshot Snapshot, ref Ref, untrusted bool) (Snapshot, error) {
	result, err := ValidateSnapshot(snapshot)
	if err != nil {
		return Snapshot{}, err
	}
	item, err := validateRef(ref, nil, untrusted)
	if err != nil {
		return Snapshot{}, err
	}
	key := refKey(item)
	for index, existing := range result.DomainRefs {
		if refKey(existing) == key {
			result.DomainRefs = append([]Ref(nil), result.DomainRefs...)
			result.DomainRefs[index].Verified = existing.Verified && item.Verified
			return ValidateSnapshot(result)
		}
	}
	if len(result.DomainRefs) >= MaxDomainRefs {
		return Snapshot{}, invalid("domainRefs limit reached")
	}
	result.DomainRefs = append(append([]Ref(nil), result.DomainRefs...), item)
	return ValidateSnapshot(result)
}

func mergeRefPair(a, b Ref) Ref {
	merged := b
	merged.Verified = a.Verified && b.Verified
	return merged
}

func ResolveContext(explicit, ambient *Snapshot, untrustedExplicit bool) (Snapshot, error) {
	if explicit == nil && ambient == nil {
		return Snapshot{}, invalid("no context provided")
	}
	var a, e *Snapshot
	if ambient != nil {
		validated, err := ValidateSnapshot(*ambient)
		if err != nil {
			return Snapshot{}, err
		}
		a = &validated
	}
	if explicit != nil {
		validated, err := validateSnapshot(*explicit, untrustedExplicit)
		if err != nil {
			return Snapshot{}, err
		}
		e = &validated
	}
	if e == nil {
		return cloneSnapshot(*a), nil
	}
	if a == nil {
		return cloneSnapshot(*e), nil
	}
	stringFields := []struct {
		name string
		a, e string
	}{
		{"runId", a.RunID, e.RunID},
		{"rootRunId", a.RootRunID, e.RootRunID},
		{"sessionId", a.SessionID, e.SessionID},
		{"parentRunId", a.ParentRunID, e.ParentRunID},
	}
	for _, field := range stringFields {
		if field.a != "" && field.e != "" && field.a != field.e {
			return Snapshot{}, conflict("explicit and ambient disagree on " + field.name)
		}
	}
	refFields := []struct {
		name string
		a, e *Ref
	}{
		{"scopeRef", a.ScopeRef, e.ScopeRef},
		{"correlationRef", a.CorrelationRef, e.CorrelationRef},
		{"sessionRef", a.SessionRef, e.SessionRef},
		{"processRef", a.ProcessRef, e.ProcessRef},
		{"checkpointRef", a.CheckpointRef, e.CheckpointRef},
	}
	for _, field := range refFields {
		if field.a != nil && field.e != nil && refKey(*field.a) != refKey(*field.e) {
			return Snapshot{}, conflict("explicit and ambient disagree on " + field.name)
		}
	}
	merged := cloneSnapshot(*a)
	if merged.RunID == "" {
		merged.RunID = e.RunID
	}
	if merged.RootRunID == "" {
		merged.RootRunID = e.RootRunID
	}
	if merged.SessionID == "" {
		merged.SessionID = e.SessionID
	}
	if merged.ParentRunID == "" {
		merged.ParentRunID = e.ParentRunID
	}
	if e.ActionID != "" {
		merged.ActionID = e.ActionID
	}
	if e.AttemptID != "" {
		merged.AttemptID = e.AttemptID
	}
	mergeRefs := []struct {
		a, e   *Ref
		target **Ref
	}{
		{a.ScopeRef, e.ScopeRef, &merged.ScopeRef},
		{a.CorrelationRef, e.CorrelationRef, &merged.CorrelationRef},
		{a.SessionRef, e.SessionRef, &merged.SessionRef},
		{a.ProcessRef, e.ProcessRef, &merged.ProcessRef},
		{a.CheckpointRef, e.CheckpointRef, &merged.CheckpointRef},
	}
	for _, field := range mergeRefs {
		switch {
		case field.a != nil && field.e != nil:
			item := mergeRefPair(*field.a, *field.e)
			*field.target = &item
		case field.e != nil:
			item := *field.e
			*field.target = &item
		}
	}
	domain := map[refKeyValue]Ref{}
	order := []refKeyValue{}
	for _, ref := range a.DomainRefs {
		key := refKey(ref)
		if _, ok := domain[key]; !ok {
			order = append(order, key)
		}
		domain[key] = ref
	}
	for _, ref := range e.DomainRefs {
		key := refKey(ref)
		if existing, ok := domain[key]; ok {
			existing.Verified = existing.Verified || ref.Verified
			domain[key] = existing
		} else {
			order = append(order, key)
			domain[key] = ref
		}
	}
	if len(order) > 0 {
		merged.DomainRefs = nil
		for _, key := range order {
			merged.DomainRefs = append(merged.DomainRefs, domain[key])
		}
	}
	links := map[linkKeyValue]CausalLink{}
	linkOrder := []linkKeyValue{}
	for _, link := range append(append([]CausalLink(nil), a.CausalLinks...), e.CausalLinks...) {
		key := linkKey(link)
		if _, ok := links[key]; !ok {
			linkOrder = append(linkOrder, key)
		}
		links[key] = link
	}
	if len(linkOrder) > 0 {
		merged.CausalLinks = nil
		for _, key := range linkOrder {
			merged.CausalLinks = append(merged.CausalLinks, links[key])
		}
	}
	return ValidateSnapshot(merged)
}
