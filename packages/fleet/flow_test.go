package main

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"sync"
	"testing"
	"time"
)

const (
	repo       = "git@github.com:michaelbrusegard/infra.git"
	darwinOld  = "/nix/store/old-darwin-system"
	darwinNew  = "/nix/store/new-darwin-system"
	oldKernel  = "/nix/store/linux-6.18.57/bzImage"
	newKernel  = "/nix/store/linux-6.18.64/bzImage"
	sshPrefix  = "ssh -o BatchMode=yes -o ConnectTimeout=10 -o ControlMaster=no -o ControlPath=none lungo "
	inventoryJ = `{"forte":{"role":"workstation","system":"x86_64-linux","ssh":null,"attribute":"nixosConfigurations.forte.config.system.build.toplevel"},` +
		`"lungo":{"role":"workstation","platform":"darwin","system":"aarch64-darwin","ssh":"lungo","attribute":"darwinConfigurations.lungo.system"}}`
)

type reply struct {
	out   string
	err   error
	lines []string
	do    func()
}

type fakeRunner struct {
	mu      sync.Mutex
	replies map[string]reply
	calls   []string
	stdin   map[string]string
}

func (f *fakeRunner) set(key string, r reply) {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.replies[key] = r
}

func (f *fakeRunner) Run(_ context.Context, c Command) (string, error) {
	key := c.String()
	f.mu.Lock()
	f.calls = append(f.calls, key)
	if c.Stdin != "" {
		f.stdin[key] = c.Stdin
	}
	r, ok := f.replies[key]
	for k, pr := range f.replies {
		if prefix, wild := strings.CutSuffix(k, "*"); !ok && wild && strings.HasPrefix(key, prefix) {
			r, ok = pr, true
		}
	}
	f.mu.Unlock()
	if !ok {
		return "", fmt.Errorf("unexpected command: %s", key)
	}
	if c.OnLine != nil {
		for _, line := range r.lines {
			c.OnLine(line)
		}
	}
	if r.do != nil {
		r.do()
	}
	return r.out, r.err
}

func (f *fakeRunner) ran(key string) bool {
	f.mu.Lock()
	defer f.mu.Unlock()
	return slices.Contains(f.calls, key)
}

func (f *fakeRunner) called(prefix string) bool {
	f.mu.Lock()
	defer f.mu.Unlock()
	return slices.ContainsFunc(f.calls, func(c string) bool { return strings.HasPrefix(c, prefix) })
}

func setMain(f *fakeRunner, rev, forteTarget, lungoTarget string) {
	ref := flakeRef(repo, rev)
	f.set("git ls-remote "+repo+" refs/heads/main", reply{out: rev + "\trefs/heads/main\n"})
	f.set("nix eval --json "+ref+"#fleet.hosts", reply{out: inventoryJ})
	f.set("nix eval --raw "+ref+"#nixosConfigurations.forte.config.system.build.toplevel.outPath", reply{out: forteTarget})
	f.set("nix eval --raw "+ref+"#darwinConfigurations.lungo.system.outPath", reply{out: lungoTarget})
}

func setForte(f *fakeRunner, system, kernel string) {
	f.set("readlink -f /run/current-system", reply{out: system + "\n"})
	f.set("readlink -f /run/current-system/kernel", reply{out: kernel + "\n"})
	f.set("readlink -f /run/booted-system/kernel", reply{out: oldKernel + "\n"})
}

var lungoProbe = sshPrefix + remoteCommand("sh", "-c", probeScript)

func setLungo(f *fakeRunner, system string) {
	if system == "" {
		f.set(lungoProbe, reply{err: &ExitError{Command: "ssh", Code: 255, Detail: "Connection timed out"}})
		return
	}
	f.set(lungoProbe, reply{out: "current=" + system + "\nbooted=\nkernel=\nlock=\nholder=\nboot=\n"})
}

