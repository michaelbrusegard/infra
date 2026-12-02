package main

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"testing"
)

const darwinAttribute = "darwinConfigurations.lungo.system"

func newTestHost(t *testing.T, system string) (*HostSide, *fakeRunner, *bytes.Buffer) {
	t.Helper()
	f := &fakeRunner{replies: map[string]reply{}, stdin: map[string]string{}}
	var out bytes.Buffer
	d := &HostSide{
		Repo:      repo,
		Attribute: darwinAttribute,
		Platform:  platformDarwin,
		NixEnv:    "/nix/store/nix/bin/nix-env",
		StateDir:  filepath.Join(t.TempDir(), "fleet-host"),
		SudoUser:  "michaelbrusegard",
		Runner:    f,
		Log:       &bytes.Buffer{},
		Out:       &out,
	}
	f.set("git ls-remote "+repo+" refs/heads/main", reply{out: revA + "\trefs/heads/main\n"})
	f.set("nix build "+flakeRef(repo, revA)+"#"+darwinAttribute+" --out-link "+d.root()+" --print-out-paths", reply{out: system + "\n", do: func() {
		if err := os.Symlink(system, d.root()); err != nil {
			t.Error(err)
		}
	}})
	f.set("nvd --color never diff /run/current-system "+system, reply{out: "Version changes:\n[U*]  #1  netbird  0.62.1 -> 0.63.0\nAdded packages:\n[A.]  #1  foo  1.0\n"})
	return d, f, &out
}

func fakeSystem(t *testing.T, activateUser string) string {
	t.Helper()
	dir := filepath.Join(t.TempDir(), "nix", "store", "new-darwin-system")
	if err := os.MkdirAll(dir, 0o755); err != nil {
		t.Fatal(err)
	}
	if activateUser != "" {
		if err := os.WriteFile(filepath.Join(dir, "activate-user"), []byte(activateUser), 0o755); err != nil {
			t.Fatal(err)
		}
	}
	return dir
}

func TestDarwinPlan(t *testing.T) {
	d, _, out := newTestHost(t, darwinNew)
	if err := d.Plan(context.Background()); err != nil {
		t.Fatal(err)
	}
	var plan Plan
	if err := json.Unmarshal(out.Bytes(), &plan); err != nil {
		t.Fatal(err)
	}
	if plan.Rev != revA || plan.Target != darwinNew || plan.Packages != 1 || plan.Added != 1 || !slices.Equal(plan.AddedNames, []string{"foo"}) || plan.Kernel {
		t.Fatalf("plan = %+v", plan)
	}
	var saved savedPlan
	if err := readJSON(d.planFile(), &saved); err != nil || saved != (savedPlan{Rev: revA, Path: darwinNew}) {
		t.Fatalf("saved = %+v, %v", saved, err)
	}
}

func TestDarwinPlanRejectsOddBuildOutput(t *testing.T) {
	d, _, _ := newTestHost(t, "warning: something")
	checkErr(t, d.Plan(context.Background()), "not a store path")
}

func TestNeedsActivateUser(t *testing.T) {
	tests := []struct {
		name   string
		script string
		want   bool
	}{
		{name: "missing", script: "", want: false},
		{name: "deprecated stub", script: "#!/bin/sh\n# nix-darwin: deprecated\necho ok\n", want: false},
		{name: "real script", script: "#!/bin/sh\necho activating user\n", want: true},
		{name: "marker not on its own line", script: "#!/bin/sh\necho '# nix-darwin: deprecated'\n", want: true},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			if got := needsActivateUser(fakeSystem(t, tt.script)); got != tt.want {
				t.Fatalf("got %v, want %v", got, tt.want)
			}
		})
	}
}

