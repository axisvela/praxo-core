package correlation

import "strings"

var ProductTypes = map[string]map[string]string{
	"nomivela": {
		"registryAgent": RefTypeRegistryAgent,
		"namespace":     RefTypeNamespace,
		"instance":      RefTypeInstance,
		"evidence":      RefTypeExternal,
	},
	"eidovela": {
		"verifiedContext": RefTypePrincipal,
	},
	"symbivela": {
		"approval":      RefTypeApproval,
		"humanDecision": RefTypeHumanDecision,
	},
	"rheovela": {
		"process": RefTypeProcess,
		"event":   RefTypeEvent,
	},
	"aegivela": {
		"policyEvaluation": RefTypePolicyEvaluation,
		"policyDecision":   RefTypePolicyDecision,
		"approval":         RefTypeApproval,
		"grant":            RefTypeGrant,
		"evidence":         RefTypeExternal,
	},
	"harmovela": {
		"envelope": RefTypeCorrelation,
		"event":    RefTypeEvent,
	},
	"kelivela": {
		"sandbox":   RefTypeSandbox,
		"operation": RefTypeOperation,
	},
	"ontovela": {
		"twin":      RefTypeTwin,
		"assertion": RefTypeAssertion,
		"snapshot":  RefTypeSnapshot,
		"effect":    RefTypeEffect,
		"receipt":   RefTypeReceipt,
	},
}

type NomivelaEvidence struct {
	Source        string
	CorrelationID string
	ID            string
	Version       string
}

type EIDOVELAContext struct {
	Issuer        string
	Namespace     string
	SubjectRef    string
	TenantID      string
	Verified      bool
	AgentRef      string
	AgentID       string
	AgentClass    string
	RegistryClass string
	IdentityType  string
	AgentState    string
	IdentityState string
	AgentEpoch    int
	IdentityEpoch int
	Tokenable     *bool
	Instance      *EIDOVELAInstance
}

type EIDOVELAInstance struct {
	InstanceID              string
	AgentID                 string
	Namespace               string
	WorkloadRegistrationID  string
	WorkloadID              string
	ArtifactDigest          string
	AttestationRef          string
	LeaseExpiresAt          string
	State                   string
	Generation              int
	Tokenable               bool
}

type EIDOVELAContextMapping struct {
	Profile        string            `json:"profile"`
	Issuer         string            `json:"issuer"`
	PrincipalRef   *Ref              `json:"principalRef,omitempty"`
	Namespace      string            `json:"namespace"`
	RawTenantClaim string            `json:"rawTenantClaim,omitempty"`
	AgentRef       string            `json:"agentRef,omitempty"`
	AgentID        string            `json:"agentId,omitempty"`
	AgentClass     string            `json:"agentClass,omitempty"`
	RegistryClass  string            `json:"registryClass,omitempty"`
	IdentityType   string            `json:"identityType,omitempty"`
	AgentState     string            `json:"agentState,omitempty"`
	IdentityState  string            `json:"identityState,omitempty"`
	AgentEpoch     int               `json:"agentEpoch,omitempty"`
	IdentityEpoch  int               `json:"identityEpoch,omitempty"`
	Tokenable      *bool             `json:"tokenable,omitempty"`
	Instance       *EIDOVELAInstance `json:"instance,omitempty"`
	AuthorityRootRef string          `json:"authorityRootRef,omitempty"`
	SponsorRef       string          `json:"sponsorRef,omitempty"`
}

type SymbivelaRecord struct {
	Kind          string
	ApprovalID    string
	DecisionID    string
	ID            string
	Version       string
	SourceSystem  string
	SourceRef     string
	ContextDigest string
}

type RheovelaRecord struct {
	Kind         string
	ID           string
	StreamID     string
	WorkItemID   string
	Lamport      int
	LamportClock int
	WallTime     string
	Lease        *RheovelaLease
}

type RheovelaLease struct {
	Token        string
	FencingToken string
	FencingSnake string
}

type RheovelaMapping struct {
	Ref               Ref    `json:"ref"`
	OrderingAuthority string `json:"orderingAuthority"`
	WorkItemID        string `json:"workItemId,omitempty"`
	StreamID          string `json:"streamId,omitempty"`
	LamportClock      int    `json:"lamportClock,omitempty"`
	WallTime          string `json:"wallTime,omitempty"`
}

type AegivelaRecord struct {
	Kind               string
	ID                 string
	Version            string
	TraceID            string
	TraceIDCamel       string
	DecisionID         string
	EvaluationID       string
	PolicyEvaluationID string
}

