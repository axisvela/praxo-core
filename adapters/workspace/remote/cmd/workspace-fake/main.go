package main

import (
	"context"
	"flag"
	"fmt"
	"log"
	"net"
	"net/http"
	"os"
	"strings"
	"time"

	"github.com/axisvela/praxo-core/adapters/workspace/remote"
)

type echoBackend struct{}

func (echoBackend) Execute(_ context.Context, req remote.ExecRequest) (remote.ExecResult, error) {
	return remote.ExecResult{ExitCode: 0, Stdout: strings.Join(req.Argv, " ")}, nil
}

func (echoBackend) Stop(context.Context, string, string) (bool, error) {
	return true, nil
}

func main() {
	addr := flag.String("addr", "127.0.0.1:8787", "listen address; use port 0 for an ephemeral port")
	token := flag.String("token", "test-token", "bearer token for the reference principal")
	principal := flag.String("principal", "alice", "principal assigned to the token")
	flag.Parse()
	if *token == "" {
		fmt.Fprintln(os.Stderr, "token must not be empty")
		os.Exit(2)
	}

	service := remote.NewService(echoBackend{})
	handler := remote.NewHandler(service, remote.NewBearerAuthenticator(map[string]remote.Principal{
		*token: remote.Principal(*principal),
	}))
	listener, err := net.Listen("tcp", *addr)
	if err != nil {
		log.Fatal(err)
	}
	server := &http.Server{
		Handler:           handler,
		ReadHeaderTimeout: 5 * time.Second,
	}
	log.Printf("reference workspace listening on http://%s protocol=%s principal=%s", listener.Addr(), remote.ProtocolVersion, *principal)
	if err := server.Serve(listener); err != nil && err != http.ErrServerClosed {
		log.Fatal(err)
	}
}
