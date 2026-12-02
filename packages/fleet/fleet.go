package main

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	"slices"
	"strings"
	"sync"
	"time"
)

const (
	pkexec        = "/run/wrappers/bin/pkexec"
	systemProfile = "/nix/var/nix/profiles/system"
	currentSystem = "/run/current-system"
	bootedSystem  = "/run/booted-system"
	hostHelper    = "/run/current-system/sw/bin/fleet-host"
	authorized    = "fleet:authorized"
	mainRepo      = "git@github.com:michaelbrusegard/infra.git"

	maxEvaluations = 2
	refreshTail    = 30 * time.Second
)

var (
	errMainMoved   = errors.New("main moved since the review; plan again")
	errNotReviewed = errors.New("the plan is not the one reviewed; plan again")
)

func staleError(err error) bool {
	return slices.ContainsFunc([]error{errMainMoved, errNotReviewed}, func(e error) bool {
		return errors.Is(err, e) || err != nil && strings.Contains(err.Error(), e.Error())
	})
}

type App struct {
	Repo     string
	Hostname string
	Shell    string
	NixEnv   string
	Self     string
	Env      map[string]string
	Store    Store
	Runner   Runner
	Now      func() time.Time
	Sleep    func(context.Context, time.Duration) error
	Token    func() string
	GuardDir string
}

func (a *App) localAttention() string {
	dir := a.GuardDir
	if dir == "" {
		dir = guardDir
	}
	state, _ := os.ReadFile(dir + "/state")
	why, _ := os.ReadFile(dir + "/reason")
	return remoteProbe{Guard: strings.TrimSpace(string(state)), Why: strings.TrimSpace(string(why))}.attention()
}

type BusyError struct{ Running string }

func (e *BusyError) Error() string {
	if e.Running == "" {
		return "fleet is busy with another run; wait for it to finish"
	}
	return fmt.Sprintf("fleet is busy with %s; wait for it to finish", e.Running)
}

func (e *BusyError) Unwrap() error { return errBusy }

type syncWriter struct {
	mu sync.Mutex
	w  io.Writer
}

func (s *syncWriter) Write(p []byte) (int, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.w.Write(p)
}

func logf(w io.Writer, format string, args ...any) { _, _ = fmt.Fprintf(w, format, args...) }

func (a *App) run(ctx context.Context, log io.Writer, name string, args ...string) (string, error) {
	return a.Runner.Run(ctx, Command{Name: name, Args: args, Log: log})
}

func (a *App) runIn(ctx context.Context, log io.Writer, limit time.Duration, name string, args ...string) (string, error) {
	return a.runFor(ctx, limit, Command{Name: name, Args: args, Log: log})
}

func (a *App) update(fn func(*Status)) error {
	return a.Store.Update(func(s *Status) error {
		fn(s)
		return nil
	})
}

func (a *App) onHost(name string, fn func(*Status, *Host)) error {
	return a.update(func(s *Status) {
		if h := s.host(name); h != nil {
			fn(s, h)
		}
	})
}

func (a *App) step(name, step string) {
	_ = a.onHost(name, func(_ *Status, h *Host) {
		if h.Run.active() {
			h.Run.Step = step
		}
	})
}

func (a *App) busy() error {
	st, _ := a.Store.Load()
	return &BusyError{Running: string(st.Running)}
}

func (a *App) Locked(fn func() error) error {
	release, err := a.Store.TryRunLock()
	if errors.Is(err, errBusy) {
		return a.busy()
	}
	if err != nil {
		return err
	}
	defer release()
	if err := a.update(func(s *Status) { settle(s, a.Now()) }); err != nil {
		return err
	}
	return fn()
}

func (a *App) Settle() error {
	release, err := a.Store.TryRunLock()
	if errors.Is(err, errBusy) {
		return nil
	}
	if err != nil {
		return err
	}
	defer release()
	st, err := a.Store.Load()
	if err != nil || !settle(&st, a.Now()) {
		return err
	}
	return a.update(func(s *Status) { settle(s, a.Now()) })
}

func resolveRev(ctx context.Context, r Runner, log io.Writer, repo string) (string, error) {
	ctx, cancel := context.WithTimeout(ctx, callTimeout)
	defer cancel()
	out, err := r.Run(ctx, Command{Name: "git", Args: []string{"ls-remote", repo, mainRef}, Log: log})
	if err != nil {
		return "", fmt.Errorf("resolve main: %w", err)
	}
	return parseLsRemote(out)
}

func fetchMain(ctx context.Context, r Runner, log io.Writer, repo string) {
	ctx, cancel := context.WithTimeout(ctx, evalTimeout)
	defer cancel()
	_, _ = r.Run(ctx, Command{Name: "nix", Args: []string{"flake", "metadata", "--refresh", strings.TrimSuffix(flakeRef(repo, ""), "&rev=")}, Log: log})
}

