package main

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"strings"
	"syscall"
)

const deprecatedActivateUser = "# nix-darwin: deprecated"

type HostSide struct {
	Repo      string
	Attribute string
	Platform  string
	NixEnv    string
	StateDir  string
	SudoUser  string
	Runner    Runner
	Log       io.Writer
	Out       io.Writer
}

type savedPlan struct {
	Rev  string `json:"rev"`
	Path string `json:"path"`
}

func (d *HostSide) run(ctx context.Context, name string, args ...string) (string, error) {
	return d.Runner.Run(ctx, Command{Name: name, Args: args, Log: d.Log})
}

func (d *HostSide) planFile() string { return filepath.Join(d.StateDir, "plan.json") }

func (d *HostSide) root() string { return filepath.Join(d.StateDir, "result") }

func (d *HostSide) lock() (func(), error) {
	if err := os.MkdirAll(d.StateDir, 0o700); err != nil {
		return nil, err
	}
	f, err := flock(filepath.Join(d.StateDir, "lock"), syscall.LOCK_EX|syscall.LOCK_NB)
	if errors.Is(err, errBusy) {
		return nil, errors.New("fleet-host is busy with another plan or apply")
	}
	if err != nil {
		return nil, err
	}
	return func() { _ = f.Close() }, nil
}

func removeIfPresent(path string) error {
	if err := os.Remove(path); err != nil && !errors.Is(err, os.ErrNotExist) {
		return err
	}
	return nil
}

func (d *HostSide) Plan(ctx context.Context) error {
	release, err := d.lock()
	if err != nil {
		return err
	}
	defer release()
	if d.Platform != platformDarwin {
		if state, _ := d.run(ctx, "systemctl", append([]string{"is-active"}, strings.Fields(busyUnits)...)...); !idleStates(state) {
			return errors.New("a switch may still be running here; plan again once it has finished")
		}
	}
	if err := removeIfPresent(d.planFile()); err != nil {
		return err
	}
	rev, err := resolveRev(ctx, d.Runner, d.Log, d.Repo)
	if err != nil {
		return err
	}
	fetchMain(ctx, d.Runner, d.Log, d.Repo)
	out, err := d.run(ctx, "nix", "build", flakeRef(d.Repo, rev)+"#"+d.Attribute, "--out-link", d.root(), "--print-out-paths")
	if err != nil {
		return fmt.Errorf("build: %w", err)
	}
	path := lastLine([]byte(out))
	if !filepath.IsAbs(path) {
		return fmt.Errorf("the build printed %q, not a store path", path)
	}
	out, err = d.run(ctx, "nvd", "--color", "never", "diff", currentSystem, path)
	if err != nil {
		return fmt.Errorf("diff: %w", err)
	}
	plan := parseNvd(out)
	plan.Rev = rev
	plan.Target = path
	if d.Platform != platformDarwin {
		running, _ := filepath.EvalSymlinks(currentSystem + "/kernel")
		next, _ := filepath.EvalSymlinks(path + "/kernel")
		plan.Kernel = running != next
	}
	if err := writeJSON(d.planFile(), savedPlan{Rev: rev, Path: path}); err != nil {
		return err
	}
	return json.NewEncoder(d.Out).Encode(plan)
}

func (d *HostSide) Confirm(token string) error {
	if !tokenPattern.MatchString(token) {
		return errors.New("not a confirmation token")
	}
	return os.WriteFile(guardDir+"/confirm", []byte(token+"\n"), 0o600)
}

func needsActivateUser(system string) bool {
	script := filepath.Join(system, "activate-user")
	info, err := os.Stat(script)
	if err != nil || info.Mode()&0o111 == 0 {
		return false
	}
	content, err := os.ReadFile(script)
	if err != nil {
		return false
	}
	for line := range strings.Lines(string(content)) {
		if strings.TrimRight(line, "\n") == deprecatedActivateUser {
			return false
		}
	}
	return true
}

