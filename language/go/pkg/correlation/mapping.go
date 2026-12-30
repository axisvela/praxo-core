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
	Issuer     string
	Namespace  string
	SubjectRef string
	TenantID   string
	Verified   bool
}

type EIDOVELAContextMapping struct {
	Profile        string `json:"profile"`
	Issuer         string `json:"issuer"`
	PrincipalRef   Ref    `json:"principalRef"`
	Namespace      string `json:"namespace"`
	RawTenantClaim string `json:"rawTenantClaim,omitempty"`
}

type SymbivelaRecord struct {
	Kind       string
	ApprovalID string
	DecisionID string
	ID         string
	Version    string
}

type RheovelaRecord struct {
	Kind     string
	ID       string
	StreamID string
}

type RheovelaMapping struct {
	Ref               Ref    `json:"ref"`
	OrderingAuthority string `json:"orderingAuthority"`
}

type AegivelaRecord struct {
	Kind    string
	ID      string
	Version string
	TraceID string
}

type AegivelaMapping struct {
	Ref Ref `json:"ref"`
}

type HarmovelaRecord struct {
	ID            string
	Source        string
	CorrelationID string
	CausationID   string
}

type HarmovelaMapping struct {
	EventRef       Ref          `json:"eventRef"`
	CorrelationRef *Ref         `json:"correlationRef,omitempty"`
	CausalLinks    []CausalLink `json:"causalLinks"`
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
	Kind string
	ID   string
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
	if record.SubjectRef == "" || record.SubjectRef != strings.TrimSpace(record.SubjectRef) || hasControl(record.SubjectRef) {
		return EIDOVELAContextMapping{}, invalid("EIDOVELA subjectRef must be a non-empty trimmed string")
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
	composite := record.Issuer + ":" + namespaceOrDash(namespace) + ":" + record.SubjectRef
	ref, err := MapRef("eidovela", "verifiedContext", composite, profile, record.Verified, false)
	if err != nil {
		return EIDOVELAContextMapping{}, err
	}
	result := EIDOVELAContextMapping{
		Profile: profile, Issuer: record.Issuer, PrincipalRef: ref, Namespace: namespace,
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
	switch record.Kind {
	case "approval":
		id := record.ApprovalID
		if id == "" {
			id = record.ID
		}
		return MapRef("symbivela", "approval", id, record.Version, false, false)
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
	switch record.Kind {
	case "process":
		id := record.StreamID
		if id == "" {
			id = record.ID
		}
		ref, err = MapRef("rheovela", "process", id, "", false, false)
	case "event":
		ref, err = MapRef("rheovela", "event", record.ID, "", false, false)
	default:
		return RheovelaMapping{}, invalid("unknown RHEOVELA mapping kind")
	}
	if err != nil {
		return RheovelaMapping{}, err
	}
	return RheovelaMapping{Ref: ref, OrderingAuthority: "rheovela"}, nil
}

func MapAegivelaRecord(record AegivelaRecord) (AegivelaMapping, error) {
	switch record.Kind {
	case "policyEvaluation", "policyDecision", "approval", "grant", "evidence":
	default:
		return AegivelaMapping{}, invalid("unknown AEGIVELA mapping kind")
	}
	ref, err := MapRef("aegivela", record.Kind, record.ID, record.Version, false, false)
	if err != nil {
		return AegivelaMapping{}, err
	}
	return AegivelaMapping{Ref: ref}, nil
}

func MapHarmovelaEnvelope(record HarmovelaRecord) (HarmovelaMapping, error) {
	if record.Source == "" || record.Source != strings.TrimSpace(record.Source) || hasControl(record.Source) {
		return HarmovelaMapping{}, invalid("harmovela source must be a non-empty trimmed string")
	}
	eventRef, err := MapRef("harmovela", "event", record.ID, "", false, false)
	if err != nil {
		return HarmovelaMapping{}, err
	}
	mapping := HarmovelaMapping{EventRef: eventRef, CausalLinks: []CausalLink{}}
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

func MapKelivelaRecord(record KelivelaRecord) (Ref, error) {
	switch record.Kind {
	case "sandbox":
		return MapRef("kelivela", "sandbox", record.ID, "", false, false)
	case "operation":
		return MapRef("kelivela", "operation", record.ID, "", false, false)
	default:
		return Ref{}, invalid("unknown Kelivela mapping kind")
	}
}