func (a *App) inventory(ctx context.Context, log io.Writer) (string, map[string]Target, error) {
	rev, err := resolveRev(ctx, a.Runner, log, a.Repo)
	if err != nil {
		return "", nil, err
	}
	fetchMain(ctx, a.Runner, log, a.Repo)
	out, err := a.runIn(ctx, log, evalTimeout, "nix", "eval", "--json", flakeRef(a.Repo, rev)+"#fleet.hosts")
	if err != nil {
		return "", nil, fmt.Errorf("evaluate fleet.hosts: %w", err)
	}
	inv := map[string]Target{}
	if err := json.Unmarshal([]byte(out), &inv); err != nil {
		return "", nil, fmt.Errorf("fleet.hosts: %w", err)
	}
	return rev, inv, nil
}

func (a *App) observe(ctx context.Context, log io.Writer, name string, t Target) (string, bool, error) {
	if name == a.Hostname {
		out, err := a.run(ctx, log, "readlink", "-f", currentSystem)
		return strings.TrimSpace(out), a.rebootNeeded(ctx, log, name, t), err
	}
	if t.SSH == "" {
		return "", false, fmt.Errorf("%s has no ssh alias", name)
	}
	p, err := a.probeRemote(ctx, log, string(t.SSH))
	return p.Current, p.rebootNeeded(), err
}

func (a *App) kernel(ctx context.Context, log io.Writer, system string) string {
	out, err := a.run(ctx, log, "readlink", "-f", system+"/kernel")
	if err != nil {
		return ""
	}
	return strings.TrimSpace(out)
}

func (a *App) rebootNeeded(ctx context.Context, log io.Writer, name string, t Target) bool {
	if name != a.Hostname || t.Role != roleWorkstation {
		return false
	}
	booted, running := a.kernel(ctx, log, bootedSystem), a.kernel(ctx, log, currentSystem)
	return booted != "" && running != "" && booted != running
}

func (a *App) evaluate(ctx context.Context, log io.Writer, rev string, t Target) (string, error) {
	out, err := a.runIn(ctx, log, evalTimeout, "nix", "eval", "--raw", flakeRef(a.Repo, rev)+"#"+t.Attribute+".outPath")
	if err != nil {
		return "", fmt.Errorf("evaluate target: %w", err)
	}
	return strings.TrimSpace(out), nil
}

func (a *App) probe(ctx context.Context, log io.Writer, rev, name string, t Target, known string, evals chan struct{}) Probe {
	p := Probe{Local: name == a.Hostname, Target: known}
	if known == "" {
		evals <- struct{}{}
		target, err := a.evaluate(ctx, log, rev, t)
		<-evals
		if err != nil {
			p.Error = err.Error()
		} else {
			p.Target = target
		}
	}
	if p.Local {
		out, err := a.run(ctx, log, "readlink", "-f", currentSystem)
		if err != nil {
			p.Error = "read the running system: " + err.Error()
		}
		p.Current = strings.TrimSpace(out)
		p.RebootNeeded = a.rebootNeeded(ctx, log, name, t)
		p.Attention = a.localAttention()
		if out, err := a.runIn(ctx, log, callTimeout, a.Shell, "-c", factsScript); err == nil {
			p.Facts = parseFacts(out, a.Now())
		}
		return p
	}
	if t.SSH == "" {
		p.Error = name + " has no ssh alias"
		return p
	}
	alias := t.SSH
	if t.Check != "" {
		alias = t.Check
	}
	remote, err := a.probeRemote(ctx, log, string(alias))
	if err != nil {
		p.Asleep = t.Check != ""
		p.Offline = !p.Asleep
		return p
	}
	p.Current = remote.Current
	p.Facts = remote.Facts
	p.RebootNeeded = remote.rebootNeeded()
	p.Attention = remote.attention()
	if holder := remote.lockedBy(); holder != a.Hostname {
		p.LockedBy = holder
	}
	return p
}

func (a *App) Refresh(ctx context.Context) error {
	file, err := a.Store.Log("refresh")
	if err != nil {
		return err
	}
	defer func() { _ = file.Close() }()
	log := &syncWriter{w: file}
	if err := a.update(func(s *Status) { markRefreshing(s, a.Now()) }); err != nil {
		return err
	}
	rev, inv, err := a.inventory(ctx, log)
	if err != nil {
		_ = a.update(func(s *Status) {
			s.CheckedAt = at(a.Now())
			s.Error = NullString(err.Error())
			finishRefreshing(s, err, a.Now())
		})
		return err
	}
	if err := a.Store.SaveInventory(inv); err != nil {
		return err
	}
	old, err := a.Store.Load()
	if err != nil {
		return err
	}
	probes := map[string]Probe{}
	evals := make(chan struct{}, maxEvaluations)
	var mu sync.Mutex
	var wg sync.WaitGroup
	for name, t := range inv {
		wg.Go(func() {
			p := a.probe(ctx, log, rev, name, t, knownTarget(old, rev, name), evals)
			mu.Lock()
			probes[name] = p
			mu.Unlock()
		})
	}
	wg.Wait()
	pruned := a.Store.PruneRoots()
	return errors.Join(pruned, a.update(func(s *Status) {
		*s = mergeRefresh(*s, rev, inv, probes, a.Now())
		s.Controller = a.Hostname
		finishRefreshing(s, nil, a.Now())
	}))
}

