//go:build !linux

package process

func fakeRlimitPayload() string { return "{}" }