func newTestApp(t *testing.T) (*App, *fakeRunner) {
	t.Helper()
	f := &fakeRunner{replies: map[string]reply{}, stdin: map[string]string{}}
	setMain(f, revA, newSys, darwinNew)
	setForte(f, oldSys, oldKernel)
	setLungo(f, darwinOld)
	a := &App{
		Repo:     repo,
		Hostname: "forte",
		Shell:    "/nix/store/bash/bin/sh",
		NixEnv:   "/nix/store/nix/bin/nix-env",
		Self:     "/nix/store/fleet/bin/fleet",
		Env:      map[string]string{"PATH": "/run/current-system/sw/bin"},
		Store:    Store{Dir: t.TempDir()},
		Runner:   f,
		Now:      func() time.Time { return now },
		GuardDir: t.TempDir(),
	}
	return a, f
}

func load(t *testing.T, a *App) *Status {
	t.Helper()
	st, err := a.Store.Load()
	if err != nil {
		t.Fatal(err)
	}
	return &st
}

func refreshed(t *testing.T, a *App) *Status {
	t.Helper()
	if err := a.Refresh(context.Background()); err != nil {
		t.Fatal(err)
	}
	return load(t, a)
}

func nvdSample(t *testing.T) string {
	t.Helper()
	data, err := os.ReadFile("testdata/nvd-forte.txt")
	if err != nil {
		t.Fatal(err)
	}
	return string(data)
}

func forteBuild(a *App, rev string) string {
	return "nix build " + flakeRef(repo, rev) + "#nixosConfigurations.forte.config.system.build.toplevel --out-link " + a.Store.Root("forte") + " --print-out-paths"
}

func planForte(t *testing.T, a *App, f *fakeRunner) {
	t.Helper()
	f.set(forteBuild(a, revA), reply{out: newSys + "\n", do: func() {
		if err := os.Symlink(newSys, a.Store.Root("forte")); err != nil {
			t.Error(err)
		}
	}})
	f.set("nvd --color never diff /run/current-system "+newSys, reply{out: nvdSample(t)})
	f.set("readlink -f "+newSys+"/kernel", reply{out: newKernel + "\n"})
	if err := a.Plan(context.Background(), "forte"); err != nil {
		t.Fatal(err)
	}
}

func TestRefresh(t *testing.T) {
	a, f := newTestApp(t)
	setLungo(f, "")
	st := refreshed(t, a)
	if st.Rev != revA || st.Error != "" || len(st.Hosts) != 2 {
		t.Fatalf("status = %+v", st)
	}
	forte, lungo := st.host("forte"), st.host("lungo")
	if !forte.Local || forte.State != stateBehind || forte.Current != oldSys || forte.Target != newSys || forte.RebootNeeded {
		t.Fatalf("forte = %+v", forte)
	}
	if lungo.Local || lungo.State != stateOffline || lungo.Current != "" || lungo.Target != darwinNew {
		t.Fatalf("lungo = %+v", lungo)
	}
	inv, _ := a.Store.Inventory()
	if inv["lungo"].SSH != "lungo" || inv["forte"].Attribute != "nixosConfigurations.forte.config.system.build.toplevel" {
		t.Fatalf("inventory = %+v", inv)
	}

	setLungo(f, darwinNew)
	st = refreshed(t, a)
	if st.host("lungo").State != stateCurrent {
		t.Fatalf("lungo = %+v", st.host("lungo"))
	}
	if st.Refreshing {
		t.Fatal("status still says it is checking")
	}
}

func TestRefreshReusesTargetsWhileMainStays(t *testing.T) {
	a, f := newTestApp(t)
	setLungo(f, darwinNew)
	refreshed(t, a)
	f.calls = nil
	st := refreshed(t, a)
	if f.called("nix eval --raw") {
		t.Fatalf("evaluated again at the same rev: %v", f.calls)
	}
	if st.host("forte").Target != newSys || st.host("lungo").State != stateCurrent {
		t.Fatalf("status = %+v", st)
	}

	setMain(f, revB, newerSy, darwinNew)
	f.calls = nil
	st = refreshed(t, a)
	if !f.called("nix eval --raw") || st.host("forte").Target != newerSy {
		t.Fatalf("did not evaluate the new rev: %+v", st.host("forte"))
	}
}

