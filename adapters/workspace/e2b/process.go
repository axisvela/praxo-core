package e2b

import (
	"encoding/base64"
	"encoding/binary"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"strings"

	"github.com/axisvela/praxo-core/v2/pkg/sandbox"
)

func connectFrame(payload any) ([]byte, error) {
	raw, err := json.Marshal(payload)
	if err != nil {
		return nil, err
	}
	frame := make([]byte, 5+len(raw))
	frame[0] = 0
	binary.BigEndian.PutUint32(frame[1:5], uint32(len(raw)))
	copy(frame[5:], raw)
	return frame, nil
}

func decodeProcess(reader io.Reader) (sandbox.Result, error) {
	result := sandbox.Result{}
	started := false
	ended := false
	var total int64
	var stdout strings.Builder
	var stderr strings.Builder
	for {
		header := make([]byte, 5)
		if _, err := io.ReadFull(reader, header); err != nil {
			if errors.Is(err, io.EOF) || errors.Is(err, io.ErrUnexpectedEOF) {
				break
			}
			return sandbox.Result{}, err
		}
		flags := header[0]
		length := int64(binary.BigEndian.Uint32(header[1:5]))
		if length > maxProcessFrame {
			return sandbox.Result{}, fmt.Errorf("e2b: process frame of %d bytes exceeds %d", length, maxProcessFrame)
		}
		if total+length > maxProcessOutput {
			return sandbox.Result{}, fmt.Errorf("e2b: process output exceeds %d bytes", maxProcessOutput)
		}
		total += length
		payload := make([]byte, length)
		if _, err := io.ReadFull(reader, payload); err != nil {
			return sandbox.Result{}, err
		}
		var message struct {
			Event *struct {
				Data *struct {
					Stdout string `json:"stdout"`
					Stderr string `json:"stderr"`
				} `json:"data"`
				End *struct {
					ExitCode int     `json:"exitCode"`
					Exited   bool    `json:"exited"`
					Error    *string `json:"error"`
				} `json:"end"`
			} `json:"event"`
			Error *struct {
				Code    string `json:"code"`
				Message string `json:"message"`
			} `json:"error"`
		}
		if err := json.Unmarshal(payload, &message); err != nil {
			return sandbox.Result{}, err
		}
		if message.Error != nil {
			return sandbox.Result{}, fmt.Errorf("e2b: %s: %s", message.Error.Code, message.Error.Message)
		}
		if message.Event != nil {
			if message.Event.Data != nil {
				text, err := decodeText(message.Event.Data.Stdout)
				if err != nil {
					return sandbox.Result{}, err
				}
				if stdout.Len()+len(text) > maxProcessOutput {
					return sandbox.Result{}, fmt.Errorf("e2b: stdout exceeds %d bytes", maxProcessOutput)
				}
				stdout.WriteString(text)
				text, err = decodeText(message.Event.Data.Stderr)
				if err != nil {
					return sandbox.Result{}, err
				}
				if stderr.Len()+len(text) > maxProcessOutput {
					return sandbox.Result{}, fmt.Errorf("e2b: stderr exceeds %d bytes", maxProcessOutput)
				}
				stderr.WriteString(text)
			}
			if message.Event.End != nil {
				started = true
				ended = true
				result.ExitCode = message.Event.End.ExitCode
				if message.Event.End.Error != nil {
					return sandbox.Result{}, fmt.Errorf("e2b: %s", *message.Event.End.Error)
				}
			}
		}
		if flags&2 != 0 {
			break
		}
	}
	if !started && !ended {
		return sandbox.Result{}, errors.New("e2b: process stream ended without a result")
	}
	result.Stdout = stdout.String()
	result.Stderr = stderr.String()
	return result, nil
}

func decodeText(value string) (string, error) {
	if value == "" {
		return "", nil
	}
	raw, err := base64.StdEncoding.DecodeString(value)
	if err != nil {
		return "", err
	}
	return string(raw), nil
}
