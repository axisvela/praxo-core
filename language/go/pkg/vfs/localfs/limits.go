package localfs

import (
	"context"
	"fmt"
	"io"
	"os"
)

type Options struct {
	MaxReadBytes     int64
	MaxGrepFileBytes int64
	MaxResults       int
}

const (
	defaultMaxReadBytes     int64 = 8 << 20
	defaultMaxGrepFileBytes int64 = 1 << 20
	defaultMaxResults             = 1000
)

func (o Options) bounded() bool {
	return o.MaxReadBytes > 0 || o.MaxGrepFileBytes > 0 || o.MaxResults > 0
}

func (b *Backend) readFile(ctx context.Context, root *os.Root, name string, limit int64) ([]byte, error) {
	if err := ctx.Err(); err != nil {
		return nil, err
	}
	info, err := root.Stat(name)
	if err != nil {
		return nil, mapErr(err)
	}
	if !info.Mode().IsRegular() {
		return nil, fmt.Errorf("vfs/localfs: file %q is not regular", name)
	}
	if limit > 0 && info.Size() > limit {
		return nil, fmt.Errorf("vfs/localfs: file %q is %d bytes; limit is %d", name, info.Size(), limit)
	}
	file, err := openRead(root, name)
	if err != nil {
		return nil, mapErr(err)
	}
	defer file.Close()
	opened, err := file.Stat()
	if err != nil {
		return nil, mapErr(err)
	}
	if !opened.Mode().IsRegular() {
		return nil, fmt.Errorf("vfs/localfs: file %q is not regular", name)
	}
	data, err := readContent(ctx, file, limit)
	if err != nil {
		return nil, fmt.Errorf("vfs/localfs: read %q: %w", name, mapErr(err))
	}
	return data, nil
}

func readContent(ctx context.Context, source io.Reader, limit int64) ([]byte, error) {
	reader := contextReader{ctx: ctx, source: source}
	var input io.Reader = reader
	if limit > 0 {
		input = io.LimitReader(reader, limit)
	}
	data, err := io.ReadAll(input)
	if err != nil {
		return nil, err
	}
	if limit > 0 && int64(len(data)) == limit {
		var probe [1]byte
		n, err := io.ReadFull(reader, probe[:])
		if err != nil && err != io.EOF {
			return nil, err
		}
		if n > 0 {
			return nil, fmt.Errorf("file exceeds %d byte limit", limit)
		}
	}
	return data, ctx.Err()
}

type contextReader struct {
	ctx    context.Context
	source io.Reader
}

func (r contextReader) Read(p []byte) (int, error) {
	if err := r.ctx.Err(); err != nil {
		return 0, err
	}
	n, err := r.source.Read(p)
	if ctxErr := r.ctx.Err(); ctxErr != nil {
		return n, ctxErr
	}
	return n, err
}