func TestRefreshFailure(t *testing.T) {
	a, f := newTestApp(t)
	refreshed(t, a)
	f.set("git ls-remote "+repo+" refs/heads/main", reply{err: errors.New("Could not resolve hostname github.com")})
	if err := a.Refresh(context.Background()); err == nil {
		t.Fatal("refresh succeeded without main")
	}
	st := load(t, a)
	if !strings.Contains(string(st.Error), "resolve main") || st.Rev != revA || len(st.Hosts) != 2 {
		t.Fatalf("status = %+v", st)
	}
	if st.Refreshing {
		t.Fatal("status still says it is checking")
	}
}

func TestPlanWorkstation(t *testing.T) {
	a, f := newTestApp(t)
	refreshed(t, a)
	planForte(t, a, f)
	st := load(t, a)
	forte := st.host("forte")
	p := forte.Plan
	if p == nil || p.Rev != revA || p.Target != newSys || !p.Kernel || p.Packages != 64 || p.Added != 35 || p.Removed != 39 {
		t.Fatalf("plan = %+v", p)
	}
	if st.Running != "" || forte.Run.Action != actionPlan || forte.Run.Step != stepDone || !*forte.Run.OK {
		t.Fatalf("run = %+v, running %q", forte.Run, st.Running)
	}
}

func TestPlanWorkstationWrongBuild(t *testing.T) {
	a, f := newTestApp(t)
	refreshed(t, a)
	f.set(forteBuild(a, revA), reply{out: newerSy + "\n"})
	err := a.Plan(context.Background(), "forte")
	checkErr(t, err, "not the evaluated target")
	forte := load(t, a).host("forte")
	if forte.Plan != nil || forte.Run.Step != stepFailed || *forte.Run.OK {
		t.Fatalf("forte = %+v", forte)
	}
	if f.called("nvd") {
		t.Fatal("diffed a build that did not match")
	}
}

func darwinPlan(rev, target string) string {
	return fmt.Sprintf(`{"rev":%q,"target":%q,"packages":1,"added":0,"removed":0,"kernel":false,"changes":[{"name":"netbird","from":"0.62.1","to":"0.63.0"}]}`, rev, target)
}

func TestPlanMac(t *testing.T) {
	a, f := newTestApp(t)
	refreshed(t, a)
	f.set(sshPrefix+"sudo -n /run/current-system/sw/bin/fleet-host plan", reply{out: darwinPlan(revA, darwinNew)})
	if err := a.Plan(context.Background(), "lungo"); err != nil {
		t.Fatal(err)
	}
	p := load(t, a).host("lungo").Plan
	if p == nil || p.Target != darwinNew || len(p.Changes) != 1 {
		t.Fatalf("plan = %+v", p)
	}
}

func TestPlanMacAfterMainMoved(t *testing.T) {
	a, f := newTestApp(t)
	refreshed(t, a)
	planForte(t, a, f)
	setMain(f, revB, newerSy, "/nix/store/newer-darwin-system")
	f.set(sshPrefix+"sudo -n /run/current-system/sw/bin/fleet-host plan", reply{out: darwinPlan(revB, "/nix/store/newer-darwin-system")})
	if err := a.Plan(context.Background(), "lungo"); err != nil {
		t.Fatal(err)
	}
	st := load(t, a)
	if st.Rev != revB || st.Running != "" {
		t.Fatalf("status = %+v", st)
	}
	if st.host("forte").Plan != nil {
		t.Fatal("forte kept a plan for the old rev")
	}
	lungo := st.host("lungo")
	if lungo.Plan == nil || lungo.Plan.Rev != revB || lungo.Run.Action != actionPlan || !*lungo.Run.OK {
		t.Fatalf("lungo = %+v run %+v", lungo, lungo.Run)
	}
}

func TestPlanMacMismatch(t *testing.T) {
	a, f := newTestApp(t)
	refreshed(t, a)
	f.set(sshPrefix+"sudo -n /run/current-system/sw/bin/fleet-host plan", reply{out: darwinPlan(revA, "/nix/store/impure-darwin-system")})
	checkErr(t, a.Plan(context.Background(), "lungo"), "not what main evaluates to")
	if load(t, a).host("lungo").Plan != nil {
		t.Fatal("kept a plan for a different target")
	}
}

