package main

import (
	"bytes"
	"context"
	"errors"
	"slices"
	"strings"
	"testing"
)

func TestExecRunner(t *testing.T) {
	var log bytes.Buffer
	var lines []string
	out, err := execRunner{}.Run(context.Background(), Command{
		Name:   "sh",
		Args:   []string{"-c", "echo first; echo second; echo warning >&2; echo broken >&2; exit 3"},
		Log:    &log,
		OnLine: func(l string) { lines = append(lines, l) },
	})
	if out != "first\nsecond\n" {
		t.Fatalf("out = %q", out)
	}
	exitErr, ok := errors.AsType[*ExitError](err)
	if !ok || exitErr.Code != 3 || exitErr.Detail != "broken" {
		t.Fatalf("err = %v", err)
	}
	if !slices.Equal(lines, []string{"first", "second"}) {
		t.Fatalf("lines = %q", lines)
	}
	for _, want := range []string{"$ sh -c", "first", "warning", "broken"} {
		if !strings.Contains(log.String(), want) {
			t.Fatalf("log lacks %q: %s", want, log.String())
		}
	}
}

func TestQuietCommandKeepsItsOutputOutOfTheLog(t *testing.T) {
	var log bytes.Buffer
	out, err := execRunner{}.Run(context.Background(), Command{
		Name:  "sh",
		Args:  []string{"-c", "printf 'o%sline\\n' n; echo trouble >&2"},
		Log:   &log,
		Quiet: true,
	})
	if err != nil || out != "online\n" {
		t.Fatalf("out = %q, err = %v", out, err)
	}
	if strings.Contains(log.String(), "online") || !strings.Contains(log.String(), "trouble") {
		t.Fatalf("log = %q", log.String())
	}
}

func TestExecRunnerMissingProgram(t *testing.T) {
	_, err := execRunner{}.Run(context.Background(), Command{Name: "fleet-test-no-such-program"})
	if err == nil {
		t.Fatal("ran a program that does not exist")
	}
	if _, ok := errors.AsType[*ExitError](err); ok {
		t.Fatalf("err = %v, want a start error", err)
	}
}
