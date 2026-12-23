package agent

import (
	"crypto/sha256"
	"encoding/binary"
	"encoding/json"
	"strings"

	"github.com/axisvela/praxo-core-go/v2/pkg/model"
)

// SkillApproval is a host-owned approval binding for exact Skill content. The
// digest covers Name, Description, and Content using SkillDigest.
type SkillApproval struct {
	Name      string
	Principal string
	Source    string
	Digest    [32]byte
}

// SkillTrust controls whether provider Skills may enter system instructions.
// A nil trust treats every provider Skill as untrusted user data. Approvals
// are matched by exact name, non-empty principal/source, and content digest.
type SkillTrust struct {
	Approvals               []SkillApproval
	LegacyPromoteUnapproved bool
}

// SkillDigest returns the canonical SHA-256 content identity for a Skill.
func SkillDigest(skill Skill) [32]byte {
	hash := sha256.New()
	var length [8]byte
	for _, part := range []string{skill.Name, skill.Description, skill.Content} {
		binary.BigEndian.PutUint64(length[:], uint64(len(part)))
		_, _ = hash.Write(length[:])
		_, _ = hash.Write([]byte(part))
	}
	var digest [32]byte
	copy(digest[:], hash.Sum(nil))
	return digest
}

func cloneSkillTrust(trust *SkillTrust) *SkillTrust {
	if trust == nil {
		return nil
	}
	cloned := *trust
	cloned.Approvals = append([]SkillApproval(nil), trust.Approvals...)
	return &cloned
}

func approvedSkill(trust *SkillTrust, skill Skill) (SkillApproval, bool) {
	if trust == nil || skill.Name == "" {
		return SkillApproval{}, false
	}
	for _, approval := range trust.Approvals {
		if approval.Name != skill.Name ||
			strings.TrimSpace(approval.Principal) == "" ||
			strings.TrimSpace(approval.Source) == "" ||
			approval.Digest == [32]byte{} {
			continue
		}
		if approval.Digest == SkillDigest(skill) {
			return approval, true
		}
	}
	return SkillApproval{}, false
}

type skillDataSource struct {
	Format      string `json:"format"`
	Source      string `json:"source"`
	ID          string `json:"id"`
	Trust       string `json:"trust"`
	Description string `json:"description,omitempty"`
	Content     string `json:"content"`
}

func untrustedSkillMessage(skill Skill) model.Message {
	raw, _ := json.Marshal(skillDataSource{
		Format:      "praxo.skill-data/v1",
		Source:      "skills-provider",
		ID:          skill.Name,
		Trust:       "untrusted",
		Description: skill.Description,
		Content:     skill.Content,
	})
	return model.Message{Role: model.RoleUser, Content: string(raw)}
}