func localSwitchScript(nixEnv string) string {
	inner := fmt.Sprintf(`%s -p %s --set "$1" && "$1"/bin/switch-to-configuration switch`, nixEnv, systemProfile)
	return fmt.Sprintf(`echo %s && exec %s/systemd-run --unit=%s --collect --quiet --wait --pipe --setenv=PATH=%s %s/sh -c %s fleet-switch "$1"`,
		authorized, systemBin, switchUnit, systemBin, systemBin, shellQuote(inner))
}

func (a *App) switchWorkstation(ctx context.Context, log io.Writer, name, target string) error {
	script := localSwitchScript(a.NixEnv)
	var mu sync.Mutex
	authed := false
	_, err := a.Runner.Run(ctx, Command{
		Name: pkexec,
		Args: []string{a.Shell, "-c", script, "sh", target},
		Log:  log,
		OnLine: func(line string) {
			if line != authorized {
				return
			}
			mu.Lock()
			authed = true
			mu.Unlock()
			a.step(name, stepActivating)
		},
	})
	mu.Lock()
	defer mu.Unlock()
	if exitErr, ok := errors.AsType[*ExitError](err); ok && !authed && (exitErr.Code == 126 || exitErr.Code == 127) {
		return errors.New("the password prompt was dismissed or not authorized")
	}
	if err != nil {
		return fmt.Errorf("switch: %w", err)
	}
	return nil
}

func (a *App) Start(ctx context.Context, action string, args []string) error {
	if err := a.awaitRefresh(ctx); err != nil {
		return err
	}
	st, err := a.Store.Load()
	if err != nil {
		return err
	}
	unit, command, why := "fleet-refresh", []string{"status", "--refresh"}, ""
	switch action {
	case actionRefresh:
		if len(args) != 0 {
			return errors.New("refresh takes no host")
		}
	case actionPlan:
		if len(args) != 1 {
			return errors.New("plan needs a host")
		}
		if err := canPlan(st, args[0]); err != nil {
			return err
		}
		unit, command, why = "fleet-"+args[0], []string{action, args[0]}, "Updating "+args[0]
	case actionApply:
		if len(args) != 3 {
			return errors.New("apply needs a host and the reviewed rev and target")
		}
		if err := canApplyReviewed(st, args[0], args[1], args[2]); err != nil {
			return err
		}
		unit, command, why = "fleet-"+args[0], append([]string{action}, args...), "Updating "+args[0]
	case actionRestart:
		if len(args) != 1 {
			return errors.New("restart needs a host or cluster")
		}
		if err := canRestart(st, args[0]); err != nil {
			return err
		}
		unit, command, why = "fleet-"+args[0], []string{action, args[0]}, "Restarting "+args[0]
	case actionWake:
		if len(args) != 1 {
			return errors.New("wake needs a host")
		}
		if err := canWake(st, args[0]); err != nil {
			return err
		}
		unit, command = "fleet-"+args[0], []string{action, args[0]}
	default:
		return fmt.Errorf("unknown action %q; use plan, apply, restart, wake or refresh", action)
	}
	release, err := a.Store.TryRunLock()
	if errors.Is(err, errBusy) {
		return a.busy()
	}
	if err != nil {
		return err
	}
	release()
	units, err := a.Runner.Run(ctx, Command{Name: "systemctl", Args: []string{
		"--user", "list-units", "--plain", "--no-legend", "--state=activating,active,deactivating", "fleet-*.service",
	}})
	if err != nil {
		return fmt.Errorf("list running fleet units: %w", err)
	}
	if running := activeRun(units); running != "" {
		return &BusyError{Running: running}
	}
	run := []string{"--user", "--unit=" + unit, "--collect", "--quiet"}
	for _, k := range sortedKeys(a.Env) {
		run = append(run, "--setenv="+k+"="+a.Env[k])
	}
	if why != "" {
		run = append(run, "systemd-inhibit", "--what=sleep", "--mode=block", "--who=fleet", "--why="+why)
	}
	run = append(run, a.Self)
	run = append(run, command...)
	_, err = a.Runner.Run(ctx, Command{Name: "systemd-run", Args: run})
	return err
}

func (a *App) awaitRefresh(ctx context.Context) error {
	deadline := a.Now().Add(refreshTail)
	for {
		release, err := a.Store.TryRunLock()
		if err == nil {
			defer release()
			return a.update(func(s *Status) { settle(s, a.Now()) })
		}
		if !errors.Is(err, errBusy) {
			return err
		}
		st, _ := a.Store.Load()
		if st.Running != "" || a.Now().After(deadline) {
			return nil
		}
		if err := a.pause(ctx); err != nil {
			return err
		}
	}
}