type AegivelaMapping struct {
	Ref           Ref  `json:"ref"`
	EvaluationRef *Ref `json:"evaluationRef,omitempty"`
}

type HarmovelaDelivery struct {
	Mode     string
	Sequence *int
	Cursor   string
	Ack      *bool
}

type HarmovelaEvidence struct {
	Source string
	ID     string
}

type HarmovelaRecord struct {
	ID            string
	Source        string
	CorrelationID string
	CausationID   string
	Target        string
	Topic         string
	SessionID     string
	ConversationID string
	TaskID        string
	ParentTaskID  string
	Delivery      *HarmovelaDelivery
	SourceTrust   string
	EvidenceChain []HarmovelaEvidence
}

type HarmovelaMapping struct {
	EventRef       Ref                  `json:"eventRef"`
	CorrelationRef *Ref                 `json:"correlationRef,omitempty"`
	CausalLinks    []CausalLink         `json:"causalLinks"`
	Target         string               `json:"target,omitempty"`
	Topic          string               `json:"topic,omitempty"`
	SessionID      string               `json:"session_id,omitempty"`
	ConversationID string               `json:"conversation_id,omitempty"`
	TaskID         string               `json:"task_id,omitempty"`
	ParentTaskID   string               `json:"parent_task_id,omitempty"`
	SourceTrust    string               `json:"sourceTrust,omitempty"`
	EvidenceChain  []HarmovelaEvidence  `json:"evidenceChain,omitempty"`
}

type OntovelaAssertionRecord struct {
	ID             string
	Source         string
	StateKind      string
	BasisStatus    string
	SourceVerified bool
	SourceClass    string
	EvidenceRef    *Ref
}

type OntovelaAssertionMapping struct {
	AssertionRef Ref    `json:"assertionRef"`
	StateKind    string `json:"stateKind"`
	BasisStatus  string `json:"basisStatus"`
	EvidenceRef  *Ref   `json:"evidenceRef,omitempty"`
}

type OntovelaEffectRecord struct {
	EffectID       string
	AssertionID    string
	StateKind      string
	SourceVerified bool
	SourceClass    string
	EvidenceRef    *Ref
	TenantID       string
}

type OntovelaEffectMapping struct {
	EffectRef    Ref    `json:"effectRef"`
	AssertionRef Ref    `json:"assertionRef"`
	StateKind    string `json:"stateKind"`
	EvidenceRef  Ref    `json:"evidenceRef"`
}

type KelivelaRecord struct {
	Kind            string
	ID              string
	State           string
	StopEvidence    string
	EffectCertainty string
	ExitCode        *int
}

func MapRef(product, kind, id, version string, verified, trusted bool) (Ref, error) {
	mapping, ok := ProductTypes[product]
	if !ok {
		return Ref{}, invalid("unknown product: " + product)
	}
	coreType, ok := mapping[kind]
	if !ok {
		return Ref{}, invalid("unknown " + product + " mapping kind: " + kind)
	}
	ref := Ref{Source: product, Type: coreType, ID: id, Version: version, Verified: verified}
	return validateRef(ref, []string{coreType}, !trusted)
}

func MapNomivelaEvidence(record NomivelaEvidence) (Ref, error) {
	if record.Source == "" || record.Source != strings.TrimSpace(record.Source) || hasControl(record.Source) {
		return Ref{}, invalid("evidence source must be a non-empty trimmed string")
	}
	if record.CorrelationID == "" || record.CorrelationID != strings.TrimSpace(record.CorrelationID) || hasControl(record.CorrelationID) {
		return Ref{}, invalid("evidence correlationId must be a non-empty trimmed string")
	}
	evidenceID := record.ID
	if evidenceID == "" {
		evidenceID = record.Source + ":" + record.CorrelationID
	}
	return MapRef("nomivela", "evidence", evidenceID, record.Version, false, false)
}

