package main

import (
	"errors"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"
)

type guardRun struct {
	dir, profile, running, old, next string
	env                              []string
	calls                            string
}

func newGuardRun(t *testing.T, oldCode, nextCode int, confirmOnSwitch bool) *guardRun {
	t.Helper()
	if _, err := os.Stat("/bin/sh"); err != nil {
		t.Skip("no /bin/sh")
	}
	root := t.TempDir()
	g := &guardRun{
		dir:     filepath.Join(root, "run"),
		profile: filepath.Join(root, "profile"),
		running: filepath.Join(root, "current-system"),
		old:     filepath.Join(root, "old-system"),
		next:    filepath.Join(root, "new-system"),
	}
	bin := filepath.Join(root, "bin")
	write := func(path, body string) {
		if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(path, []byte("#!/bin/sh\n"+body), 0o755); err != nil {
			t.Fatal(err)
		}
	}
	write(filepath.Join(bin, "nix-env"), `ln -sfn "$4" "$2"`+"\n")
	write(filepath.Join(bin, "timeout"), "shift 3\nexec \"$@\"\n")
	write(filepath.Join(bin, "sleep"), "exit 0\n")
	g.calls = filepath.Join(root, "calls")
	write(filepath.Join(bin, "systemd-run"), `echo "systemd-run $1" >> "`+g.calls+`"`+"\n")
	write(filepath.Join(bin, "systemctl"), `echo "systemctl $*" >> "`+g.calls+`"`+"\n")
	activate := func(system string, code int, confirm bool) {
		body := `ln -sfn "` + system + `" "` + g.running + `"` + "\n"
		if confirm {
			body += `echo "` + token + `" > "` + g.dir + `/confirm"` + "\n"
		}
		write(filepath.Join(system, "bin", "switch-to-configuration"), body+"exit "+string(rune('0'+code))+"\n")
	}
	activate(g.old, oldCode, false)
	activate(g.next, nextCode, confirmOnSwitch)
	for _, link := range []string{g.running, g.profile} {
		if err := os.Symlink(g.old, link); err != nil {
			t.Fatal(err)
		}
	}
	g.env = append(os.Environ(), "PATH="+bin+":"+os.Getenv("PATH"))
	return g
}

func (g *guardRun) run(t *testing.T) (int, string, string) {
	t.Helper()
	cmd := exec.CommandContext(t.Context(), "/bin/sh", "-c", guardScript, "fleet-guard", g.next, token, "3", g.dir, g.profile, g.running, failsafeScript)
	cmd.Env = g.env
	out, err := cmd.CombinedOutput()
	code := 0
	if exitErr, ok := errors.AsType[*exec.ExitError](err); ok {
		code = exitErr.ExitCode()
	} else if err != nil {
		t.Fatalf("%v: %s", err, out)
	}
	state, _ := os.ReadFile(filepath.Join(g.dir, "state"))
	reason, _ := os.ReadFile(filepath.Join(g.dir, "reason"))
	return code, strings.TrimSpace(strings.TrimPrefix(string(state), token+" ")), strings.TrimSpace(string(reason))
}

func (g *guardRun) points(t *testing.T, link, want string) {
	t.Helper()
	got, err := filepath.EvalSymlinks(link)
	if err != nil {
		t.Fatal(err)
	}
	if wantResolved, _ := filepath.EvalSymlinks(want); got != wantResolved {
		t.Fatalf("%s points at %s, want %s", filepath.Base(link), got, want)
	}
}

func (g *guardRun) called(t *testing.T) string {
	t.Helper()
	data, err := os.ReadFile(g.calls)
	if err != nil {
		t.Fatal(err)
	}
	return string(data)
}

func TestGuardKeepsAConfirmedSwitch(t *testing.T) {
	g := newGuardRun(t, 0, 0, true)
	code, state, _ := g.run(t)
	if code != 0 || state != "done" {
		t.Fatalf("exit %d, state %q", code, state)
	}
	if calls := g.called(t); calls != "systemd-run --unit="+failsafeUnit+"\nsystemctl stop "+failsafeUnit+".timer\n" {
		t.Fatalf("calls = %q", calls)
	}
	g.points(t, g.profile, g.next)
	g.points(t, g.running, g.next)
}

func TestGuardRollsBackWithoutAnAnswer(t *testing.T) {
	g := newGuardRun(t, 0, 0, false)
	code, state, reason := g.run(t)
	if code != 1 || state != "rolled-back" || reason != "no answer within 3 s" {
		t.Fatalf("exit %d, state %q, reason %q", code, state, reason)
	}
	g.points(t, g.profile, g.old)
	g.points(t, g.running, g.old)
}

func TestGuardRollsBackAFailedSwitch(t *testing.T) {
	g := newGuardRun(t, 0, 4, true)
	code, state, reason := g.run(t)
	if code != 1 || state != "rolled-back" || reason != "the switch failed" {
		t.Fatalf("exit %d, state %q, reason %q", code, state, reason)
	}
	g.points(t, g.profile, g.old)
}

func TestGuardSaysWhenRollingBackFails(t *testing.T) {
	g := newGuardRun(t, 1, 4, false)
	code, state, reason := g.run(t)
	if code != 2 || state != "rollback-failed" || reason != "the switch failed, and switching back failed too" {
		t.Fatalf("exit %d, state %q, reason %q", code, state, reason)
	}
}

func TestGuardRollsBackToTheRunningSystemNotTheProfile(t *testing.T) {
	g := newGuardRun(t, 0, 0, false)
	if err := os.Remove(g.profile); err != nil {
		t.Fatal(err)
	}
	if err := os.Symlink(g.next, g.profile); err != nil {
		t.Fatal(err)
	}
	if _, state, _ := g.run(t); state != "rolled-back" {
		t.Fatalf("state %q", state)
	}
	g.points(t, g.profile, g.old)
	g.points(t, g.running, g.old)
}

func (g *guardRun) failsafe(t *testing.T, state string) (int, string) {
	t.Helper()
	if err := os.MkdirAll(g.dir, 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(g.dir, "state"), []byte(token+" "+state+"\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	for _, link := range []string{g.running, g.profile} {
		if err := os.Remove(link); err != nil {
			t.Fatal(err)
		}
		if err := os.Symlink(g.next, link); err != nil {
			t.Fatal(err)
		}
	}
	cmd := exec.CommandContext(t.Context(), "/bin/sh", "-c", failsafeScript, "fleet-failsafe", g.old, token, g.dir, g.profile)
	cmd.Env = g.env
	out, err := cmd.CombinedOutput()
	code := 0
	if exitErr, ok := errors.AsType[*exec.ExitError](err); ok {
		code = exitErr.ExitCode()
	} else if err != nil {
		t.Fatalf("%v: %s", err, out)
	}
	got, _ := os.ReadFile(filepath.Join(g.dir, "state"))
	return code, strings.TrimSpace(strings.TrimPrefix(string(got), token+" "))
}

func TestFailsafeRollsBackAnInterruptedSwitch(t *testing.T) {
	g := newGuardRun(t, 0, 0, false)
	code, state := g.failsafe(t, "confirming")
	if code != 1 || state != "rolled-back" {
		t.Fatalf("exit %d, state %q", code, state)
	}
	g.points(t, g.profile, g.old)
	g.points(t, g.running, g.old)
}

func TestFailsafeLeavesAFinishedSwitchAlone(t *testing.T) {
	g := newGuardRun(t, 0, 0, false)
	code, state := g.failsafe(t, "done")
	if code != 0 || state != "done" {
		t.Fatalf("exit %d, state %q", code, state)
	}
	g.points(t, g.profile, g.next)
}
