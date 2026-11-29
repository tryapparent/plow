package main

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"os/exec"
	"time"

	"github.com/grafana/grafana-plugin-sdk-go/backend"
)

func runPolicyWithin(ctx context.Context, path string, input any, timeout time.Duration) ([]byte, *backend.DataResponse) {
	body, err := json.Marshal(input)
	if err != nil {
		return nil, policyFailure(backend.StatusInternal, "Could not encode the policy input")
	}

	ctx, cancel := context.WithTimeout(ctx, timeout)
	defer cancel()
	stdout := &boundedOutput{}
	command := exec.CommandContext(ctx, path)
	command.WaitDelay = 250 * time.Millisecond
	command.Stdin = bytes.NewReader(body)
	command.Stdout = stdout
	if err := command.Run(); err != nil {
		switch {
		case errors.Is(ctx.Err(), context.DeadlineExceeded):
			return nil, policyFailure(backend.StatusTimeout, "Policy executable timed out")
		case errors.Is(ctx.Err(), context.Canceled):
			return nil, policyFailure(backend.StatusTimeout, "Policy execution was canceled")
		case stdout.exceeded:
			return nil, policyFailure(backend.StatusInternal, "Policy output exceeded 4 MiB")
		default:
			return nil, policyFailure(backend.StatusInternal, "Policy executable failed")
		}
	}

	return stdout.buffer.Bytes(), nil
}

type boundedOutput struct {
	buffer   bytes.Buffer
	exceeded bool
}

func (o *boundedOutput) Write(p []byte) (int, error) {
	if o.buffer.Len()+len(p) > maxResponseBytes {
		o.exceeded = true
		return 0, errors.New("policy output exceeds byte limit")
	}
	return o.buffer.Write(p)
}

func policyFailure(status backend.Status, message string) *backend.DataResponse {
	response := backend.ErrDataResponseWithSource(status, backend.ErrorSourcePlugin, message)
	return &response
}
