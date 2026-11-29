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
)

const deprecatedActivateUser = "# nix-darwin: deprecated"

type Darwin struct {
	Repo      string
	Attribute string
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

func (d *Darwin) run(ctx context.Context, name string, args ...string) (string, error) {
	return d.Runner.Run(ctx, Command{Name: name, Args: args, Log: d.Log})
}

func (d *Darwin) planFile() string { return filepath.Join(d.StateDir, "plan.json") }

func (d *Darwin) Plan(ctx context.Context) error {
	rev, err := resolveRev(ctx, d.Runner, d.Log, d.Repo)
	if err != nil {
		return err
	}
	out, err := d.run(ctx, "nix", "build", flakeRef(d.Repo, rev)+"#"+d.Attribute, "--no-link", "--print-out-paths")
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
	if err := os.MkdirAll(d.StateDir, 0o700); err != nil {
		return err
	}
	if err := writeJSON(d.planFile(), savedPlan{Rev: rev, Path: path}); err != nil {
		return err
	}
	return json.NewEncoder(d.Out).Encode(plan)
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

func (d *Darwin) Apply(ctx context.Context) error {
	var saved savedPlan
	if err := readJSON(d.planFile(), &saved); err != nil {
		return err
	}
	if saved.Rev == "" || saved.Path == "" {
		return errors.New("there is no plan; run fleet-darwin plan first")
	}
	rev, err := resolveRev(ctx, d.Runner, d.Log, d.Repo)
	if err != nil {
		return err
	}
	if rev != saved.Rev {
		return fmt.Errorf("main moved from %s to %s since the plan; plan again", saved.Rev, rev)
	}
	if _, err := d.run(ctx, d.NixEnv, "-p", systemProfile, "--set", saved.Path); err != nil {
		return fmt.Errorf("set the system profile: %w", err)
	}
	if needsActivateUser(saved.Path) {
		if d.SudoUser == "" {
			return errors.New("SUDO_USER is not set, so the legacy activate-user script cannot run")
		}
		if _, err := d.run(ctx, "/usr/bin/sudo", "--user="+d.SudoUser, "--set-home", "--", saved.Path+"/activate-user"); err != nil {
			return fmt.Errorf("activate-user: %w", err)
		}
	}
	if _, err := d.run(ctx, saved.Path+"/activate"); err != nil {
		return fmt.Errorf("activate: %w", err)
	}
	return os.Remove(d.planFile())
}
