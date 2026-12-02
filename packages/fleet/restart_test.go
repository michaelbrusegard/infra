package main

import (
	"context"
	"strings"
	"testing"
	"time"
)

const (
	bootBefore = "11111111-1111-1111-1111-111111111111"
	bootAfter  = "22222222-2222-2222-2222-222222222222"
)

func lungoWithKernel(booted, boot string) reply {
	return reply{out: "current=" + darwinOld + "\nbooted=" + booted + "\nkernel=" + newKernel + "\nlock=inactive\nholder=\nboot=" + boot + "\nguard=\nwhy=\nbusy=inactive inactive inactive inactive \n"}
}

func TestCanRestartARemoteWorkstationButNotThisMachine(t *testing.T) {
	a, f := newTestApp(t)
	setMain(f, revA, newSys, darwinOld)
	f.set(lungoProbe, lungoWithKernel(oldKernel, bootBefore))
	st := refreshed(t, a)
	if err := canRestart(*st, "lungo"); err != nil {
		t.Fatalf("canRestart(lungo) = %v", err)
	}
	st.host("forte").RebootNeeded = true
	if err := canRestart(*st, "forte"); err == nil || !strings.Contains(err.Error(), "own menu") {
		t.Fatalf("canRestart(forte) = %v", err)
	}
}

func TestRestartWorkstationGoesThroughItsHelper(t *testing.T) {
	a, f := newTestApp(t)
	setMain(f, revA, newSys, darwinOld)
	f.set(lungoProbe, lungoWithKernel(oldKernel, bootBefore))
	refreshed(t, a)
	helper := sshPrefix + remoteCommand(sudo, "-n", hostHelper, actionRestart)
	f.set(helper, reply{do: func() { f.set(lungoProbe, lungoWithKernel(newKernel, bootAfter)) }})
	a.Sleep = func(context.Context, time.Duration) error { return nil }
	if err := a.Restart(context.Background(), "lungo"); err != nil {
		t.Fatal(err)
	}
	if !f.ran(helper) {
		t.Fatal("did not restart through fleet-host")
	}
	if f.called(sshPrefix + remoteCommand(sudo, "-n", systemBin+"/flock")) {
		t.Fatal("locked a workstation, whose user cannot run flock as root")
	}
	lungo := load(t, a).host("lungo")
	if lungo.RebootNeeded || lungo.Run == nil || lungo.Run.Step != stepDone {
		t.Fatalf("lungo after the restart: %+v run %+v", lungo, lungo.Run)
	}
}

func TestRestartWorkstationRefusedByItsHelper(t *testing.T) {
	a, f := newTestApp(t)
	setMain(f, revA, newSys, darwinOld)
	f.set(lungoProbe, lungoWithKernel(oldKernel, bootBefore))
	refreshed(t, a)
	f.set(sshPrefix+remoteCommand(sudo, "-n", hostHelper, actionRestart), reply{err: &ExitError{Command: "ssh", Code: 1, Detail: "a switch or restart may still be running here"}})
	err := a.Restart(context.Background(), "lungo")
	if err == nil || !strings.Contains(err.Error(), "still be running") {
		t.Fatalf("Restart = %v", err)
	}
	if lungo := load(t, a).host("lungo"); lungo.Run == nil || lungo.Run.Step != stepFailed {
		t.Fatalf("run %+v", lungo.Run)
	}
}

func TestHelperRestart(t *testing.T) {
	d, f, _ := newTestHost(t, newSys)
	if err := d.Restart(context.Background()); err == nil {
		t.Fatal("restarted a Mac")
	}
	d.Platform = "nixos"
	busy := "systemctl is-active " + busyUnits
	schedule := "systemd-run --unit=" + rebootUnit + " --collect --quiet --on-active=3 systemctl reboot"
	f.set(busy, reply{out: "active\ninactive\ninactive\ninactive\n"})
	if err := d.Restart(context.Background()); err == nil || f.ran(schedule) {
		t.Fatal("restarted during a switch")
	}
	f.set(busy, reply{out: "inactive\ninactive\ninactive\ninactive\n", err: &ExitError{Command: "systemctl", Code: 3}})
	f.set(schedule, reply{})
	if err := d.Restart(context.Background()); err != nil {
		t.Fatal(err)
	}
	if !f.ran(schedule) {
		t.Fatal("did not schedule the restart")
	}
}