func pkexecKey(a *App) string {
	return Command{Name: pkexec, Args: []string{a.Shell, "-c", localSwitchScript(a.NixEnv), "sh", newSys}}.String()
}

func TestApplyWorkstation(t *testing.T) {
	a, f := newTestApp(t)
	refreshed(t, a)
	planForte(t, a, f)
	var stepDuringSwitch string
	f.set(pkexecKey(a), reply{
		lines: []string{authorized},
		do: func() {
			stepDuringSwitch = load(t, a).host("forte").Run.Step
			setForte(f, newSys, newKernel)
		},
	})
	if err := a.Apply(context.Background(), "forte", revA, newSys); err != nil {
		t.Fatal(err)
	}
	if stepDuringSwitch != stepActivating {
		t.Fatalf("step during the switch = %s", stepDuringSwitch)
	}
	st := load(t, a)
	forte := st.host("forte")
	if forte.State != stateCurrent || forte.Current != newSys || forte.Plan != nil || !forte.RebootNeeded {
		t.Fatalf("forte = %+v", forte)
	}
	if st.Running != "" || forte.Run.Action != actionApply || forte.Run.Step != stepDone || !*forte.Run.OK {
		t.Fatalf("run = %+v", forte.Run)
	}
}

func TestApplyWorkstationDismissed(t *testing.T) {
	a, f := newTestApp(t)
	refreshed(t, a)
	planForte(t, a, f)
	f.set(pkexecKey(a), reply{err: &ExitError{Command: pkexec, Code: 126}})
	checkErr(t, a.Apply(context.Background(), "forte", revA, newSys), "dismissed")
	forte := load(t, a).host("forte")
	if forte.State != stateBehind || forte.Plan == nil || forte.Run.Step != stepFailed {
		t.Fatalf("forte = %+v run %+v", forte, forte.Run)
	}
}

func TestApplyWorkstationSwitchFailed(t *testing.T) {
	a, f := newTestApp(t)
	refreshed(t, a)
	planForte(t, a, f)
	f.set(pkexecKey(a), reply{
		lines: []string{authorized},
		err:   &ExitError{Command: pkexec, Code: 4, Detail: "warning: the following units failed: foo.service"},
		do:    func() { setForte(f, newSys, oldKernel) },
	})
	checkErr(t, a.Apply(context.Background(), "forte", revA, newSys), "units failed")
	forte := load(t, a).host("forte")
	if forte.State != stateCurrent || forte.Plan != nil || forte.RebootNeeded || *forte.Run.OK {
		t.Fatalf("forte = %+v run %+v", forte, forte.Run)
	}
}

func TestApplyMac(t *testing.T) {
	a, f := newTestApp(t)
	refreshed(t, a)
	f.set(sshPrefix+"sudo -n /run/current-system/sw/bin/fleet-host plan", reply{out: darwinPlan(revA, darwinNew)})
	if err := a.Plan(context.Background(), "lungo"); err != nil {
		t.Fatal(err)
	}
	macApply := sshPrefix + "sudo -n /run/current-system/sw/bin/fleet-host apply"
	f.set(macApply, reply{do: func() { setLungo(f, darwinNew) }})
	if err := a.Apply(context.Background(), "lungo", revA, darwinNew); err != nil {
		t.Fatal(err)
	}
	if got := f.stdin[macApply]; got != revA+" "+darwinNew+"\n" {
		t.Fatalf("fleet-host apply got %q on stdin", got)
	}
	lungo := load(t, a).host("lungo")
	if lungo.State != stateCurrent || lungo.Plan != nil || lungo.RebootNeeded || !*lungo.Run.OK {
		t.Fatalf("lungo = %+v", lungo)
	}
}

func TestApplyRefusesWithoutMatchingPlan(t *testing.T) {
	a, f := newTestApp(t)
	refreshed(t, a)
	checkErr(t, a.Apply(context.Background(), "forte", revA, newSys), "no plan")
	planForte(t, a, f)
	setMain(f, revB, newerSy, darwinNew)
	refreshed(t, a)
	checkErr(t, a.Apply(context.Background(), "forte", revA, newSys), "no plan")
	if f.called(pkexec) {
		t.Fatal("ran pkexec without a matching plan")
	}
}