func TestDarwinApply(t *testing.T) {
	tests := []struct {
		name         string
		activateUser string
		noSudoUser   bool
		mainRev      string
		reviewed     string
		noPlan       bool
		activateFail bool
		want         string
		wantProfile  bool
		wantSudo     bool
		wantActivate bool
		wantRollback bool
	}{
		{name: "switch", wantProfile: true, wantActivate: true},
		{name: "legacy activate-user", activateUser: "#!/bin/sh\necho hi\n", wantProfile: true, wantSudo: true, wantActivate: true},
		{name: "legacy activate-user without SUDO_USER", activateUser: "#!/bin/sh\necho hi\n", noSudoUser: true, want: "SUDO_USER", wantProfile: true, wantRollback: true},
		{name: "activation fails", activateFail: true, want: "App Management", wantProfile: true, wantActivate: true, wantRollback: true},
		{name: "main moved", mainRev: revB, want: "main moved since the review"},
		{name: "another plan than reviewed", reviewed: "/nix/store/other-darwin-system", want: "not the one reviewed"},
		{name: "no plan", noPlan: true, want: "no plan"},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			system := fakeSystem(t, tt.activateUser)
			d, f, _ := newTestHost(t, system)
			if tt.noSudoUser {
				d.SudoUser = ""
			}
			if !tt.noPlan {
				if err := d.Plan(context.Background()); err != nil {
					t.Fatal(err)
				}
			}
			if tt.mainRev != "" {
				f.set("git ls-remote "+repo+" refs/heads/main", reply{out: tt.mainRev + "\trefs/heads/main\n"})
			}
			profile := d.NixEnv + " -p /nix/var/nix/profiles/system --set " + system
			sudo := "/usr/bin/sudo --user=michaelbrusegard --set-home -- " + system + "/activate-user"
			activate := system + "/activate"
			rollback := d.NixEnv + " -p /nix/var/nix/profiles/system --rollback"
			for _, key := range []string{profile, sudo, activate, rollback} {
				f.set(key, reply{})
			}
			if tt.activateFail {
				f.set(activate, reply{err: &ExitError{Command: activate, Code: 1, Detail: "navigate to System Settings > Privacy & Security > App Management."}})
			}
			reviewed := system
			if tt.reviewed != "" {
				reviewed = tt.reviewed
			}
			checkErr(t, d.Apply(context.Background(), revA, reviewed, ""), tt.want)
			for key, want := range map[string]bool{profile: tt.wantProfile, sudo: tt.wantSudo, activate: tt.wantActivate, rollback: tt.wantRollback} {
				if got := f.ran(key); got != want {
					t.Errorf("ran %q = %v, want %v", key, got, want)
				}
			}
			_, err := os.Stat(d.planFile())
			if removed := errors.Is(err, os.ErrNotExist); removed != (tt.want == "" || tt.noPlan) {
				t.Errorf("plan file removed = %v after %q", removed, tt.want)
			}
			_, err = os.Lstat(d.root())
			if removed := errors.Is(err, os.ErrNotExist); removed != (tt.want == "" || tt.noPlan) {
				t.Errorf("gc root removed = %v after %q", removed, tt.want)
			}
		})
	}
}

func TestDarwinIsSerialized(t *testing.T) {
	d, f, _ := newTestHost(t, darwinNew)
	if err := d.Plan(context.Background()); err != nil {
		t.Fatal(err)
	}
	release, err := d.lock()
	if err != nil {
		t.Fatal(err)
	}
	defer release()
	checkErr(t, d.Plan(context.Background()), "busy")
	checkErr(t, d.Apply(context.Background(), revA, darwinNew, ""), "busy")
	if f.called("/nix/store/nix/bin/nix-env") {
		t.Fatal("applied while another run held the lock")
	}
}

func TestStdinFields(t *testing.T) {
	got, err := stdinFields(strings.NewReader(revA+" "+darwinNew+"\n"), 2, 3)
	if err != nil || !slices.Equal(got, []string{revA, darwinNew}) {
		t.Fatalf("got %q %v", got, err)
	}
	if _, err := stdinFields(strings.NewReader(""), 2, 3); err == nil {
		t.Fatal("accepted an empty stdin")
	}
	if _, err := stdinFields(strings.NewReader("a b c d\n"), 2, 3); err == nil {
		t.Fatal("accepted four fields")
	}
}

func TestDarwinApplyWithoutPlanIsStale(t *testing.T) {
	d, _, _ := newTestHost(t, fakeSystem(t, ""))
	if err := d.Apply(context.Background(), revA, "/nix/store/other-darwin-system", ""); !errors.Is(err, errNotReviewed) {
		t.Fatalf("got %v, want it to mark the plan as not reviewed", err)
	}
}

func TestPlanFetchesMainByBranchFirst(t *testing.T) {
	d, f, _ := newTestHost(t, darwinNew)
	fetch := "nix flake metadata --refresh git+ssh://git@github.com/michaelbrusegard/infra.git?ref=main"
	f.set(fetch, reply{})
	if err := d.Plan(context.Background()); err != nil {
		t.Fatal(err)
	}
	build := slices.IndexFunc(f.calls, func(c string) bool { return strings.HasPrefix(c, "nix build ") })
	if i := slices.Index(f.calls, fetch); i < 0 || i > build {
		t.Fatalf("calls = %v", f.calls)
	}
}
