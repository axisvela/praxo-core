package openaicompat

import (
	"errors"
	"io"
)

const streamBudgetLimit int64 = 64 << 20

var errStreamTooLarge = errors.New("openaicompat: stream exceeds size limit")

type streamBudgetReader struct {
	reader io.Reader
	read   int64
}

func newStreamBudgetReader(reader io.Reader) *streamBudgetReader {
	return &streamBudgetReader{reader: reader}
}

func (r *streamBudgetReader) Read(p []byte) (int, error) {
	remaining := streamBudgetLimit + 1 - r.read
	if remaining <= 0 {
		return 0, errStreamTooLarge
	}
	if int64(len(p)) > remaining {
		p = p[:remaining]
	}
	n, err := r.reader.Read(p)
	r.read += int64(n)
	if r.read > streamBudgetLimit {
		return 0, errStreamTooLarge
	}
	return n, err
}