func TestLockedSettlesInterruptedRun(t *testing.T) {
	a, _ := newTestApp(t)
	refreshed(t, a)
	_ = a.onHost("forte", func(s *Status, h *Host) {
		s.Running = "forte"
		h.Run = startRun(actionApply, stepActivating, now)
	})
	if err := a.Locked(func() error { return nil }); err != nil {
		t.Fatal(err)
	}
	st := load(t, a)
	if st.Running != "" || st.host("forte").Run.Message != errInterrupted.Error() {
		t.Fatalf("status = %+v", st)
	}
}

const listUnits = "systemctl --user list-units --plain --no-legend --state=activating,active,deactivating fleet-*.service"

func TestStart(t *testing.T) {
	a, f := newTestApp(t)
	refreshed(t, a)
	unit := "systemd-run --user --unit=fleet-forte --collect --quiet" +
		" --setenv=PATH=/run/current-system/sw/bin" +
		" systemd-inhibit --what=sleep --mode=block --who=fleet --why=Updating forte" +
		" /nix/store/fleet/bin/fleet plan forte"
	f.set(unit, reply{})
	f.set(listUnits, reply{})
	if err := a.Start(context.Background(), actionPlan, []string{"forte"}); err != nil {
		t.Fatal(err)
	}
	refresh := "systemd-run --user --unit=fleet-refresh --collect --quiet" +
		" --setenv=PATH=/run/current-system/sw/bin /nix/store/fleet/bin/fleet status --refresh"
	f.set(refresh, reply{})
	if err := a.Start(context.Background(), actionRefresh, nil); err != nil {
		t.Fatal(err)
	}
	checkErr(t, a.Start(context.Background(), actionApply, []string{"forte", revA, newSys}), "no plan")
	checkErr(t, a.Start(context.Background(), actionApply, []string{"forte"}), "reviewed rev and target")
	checkErr(t, a.Start(context.Background(), actionRefresh, []string{"forte"}), "takes no host")
	checkErr(t, a.Start(context.Background(), "switch", []string{"forte"}), "unknown action")

	f.set(listUnits, reply{out: "fleet-status.service loaded activating start start Check which machines are behind main\n"})
	checkErr(t, a.Start(context.Background(), actionPlan, []string{"forte"}), "busy with a refresh")
	f.set(listUnits, reply{})

	release, err := a.Store.TryRunLock()
	if err != nil {
		t.Fatal(err)
	}
	defer release()
	err = a.Start(context.Background(), actionPlan, []string{"forte"})
	if _, ok := errors.AsType[*BusyError](err); !ok || !errors.Is(err, errBusy) {
		t.Fatalf("err = %v, want busy", err)
	}
	if err := a.Locked(func() error { return nil }); !errors.Is(err, errBusy) {
		t.Fatalf("Locked err = %v, want busy", err)
	}
}

func TestCancel(t *testing.T) {
	a, f := newTestApp(t)
	refreshed(t, a)
	planForte(t, a, f)
	if _, err := os.Lstat(a.Store.Root("forte")); err != nil {
		t.Fatalf("the plan has no gc root: %v", err)
	}
	if err := a.Cancel("forte"); err != nil {
		t.Fatal(err)
	}
	if load(t, a).host("forte").Plan != nil {
		t.Fatal("plan survived cancel")
	}
	if _, err := os.Lstat(a.Store.Root("forte")); !errors.Is(err, os.ErrNotExist) {
		t.Fatalf("the gc root survived cancel: %v", err)
	}
	_ = a.update(func(s *Status) { s.Running = "forte" })
	checkErr(t, a.Cancel("forte"), "cannot be cancelled")
}

func TestStatusFileIsJSON(t *testing.T) {
	a, _ := newTestApp(t)
	refreshed(t, a)
	data, err := os.ReadFile(filepath.Join(a.Store.Dir, "status.json"))
	if err != nil {
		t.Fatal(err)
	}
	var doc map[string]any
	if err := json.Unmarshal(data, &doc); err != nil {
		t.Fatal(err)
	}
	for _, k := range []string{"checkedAt", "rev", "error", "running", "hosts"} {
		if _, ok := doc[k]; !ok {
			t.Errorf("status.json lacks %s", k)
		}
	}
}

