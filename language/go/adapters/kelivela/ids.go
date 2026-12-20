package kelivela

import (
	"crypto/rand"
	"encoding/hex"
)

func newKey(prefix string) string {
	data := make([]byte, 16)
	if _, err := rand.Read(data); err != nil {
		panic("kelivela: entropy source failed")
	}
	return prefix + "-" + hex.EncodeToString(data)
}