func (d *HostSide) Apply(ctx context.Context, rev, target, token string) error {
	release, err := d.lock()
	if err != nil {
		return err
	}
	defer release()
	if d.Platform != platformDarwin {
		state, _ := os.ReadFile(guardDir + "/state")
		why, _ := os.ReadFile(guardDir + "/reason")
		if attention := (remoteProbe{Guard: strings.TrimSpace(string(state)), Why: strings.TrimSpace(string(why))}).attention(); attention != "" {
			return fmt.Errorf("this machine needs a hand first: %s", attention)
		}
	}
	var saved savedPlan
	if err := readJSON(d.planFile(), &saved); err != nil {
		return err
	}
	if saved.Rev == "" || saved.Path == "" {
		return fmt.Errorf("there is no plan: %w", errNotReviewed)
	}
	if saved != (savedPlan{Rev: rev, Path: target}) {
		return fmt.Errorf("it planned %s at %s, not the reviewed %s at %s: %w", saved.Path, saved.Rev, target, rev, errNotReviewed)
	}
	latest, err := resolveRev(ctx, d.Runner, d.Log, d.Repo)
	if err != nil {
		return err
	}
	if latest != saved.Rev {
		return fmt.Errorf("main is at %s, not the reviewed %s: %w", latest, saved.Rev, errMainMoved)
	}
	if d.Platform != platformDarwin {
		if !tokenPattern.MatchString(token) {
			return errors.New("a guarded switch needs the controller's token")
		}
		if _, err := d.run(ctx, "systemd-run", guardUnit(saved.Path, token, guardSeconds)...); err != nil {
			return fmt.Errorf("start the guarded switch: %w", err)
		}
		return os.Remove(d.planFile())
	}
	if _, err := d.run(ctx, d.NixEnv, "-p", systemProfile, "--set", saved.Path); err != nil {
		return fmt.Errorf("set the system profile: %w", err)
	}
	if err := d.activateDarwin(ctx, saved.Path); err != nil {
		if _, undo := d.run(ctx, d.NixEnv, "-p", systemProfile, "--rollback"); undo != nil {
			return errors.Join(err, fmt.Errorf("roll the system profile back: %w", undo))
		}
		return err
	}
	return errors.Join(os.Remove(d.planFile()), removeIfPresent(d.root()))
}

func (d *HostSide) activateDarwin(ctx context.Context, system string) error {
	if needsActivateUser(system) {
		if d.SudoUser == "" {
			return errors.New("SUDO_USER is not set, so the legacy activate-user script cannot run")
		}
		if _, err := d.run(ctx, "/usr/bin/sudo", "--user="+d.SudoUser, "--set-home", "--", system+"/activate-user"); err != nil {
			return fmt.Errorf("activate-user: %w", err)
		}
	}
	if _, err := d.run(ctx, system+"/activate"); err != nil {
		return fmt.Errorf("activate: %w", err)
	}
	return nil
}

func (d *HostSide) Restart(ctx context.Context) error {
	if d.Platform == platformDarwin {
		return errors.New("restart a Mac from its own menu")
	}
	release, err := d.lock()
	if err != nil {
		return err
	}
	defer release()
	state, _ := os.ReadFile(guardDir + "/state")
	why, _ := os.ReadFile(guardDir + "/reason")
	if attention := (remoteProbe{Guard: strings.TrimSpace(string(state)), Why: strings.TrimSpace(string(why))}).attention(); attention != "" {
		return fmt.Errorf("this machine needs a hand first: %s", attention)
	}
	if busy, _ := d.run(ctx, "systemctl", append([]string{"is-active"}, strings.Fields(busyUnits)...)...); !idleStates(busy) {
		return errors.New("a switch or restart may still be running here; try again once it has finished")
	}
	if _, err := d.run(ctx, "systemd-run", "--unit="+rebootUnit, "--collect", "--quiet", "--on-active=3", "systemctl", "reboot"); err != nil {
		return fmt.Errorf("schedule the restart: %w", err)
	}
	return nil
}
