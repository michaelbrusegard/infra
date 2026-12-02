package main

import (
	"context"
	"strings"
	"testing"
	"time"
)

const checkPrefix = "ssh -o BatchMode=yes -o ConnectTimeout=10 -o ControlMaster=no -o ControlPath=none lungo-check "

var lungoCheck = checkPrefix + remoteCommand("sh", "-c", probeScript)

func withCheckAlias(t *testing.T, f *fakeRunner, up bool) {
	t.Helper()
	f.set("nix eval --json "+flakeRef(repo, revA)+"#fleet.hosts", reply{out: strings.Replace(inventoryJ, `"ssh":"lungo"`, `"ssh":"lungo","check":"lungo-check"`, 1)})
	if up {
		f.set(lungoCheck, reply{out: "current=" + darwinOld + "\nbooted=\nkernel=\nlock=\nholder=\nboot=\n"})
	} else {
		f.set(lungoCheck, reply{err: &ExitError{Command: "ssh", Code: 255, Detail: "Connection timed out"}})
	}
}

func TestRefreshChecksWithoutWaking(t *testing.T) {
	a, f := newTestApp(t)
	withCheckAlias(t, f, false)
	st := refreshed(t, a)
	if got := st.host("lungo").State; got != stateAsleep {
		t.Fatalf("lungo is %s, want asleep", got)
	}
	if f.called(sshPrefix) {
		t.Fatal("the refresh connected through the waking alias")
	}
	if err := canPlan(*st, "lungo"); err == nil || !strings.Contains(err.Error(), "wake it first") {
		t.Fatalf("canPlan = %v", err)
	}
}

func TestRefreshReadsAnAwakeMachineThroughItsCheckAlias(t *testing.T) {
	a, f := newTestApp(t)
	withCheckAlias(t, f, true)
	st := refreshed(t, a)
	if got := st.host("lungo").State; got != stateBehind {
		t.Fatalf("lungo is %s, want behind", got)
	}
	if f.called(sshPrefix) {
		t.Fatal("the refresh connected through the waking alias")
	}
}

func TestWake(t *testing.T) {
	a, f := newTestApp(t)
	withCheckAlias(t, f, false)
	refreshed(t, a)
	wake := "ssh " + strings.Join(wakeArgs("lungo"), " ")
	f.set(wake, reply{do: func() { withCheckAlias(t, f, true) }})
	if err := a.Wake(context.Background(), "lungo"); err != nil {
		t.Fatal(err)
	}
	st := load(t, a)
	lungo := st.host("lungo")
	if lungo.State != stateBehind || lungo.Current != darwinOld || lungo.Run == nil || lungo.Run.Action != actionWake || lungo.Run.Step != stepDone {
		t.Fatalf("lungo after waking: %+v run %+v", lungo, lungo.Run)
	}
	if !f.ran(wake) {
		t.Fatal("did not connect through the waking alias")
	}
	if err := canPlan(*st, "lungo"); err != nil {
		t.Fatalf("canPlan after waking = %v", err)
	}
}

func TestWakeFailureLeavesItAsleep(t *testing.T) {
	a, f := newTestApp(t)
	withCheckAlias(t, f, false)
	refreshed(t, a)
	f.set("ssh "+strings.Join(wakeArgs("lungo"), " "), reply{err: &ExitError{Command: "ssh", Code: 255, Detail: "Connection timed out during banner exchange"}})
	if err := a.Wake(context.Background(), "lungo"); err == nil {
		t.Fatal("wake succeeded")
	}
	lungo := load(t, a).host("lungo")
	if lungo.State != stateAsleep || lungo.Run == nil || lungo.Run.Step != stepFailed {
		t.Fatalf("lungo after a failed wake: %+v run %+v", lungo, lungo.Run)
	}
}

func TestCanWakeOnlyAnAsleepMachine(t *testing.T) {
	a, f := newTestApp(t)
	st := refreshed(t, a)
	if err := canWake(*st, "lungo"); err == nil {
		t.Fatal("woke a machine that is not asleep")
	}
	withCheckAlias(t, f, false)
	st = refreshed(t, a)
	if err := canWake(*st, "lungo"); err != nil {
		t.Fatal(err)
	}
}

func TestWakeChecksAgainWhileSshdStarts(t *testing.T) {
	a, f := newTestApp(t)
	a.Sleep = func(context.Context, time.Duration) error { return nil }
	withCheckAlias(t, f, false)
	refreshed(t, a)
	f.set("ssh "+strings.Join(wakeArgs("lungo"), " "), reply{do: func() {
		f.set(lungoCheck, reply{err: &ExitError{Command: "ssh", Code: 255}, do: func() { withCheckAlias(t, f, true) }})
	}})
	if err := a.Wake(context.Background(), "lungo"); err != nil {
		t.Fatal(err)
	}
	if lungo := load(t, a).host("lungo"); lungo.State != stateBehind {
		t.Fatalf("lungo after waking: %+v", lungo)
	}
}