func MapEIDOVELAContext(record EIDOVELAContext, profile string) (EIDOVELAContextMapping, error) {
	if profile != "v2" && profile != "v3" {
		return EIDOVELAContextMapping{}, invalid("EIDOVELA profile must be v2 or v3")
	}
	if record.Issuer == "" || record.Issuer != strings.TrimSpace(record.Issuer) || hasControl(record.Issuer) {
		return EIDOVELAContextMapping{}, invalid("EIDOVELA issuer must be a non-empty trimmed string")
	}
	if record.IdentityType != "" && record.IdentityType != "interactive" && record.IdentityType != "autonomous" && record.IdentityType != "digitalEmployee" {
		return EIDOVELAContextMapping{}, invalid("EIDOVELA identityType not in frozen enum")
	}
	namespace := ""
	if profile == "v3" {
		if record.TenantID != "" {
			return EIDOVELAContextMapping{}, invalid("EIDOVELA v3 uses namespace, not legacy tenant_id")
		}
		if record.Namespace == "" || record.Namespace != strings.TrimSpace(record.Namespace) || hasControl(record.Namespace) {
			return EIDOVELAContextMapping{}, invalid("EIDOVELA v3 namespace must be a non-empty trimmed string")
		}
		namespace = record.Namespace
	}
	if record.SubjectRef == "" {
		if profile != "v3" || record.IdentityType != "autonomous" || record.AgentID == "" {
			return EIDOVELAContextMapping{}, invalid("EIDOVELA verified context requires subjectRef unless autonomous v3")
		}
	} else if record.SubjectRef != strings.TrimSpace(record.SubjectRef) || hasControl(record.SubjectRef) {
		return EIDOVELAContextMapping{}, invalid("EIDOVELA subjectRef must be a non-empty trimmed string")
	}
	result := EIDOVELAContextMapping{Profile: profile, Issuer: record.Issuer, Namespace: namespace}
	if record.SubjectRef != "" {
		composite := record.Issuer + ":" + namespaceOrDash(namespace) + ":" + record.SubjectRef
		ref, err := MapRef("eidovela", "verifiedContext", composite, profile, record.Verified, false)
		if err != nil {
			return EIDOVELAContextMapping{}, err
		}
		result.PrincipalRef = &ref
	}
	result.AgentRef = record.AgentRef
	result.AgentID = record.AgentID
	result.RegistryClass = record.RegistryClass
	result.IdentityType = record.IdentityType
	result.AgentEpoch = record.AgentEpoch
	result.IdentityEpoch = record.IdentityEpoch
	result.Tokenable = record.Tokenable
	result.Instance = record.Instance
	if record.AgentClass != "" && record.AgentClass != "twin" && record.AgentClass != "service" && record.AgentClass != "ephemeral" {
		return EIDOVELAContextMapping{}, invalid("EIDOVELA agentClass not in frozen enum")
	}
	result.AgentClass = record.AgentClass
	if record.IdentityType == "autonomous" && record.SubjectRef != "" {
		return EIDOVELAContextMapping{}, invalid("EIDOVELA autonomous identity must not carry subjectRef")
	}
	if record.AgentState != "" && !containsString([]string{"draft", "registered", "approved", "active", "suspended", "retired"}, record.AgentState) {
		return EIDOVELAContextMapping{}, invalid("EIDOVELA agentState not in frozen enum")
	}
	if record.IdentityState != "" && !containsString([]string{"allocated", "bound", "active", "suspended", "revoked"}, record.IdentityState) {
		return EIDOVELAContextMapping{}, invalid("EIDOVELA identityState not in frozen enum")
	}
	result.AgentState = record.AgentState
	result.IdentityState = record.IdentityState
	if record.Instance != nil {
		if record.Instance.InstanceID == "" || record.Instance.AgentID == "" || record.Instance.State == "" ||
			!containsString([]string{"pending", "active", "quarantined", "terminated", "expired"}, record.Instance.State) ||
			record.Instance.Generation < 1 {
			return EIDOVELAContextMapping{}, invalid("EIDOVELA instance invalid")
		}
	}
	if profile == "v2" && record.TenantID != "" {
		if strings.TrimSpace(record.TenantID) == "" {
			return EIDOVELAContextMapping{}, invalid("EIDOVELA raw tenant_id invalid")
		}
		result.RawTenantClaim = record.TenantID
	}
	return result, nil
}

func namespaceOrDash(namespace string) string {
	if namespace == "" {
		return "-"
	}
	return namespace
}

func MapSymbivelaRecord(record SymbivelaRecord) (Ref, error) {
	source := "symbivela"
	if record.SourceSystem != "" {
		if record.SourceSystem != "aegivela" && record.SourceSystem != "symbivela" {
			return Ref{}, invalid("unknown SYMBIVELA source_system")
		}
		source = record.SourceSystem
	}
	switch record.Kind {
	case "approval":
		id := record.ApprovalID
		if source == "aegivela" && record.SourceRef != "" {
			id = record.SourceRef
		} else if id == "" {
			id = record.ID
		}
		return MapRef(source, "approval", id, record.Version, false, false)
	case "humanDecision":
		id := record.DecisionID
		if id == "" {
			id = record.ID
		}
		return MapRef("symbivela", "humanDecision", id, record.Version, false, false)
	default:
		return Ref{}, invalid("unknown SYMBIVELA mapping kind")
	}
}