func TestApplyWorkstationRefusesAfterMainMoved(t *testing.T) {
	tests := []struct {
		name  string
		moved func(f *fakeRunner)
	}{
		{name: "new rev", moved: func(f *fakeRunner) { setMain(f, revB, newerSy, darwinNew) }},
		{name: "same rev, other target", moved: func(f *fakeRunner) { setMain(f, revA, newerSy, darwinNew) }},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			a, f := newTestApp(t)
			refreshed(t, a)
			planForte(t, a, f)
			tt.moved(f)
			checkErr(t, a.Apply(context.Background(), "forte", revA, newSys), "main moved since the review")
			if f.called(pkexec) {
				t.Fatal("switched after main moved")
			}
			forte := load(t, a).host("forte")
			if forte.Plan != nil || forte.Run.Step != stepFailed {
				t.Fatalf("forte = %+v run %+v", forte, forte.Run)
			}
			if _, err := os.Lstat(a.Store.Root("forte")); !errors.Is(err, os.ErrNotExist) {
				t.Fatalf("the stale plan kept its gc root: %v", err)
			}
		})
	}
}

func TestApplyRefusesAnotherPlanThanReviewed(t *testing.T) {
	a, f := newTestApp(t)
	refreshed(t, a)
	planForte(t, a, f)
	f.set(sshPrefix+"sudo -n /run/current-system/sw/bin/fleet-host plan", reply{out: darwinPlan(revA, darwinNew)})
	if err := a.Plan(context.Background(), "lungo"); err != nil {
		t.Fatal(err)
	}
	checkErr(t, a.Apply(context.Background(), "forte", revA, newerSy), "not the one reviewed")
	checkErr(t, a.Apply(context.Background(), "forte", revB, newSys), "not the one reviewed")
	checkErr(t, a.Apply(context.Background(), "lungo", revA, "/nix/store/other-darwin-system"), "not the one reviewed")
	checkErr(t, a.Start(context.Background(), actionApply, []string{"forte", revA, newerSy}), "not the one reviewed")
	if f.called(pkexec) || f.called(sshPrefix+"sudo -n /run/current-system/sw/bin/fleet-host apply") {
		t.Fatal("applied a plan that was not reviewed")
	}
	st := load(t, a)
	if st.Running != "" || st.host("forte").Plan == nil || st.host("lungo").Plan == nil || st.host("forte").Run.Action != actionPlan {
		t.Fatalf("status = %+v", st)
	}
}

func TestApplyMacMarksPlanStaleWhenTheMacRefuses(t *testing.T) {
	a, f := newTestApp(t)
	refreshed(t, a)
	f.set(sshPrefix+"sudo -n /run/current-system/sw/bin/fleet-host plan", reply{out: darwinPlan(revA, darwinNew)})
	if err := a.Plan(context.Background(), "lungo"); err != nil {
		t.Fatal(err)
	}
	f.set(sshPrefix+"sudo -n /run/current-system/sw/bin/fleet-host apply", reply{err: &ExitError{Command: "ssh", Code: 1, Detail: "fleet: main is at " + revB + ", not the reviewed " + revA + ": " + errMainMoved.Error()}})
	checkErr(t, a.Apply(context.Background(), "lungo", revA, darwinNew), "main moved")
	if load(t, a).host("lungo").Plan != nil {
		t.Fatal("kept a plan the Mac refused as stale")
	}
}

func TestCancelRaceWithApply(t *testing.T) {
	a, f := newTestApp(t)
	refreshed(t, a)
	planForte(t, a, f)
	var cancelErr error
	f.set("git ls-remote "+repo+" refs/heads/main", reply{out: revA + "\trefs/heads/main\n", do: func() { cancelErr = a.Cancel("forte") }})
	f.set(pkexecKey(a), reply{lines: []string{authorized}, do: func() { setForte(f, newSys, newKernel) }})
	if err := a.Apply(context.Background(), "forte", revA, newSys); err != nil {
		t.Fatal(err)
	}
	checkErr(t, cancelErr, "cannot be cancelled")

	a, f = newTestApp(t)
	refreshed(t, a)
	planForte(t, a, f)
	if err := a.Cancel("forte"); err != nil {
		t.Fatal(err)
	}
	checkErr(t, a.Apply(context.Background(), "forte", revA, newSys), "no plan")
	if f.called(pkexec) {
		t.Fatal("applied a cancelled plan")
	}
}

