package main

import (
	"bufio"
	"bytes"
	"context"
	"errors"
	"fmt"
	"io"
	"os/exec"
	"strings"
	"time"
)

type Command struct {
	Name   string
	Args   []string
	Log    io.Writer
	Stdin  string
	OnLine func(string)
	Quiet  bool
}

func (c Command) String() string { return strings.Join(append([]string{c.Name}, c.Args...), " ") }

type Runner interface {
	Run(ctx context.Context, c Command) (string, error)
}

type ExitError struct {
	Command string
	Code    int
	Detail  string
}

func (e *ExitError) Error() string {
	msg := fmt.Sprintf("%s exited with %d", e.Command, e.Code)
	if e.Detail != "" {
		msg += ": " + e.Detail
	}
	return msg
}

type execRunner struct{}

type lineWriter struct {
	partial []byte
	onLine  func(string)
}

func (w *lineWriter) Write(p []byte) (int, error) {
	w.partial = append(w.partial, p...)
	for {
		i := bytes.IndexByte(w.partial, '\n')
		if i < 0 {
			return len(p), nil
		}
		w.onLine(string(w.partial[:i]))
		w.partial = w.partial[i+1:]
	}
}

func lastLine(b []byte) string {
	var last string
	scanner := bufio.NewScanner(bytes.NewReader(b))
	scanner.Buffer(nil, 1<<20)
	for scanner.Scan() {
		if line := strings.TrimSpace(scanner.Text()); line != "" {
			last = line
		}
	}
	return last
}

func (execRunner) Run(ctx context.Context, c Command) (string, error) {
	cmd := exec.CommandContext(ctx, c.Name, c.Args...)
	cmd.WaitDelay = 5 * time.Second
	log := c.Log
	if log == nil {
		log = io.Discard
	}
	logf(log, "$ %s\n", c)
	if c.Stdin != "" {
		cmd.Stdin = strings.NewReader(c.Stdin)
	}
	var stdout, stderr bytes.Buffer
	outputs := []io.Writer{&stdout}
	if !c.Quiet {
		outputs = append(outputs, log)
	}
	if c.OnLine != nil {
		outputs = append(outputs, &lineWriter{onLine: c.OnLine})
	}
	cmd.Stdout = io.MultiWriter(outputs...)
	cmd.Stderr = io.MultiWriter(&stderr, log)
	err := cmd.Run()
	if !c.Quiet && stdout.Len() > 0 && !bytes.HasSuffix(stdout.Bytes(), []byte("\n")) {
		logf(log, "\n")
	}
	if exitErr, ok := errors.AsType[*exec.ExitError](err); ok {
		return stdout.String(), &ExitError{Command: c.Name, Code: exitErr.ExitCode(), Detail: lastLine(stderr.Bytes())}
	}
	if err != nil {
		return stdout.String(), fmt.Errorf("%s: %w", c.Name, err)
	}
	return stdout.String(), nil
}