func MapRheovelaRecord(record RheovelaRecord) (RheovelaMapping, error) {
	var ref Ref
	var err error
	result := RheovelaMapping{OrderingAuthority: "rheovela"}
	switch record.Kind {
	case "process", "workItem", "work_item":
		id := record.StreamID
		if id == "" {
			id = record.WorkItemID
		}
		if id == "" {
			id = record.ID
		}
		ref, err = MapRef("rheovela", "process", id, "", false, false)
		if record.Kind != "process" {
			result.WorkItemID = id
		}
		if record.LamportClock != 0 && record.Lamport != 0 && record.LamportClock != record.Lamport {
			return RheovelaMapping{}, invalid("RHEOVELA conflicting lamport fields")
		}
		if record.Lamport < 0 || record.LamportClock < 0 {
			return RheovelaMapping{}, invalid("RHEOVELA lamport must be non-negative")
		}
		if record.Lease != nil && record.Lease.FencingToken != "" && record.Lease.FencingSnake != "" && record.Lease.FencingToken != record.Lease.FencingSnake {
			return RheovelaMapping{}, invalid("RHEOVELA conflicting fencing token fields")
		}
	case "event":
		ref, err = MapRef("rheovela", "event", record.ID, "", false, false)
		if record.StreamID != "" {
			result.StreamID = record.StreamID
		}
		if record.LamportClock < 0 {
			return RheovelaMapping{}, invalid("RHEOVELA lamport_clock must be non-negative")
		}
		result.LamportClock = record.LamportClock
		result.WallTime = record.WallTime
	default:
		return RheovelaMapping{}, invalid("unknown RHEOVELA mapping kind")
	}
	if err != nil {
		return RheovelaMapping{}, err
	}
	result.Ref = ref
	return result, nil
}

func MapAegivelaRecord(record AegivelaRecord) (AegivelaMapping, error) {
	switch record.Kind {
	case "policyEvaluation", "policyDecision", "approval", "grant", "evidence":
	default:
		return AegivelaMapping{}, invalid("unknown AEGIVELA mapping kind")
	}
	if record.TraceID != "" && record.TraceIDCamel != "" && record.TraceID != record.TraceIDCamel {
		return AegivelaMapping{}, invalid("conflicting AEGIVELA trace_id/traceId")
	}
	if record.EvaluationID != "" && record.PolicyEvaluationID != "" && record.EvaluationID != record.PolicyEvaluationID {
		return AegivelaMapping{}, invalid("conflicting AEGIVELA evaluation id fields")
	}
	id := record.ID
	if record.Kind == "policyEvaluation" {
		if record.EvaluationID != "" {
			id = record.EvaluationID
		} else if record.PolicyEvaluationID != "" {
			id = record.PolicyEvaluationID
		}
	} else if record.DecisionID != "" {
		id = record.DecisionID
	}
	ref, err := MapRef("aegivela", record.Kind, id, record.Version, false, false)
	if err != nil {
		return AegivelaMapping{}, err
	}
	mapping := AegivelaMapping{Ref: ref}
	evaluationID := record.PolicyEvaluationID
	if evaluationID == "" {
		evaluationID = record.EvaluationID
	}
	if record.Kind == "policyDecision" && evaluationID != "" {
		evaluationRef, err := MapRef("aegivela", "policyEvaluation", evaluationID, "", false, false)
		if err != nil {
			return AegivelaMapping{}, err
		}
		mapping.EvaluationRef = &evaluationRef
	}
	return mapping, nil
}