func TestPruneKeepsTheRootOfARunningHost(t *testing.T) {
	a, _ := newTestApp(t)
	refreshed(t, a)
	root := a.Store.Root("forte")
	if err := os.MkdirAll(filepath.Dir(root), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.Symlink("/nix/store/forte-building", root); err != nil {
		t.Fatal(err)
	}
	_ = a.update(func(s *Status) { s.host("forte").Run = &Run{Action: actionPlan} })
	if err := a.Store.PruneRoots(); err != nil {
		t.Fatal(err)
	}
	if _, err := os.Lstat(root); err != nil {
		t.Fatalf("pruned the root of a host that is still planning: %v", err)
	}
}

func TestStartSettlesARunWhoseWorkerDied(t *testing.T) {
	a, f := newTestApp(t)
	refreshed(t, a)
	err := a.Store.Update(func(s *Status) error {
		s.Running = "forte"
		s.host("forte").Run = startRun(actionPlan, stepBuilding, now)
		return nil
	})
	if err != nil {
		t.Fatal(err)
	}
	f.set(listUnits, reply{})
	f.set("systemd-run --user --unit=fleet-forte --collect --quiet"+
		" --setenv=PATH=/run/current-system/sw/bin"+
		" systemd-inhibit --what=sleep --mode=block --who=fleet --why=Updating forte"+
		" /nix/store/fleet/bin/fleet plan forte", reply{})
	if err := a.Start(context.Background(), actionPlan, []string{"forte"}); err != nil {
		t.Fatal(err)
	}
	if st := load(t, a); st.Running != "" || st.host("forte").Run.Message != errInterrupted.Error() {
		t.Fatalf("status = %+v", st)
	}
}

func TestPlanChecksAgainWhenMainMoved(t *testing.T) {
	a, f := newTestApp(t)
	refreshed(t, a)
	setMain(f, revB, newerSy, darwinNew)
	f.set("readlink -f "+currentSystem, reply{out: oldSys + "\n"})
	_ = a.Plan(context.Background(), "forte")
	if st := load(t, a); string(st.Rev) != revB || string(st.host("forte").Target) != newerSy {
		t.Fatalf("planned against rev %s target %s", st.Rev, st.host("forte").Target)
	}
}

func TestRefreshFetchesMainByBranchFirst(t *testing.T) {
	a, f := newTestApp(t)
	fetch := "nix flake metadata --refresh git+ssh://git@github.com/michaelbrusegard/infra.git?ref=main"
	f.set(fetch, reply{})
	refreshed(t, a)
	eval := slices.IndexFunc(f.calls, func(c string) bool { return strings.HasPrefix(c, "nix eval ") })
	if i := slices.Index(f.calls, fetch); i < 0 || i > eval {
		t.Fatalf("calls = %v", f.calls)
	}
}

func TestRefreshKeepsFailuresAndDropsOldCheckEntries(t *testing.T) {
	a, _ := newTestApp(t)
	refreshed(t, a)
	err := a.Store.Update(func(s *Status) error {
		s.host("forte").Run = startRun(actionApply, stepSwitching, now)
		finish(s.host("forte").Run, errors.New("boom"), now)
		s.host("lungo").Run = startRun(actionRefresh, stepEvaluating, now)
		finish(s.host("lungo").Run, nil, now)
		return nil
	})
	if err != nil {
		t.Fatal(err)
	}
	st := refreshed(t, a)
	if r := st.host("forte").Run; r == nil || r.Action != actionApply || r.Message != "boom" {
		t.Fatalf("forte run = %+v", r)
	}
	if r := st.host("lungo").Run; r != nil {
		t.Fatalf("lungo run = %+v", r)
	}
	if st.Refreshing {
		t.Fatal("status still says it is checking")
	}
}