func MapHarmovelaEnvelope(record HarmovelaRecord) (HarmovelaMapping, error) {
	if record.Source == "" || record.Source != strings.TrimSpace(record.Source) || hasControl(record.Source) {
		return HarmovelaMapping{}, invalid("harmovela source must be a non-empty trimmed string")
	}
	eventRef, err := MapRef("harmovela", "event", record.ID, "", false, false)
	if err != nil {
		return HarmovelaMapping{}, err
	}
	mapping := HarmovelaMapping{
		EventRef: eventRef, CausalLinks: []CausalLink{}, Target: record.Target, Topic: record.Topic,
		SessionID: record.SessionID, ConversationID: record.ConversationID, TaskID: record.TaskID,
		ParentTaskID: record.ParentTaskID, SourceTrust: record.SourceTrust, EvidenceChain: record.EvidenceChain,
	}
	if record.CorrelationID != "" {
		ref, err := MapRef("harmovela", "envelope", record.CorrelationID, "", false, false)
		if err != nil {
			return HarmovelaMapping{}, err
		}
		correlationRef := Ref{Source: "harmovela", Type: RefTypeCorrelation, ID: ref.ID, Verified: false}
		mapping.CorrelationRef = &correlationRef
	}
	if record.CausationID != "" {
		if record.CausationID != strings.TrimSpace(record.CausationID) || hasControl(record.CausationID) {
			return HarmovelaMapping{}, invalid("harmovela causation_id invalid")
		}
		mapping.CausalLinks = append(mapping.CausalLinks, CausalLink{
			Type:   EdgeTriggeredBy,
			Target: Ref{Source: "harmovela", Type: RefTypeEvent, ID: record.CausationID, Verified: false},
		})
	}
	if record.SourceTrust != "" && !containsString([]string{"verified", "attested", "unverified", "signed"}, record.SourceTrust) {
		return HarmovelaMapping{}, invalid("Harmovela source_trust not in frozen enum")
	}
	if record.Delivery != nil {
		if record.Delivery.Mode != "" && record.Delivery.Mode != "best_effort" && record.Delivery.Mode != "at_least_once" && record.Delivery.Mode != "replayable" {
			return HarmovelaMapping{}, invalid("Harmovela delivery.mode not in frozen enum")
		}
		if record.Delivery.Sequence != nil && *record.Delivery.Sequence < 0 {
			return HarmovelaMapping{}, invalid("Harmovela delivery.sequence must be non-negative")
		}
	}
	return mapping, nil
}

func validateObserved(sourceVerified bool, sourceClass string, evidenceRef *Ref, label string) error {
	if !sourceVerified {
		return invalid(label + ": observed state requires sourceVerified")
	}
	if sourceClass != "independent-observer" {
		return invalid(label + ": observed state requires independent-observer")
	}
	if evidenceRef == nil {
		return invalid(label + ": observed state requires evidenceRef")
	}
	if _, err := validateRef(*evidenceRef, nil, false); err != nil {
		return err
	}
	return nil
}

func MapOntovelaAssertion(record OntovelaAssertionRecord) (OntovelaAssertionMapping, error) {
	if record.ID == "" || record.Source == "" || record.Source != strings.TrimSpace(record.Source) {
		return OntovelaAssertionMapping{}, invalid("ONTOVELA assertion requires id and source")
	}
	if !containsString(WorldStateKinds, record.StateKind) {
		return OntovelaAssertionMapping{}, invalid("ONTOVELA stateKind not in frozen enum")
	}
	basis := record.BasisStatus
	if basis == "" {
		basis = BasisReady
	}
	if !containsString(WorldBasisStatuses, basis) {
		return OntovelaAssertionMapping{}, invalid("ONTOVELA basisStatus not in frozen enum")
	}
	if basis == BasisReady && !containsString(RealBasisAllowedKinds, record.StateKind) {
		return OntovelaAssertionMapping{}, invalid("ONTOVELA ready basis requires observed, reported or derived state")
	}
	if record.StateKind == WorldObserved {
		if err := validateObserved(record.SourceVerified, record.SourceClass, record.EvidenceRef, "ONTOVELA assertion"); err != nil {
			return OntovelaAssertionMapping{}, err
		}
	}
	ref, err := MapRef("ontovela", "assertion", record.ID, "", false, false)
	if err != nil {
		return OntovelaAssertionMapping{}, err
	}
	result := OntovelaAssertionMapping{AssertionRef: ref, StateKind: record.StateKind, BasisStatus: basis}
	if record.EvidenceRef != nil {
		evidence, err := validateRef(*record.EvidenceRef, nil, true)
		if err != nil {
			return OntovelaAssertionMapping{}, err
		}
		result.EvidenceRef = &evidence
	}
	return result, nil
}

func MapOntovelaEffect(record OntovelaEffectRecord) (OntovelaEffectMapping, error) {
	if record.EffectID == "" || record.EffectID != strings.TrimSpace(record.EffectID) || hasControl(record.EffectID) {
		return OntovelaEffectMapping{}, invalid("ONTOVELA effectId invalid")
	}
	if !containsString(WorldStateKinds, record.StateKind) {
		return OntovelaEffectMapping{}, invalid("ONTOVELA effect stateKind is required and must be in frozen enum")
	}
	if record.StateKind == WorldObserved {
		if err := validateObserved(record.SourceVerified, record.SourceClass, record.EvidenceRef, "ONTOVELA effect"); err != nil {
			return OntovelaEffectMapping{}, err
		}
	}
	if record.EvidenceRef == nil {
		return OntovelaEffectMapping{}, invalid("ONTOVELA effect requires evidenceRef")
	}
	evidence, err := validateRef(*record.EvidenceRef, nil, true)
	if err != nil {
		return OntovelaEffectMapping{}, err
	}
	effectRef, err := MapRef("ontovela", "effect", record.EffectID, "", false, false)
	if err != nil {
		return OntovelaEffectMapping{}, err
	}
	assertionID := record.AssertionID
	if assertionID == "" {
		assertionID = "effect:" + record.EffectID
	}
	assertionRef, err := MapRef("ontovela", "assertion", assertionID, "", false, false)
	if err != nil {
		return OntovelaEffectMapping{}, err
	}
	return OntovelaEffectMapping{
		EffectRef: effectRef, AssertionRef: assertionRef,
		StateKind: record.StateKind, EvidenceRef: evidence,
	}, nil
}

type KelivelaMapping struct {
	Ref              Ref    `json:"ref"`
	State            string `json:"state,omitempty"`
	StopEvidence     string `json:"stopEvidence,omitempty"`
	EffectCertainty  string `json:"effectCertainty,omitempty"`
	OutcomeUnknown   bool   `json:"outcomeUnknown,omitempty"`
	RetryAuthorized  *bool  `json:"retryAuthorized,omitempty"`
}

func MapKelivelaRecord(record KelivelaRecord) (Ref, error) {
	mapping, err := MapKelivelaRecordDetailed(record)
	if err != nil {
		return Ref{}, err
	}
	return mapping.Ref, nil
}

func MapKelivelaRecordDetailed(record KelivelaRecord) (KelivelaMapping, error) {
	var ref Ref
	var err error
	switch record.Kind {
	case "sandbox":
		ref, err = MapRef("kelivela", "sandbox", record.ID, "", false, false)
	case "operation":
		ref, err = MapRef("kelivela", "operation", record.ID, "", false, false)
	default:
		return KelivelaMapping{}, invalid("unknown Kelivela mapping kind")
	}
	if err != nil {
		return KelivelaMapping{}, err
	}
	mapping := KelivelaMapping{Ref: ref}
	if record.Kind != "operation" {
		return mapping, nil
	}
	if record.State != "" && !containsString([]string{"queued", "running", "cancel_requested", "outcome_unknown", "succeeded", "failed", "canceled"}, record.State) {
		return KelivelaMapping{}, invalid("Kelivela operation state not in frozen enum")
	}
	if record.EffectCertainty != "" && !containsString(EffectCertainties, record.EffectCertainty) {
		return KelivelaMapping{}, invalid("Kelivela effectCertainty not in frozen enum")
	}
	mapping.State = record.State
	mapping.StopEvidence = record.StopEvidence
	mapping.EffectCertainty = record.EffectCertainty
	if record.State != "" || record.StopEvidence != "" || record.EffectCertainty != "" {
		if mapping.EffectCertainty == "" {
			switch {
			case record.State == "queued" || (record.State == "canceled" && record.StopEvidence == "not_started"):
				mapping.EffectCertainty = EffectNotStarted
			case record.State == "succeeded" && record.ExitCode != nil && *record.ExitCode == 0:
				mapping.EffectCertainty = EffectCommitted
			case record.State == "outcome_unknown":
				mapping.EffectCertainty = EffectUnknown
			default:
				mapping.EffectCertainty = EffectUnknown
			}
		}
		if record.State == "outcome_unknown" && mapping.EffectCertainty != EffectUnknown {
			return KelivelaMapping{}, invalid("Kelivela outcome_unknown requires unknown effect certainty")
		}
		if record.State == "outcome_unknown" {
			mapping.OutcomeUnknown = true
		}
		if mapping.EffectCertainty == EffectUnknown {
			f := false
			mapping.RetryAuthorized = &f
		}
	}
	return mapping, nil
}
