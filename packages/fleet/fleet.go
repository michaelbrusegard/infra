package main

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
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
	darwinHelper  = "/run/current-system/sw/bin/fleet-darwin"
	authorized    = "fleet:authorized"
	mainRepo      = "git@github.com:michaelbrusegard/infra.git"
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

func sshArgs(alias string, remote ...string) []string {
	return append([]string{"-o", "BatchMode=yes", "-o", "ConnectTimeout=10", alias}, remote...)
}

func (a *App) run(ctx context.Context, log io.Writer, name string, args ...string) (string, error) {
	return a.Runner.Run(ctx, Command{Name: name, Args: args, Log: log})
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
	out, err := r.Run(ctx, Command{Name: "git", Args: []string{"ls-remote", repo, mainRef}, Log: log})
	if err != nil {
		return "", fmt.Errorf("resolve main: %w", err)
	}
	return parseLsRemote(out)
}

func (a *App) inventory(ctx context.Context, log io.Writer) (string, map[string]Target, error) {
	rev, err := resolveRev(ctx, a.Runner, log, a.Repo)
	if err != nil {
		return "", nil, err
	}
	out, err := a.run(ctx, log, "nix", "eval", "--json", flakeRef(a.Repo, rev)+"#fleet.hosts")
	if err != nil {
		return "", nil, fmt.Errorf("evaluate fleet.hosts: %w", err)
	}
	inv := map[string]Target{}
	if err := json.Unmarshal([]byte(out), &inv); err != nil {
		return "", nil, fmt.Errorf("fleet.hosts: %w", err)
	}
	return rev, inv, nil
}

func (a *App) current(ctx context.Context, log io.Writer, name string, t Target) (string, error) {
	if name == a.Hostname {
		out, err := a.run(ctx, log, "readlink", "-f", currentSystem)
		return strings.TrimSpace(out), err
	}
	if t.SSH == "" {
		return "", fmt.Errorf("%s has no ssh alias", name)
	}
	out, err := a.run(ctx, log, "ssh", sshArgs(string(t.SSH), "readlink", currentSystem)...)
	return strings.TrimSpace(out), err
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
	out, err := a.run(ctx, log, "nix", "eval", "--raw", flakeRef(a.Repo, rev)+"#"+t.Attribute+".outPath")
	if err != nil {
		return "", fmt.Errorf("evaluate target: %w", err)
	}
	return strings.TrimSpace(out), nil
}

func (a *App) probe(ctx context.Context, log io.Writer, rev, name string, t Target, known string) Probe {
	p := Probe{Local: name == a.Hostname, Target: known}
	if known == "" {
		target, err := a.evaluate(ctx, log, rev, t)
		if err != nil {
			p.Error = err.Error()
		} else {
			p.Target = target
		}
	}
	current, err := a.current(ctx, log, name, t)
	switch {
	case err == nil:
		p.Current = current
	case p.Local || t.SSH == "":
		p.Error = "read the running system: " + err.Error()
	default:
		p.Offline = true
	}
	p.RebootNeeded = a.rebootNeeded(ctx, log, name, t)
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
	var mu sync.Mutex
	var wg sync.WaitGroup
	for name, t := range inv {
		wg.Go(func() {
			p := a.probe(ctx, log, rev, name, t, knownTarget(old, rev, name))
			mu.Lock()
			probes[name] = p
			mu.Unlock()
		})
	}
	wg.Wait()
	return errors.Join(a.update(func(s *Status) {
		*s = mergeRefresh(*s, rev, inv, probes, a.Now())
		finishRefreshing(s, nil, a.Now())
	}), a.Store.PruneRoots())
}

func (a *App) target(name string) (Status, Host, Target, error) {
	st, err := a.Store.Load()
	if err != nil {
		return st, Host{}, Target{}, err
	}
	h, err := managed(st, name)
	if err != nil {
		return st, Host{}, Target{}, err
	}
	inv, err := a.Store.Inventory()
	if err != nil {
		return st, *h, Target{}, err
	}
	t, ok := inv[name]
	if !ok {
		return st, *h, t, fmt.Errorf("%s is missing from the inventory; refresh first", name)
	}
	return st, *h, t, nil
}

func (a *App) begin(name, action, step string, check func(Status) error) (io.WriteCloser, error) {
	err := a.Store.Update(func(s *Status) error {
		if err := check(*s); err != nil {
			return err
		}
		s.Running = NullString(name)
		s.host(name).Run = startRun(action, step, a.Now())
		return nil
	})
	if err != nil {
		return nil, err
	}
	log, err := a.Store.Log(name)
	if err != nil {
		return nil, errors.Join(err, a.onHost(name, func(s *Status, h *Host) {
			s.Running = ""
			finish(h.Run, err, a.Now())
		}))
	}
	return log, nil
}

func (a *App) Plan(ctx context.Context, name string) error {
	st, h, t, err := a.target(name)
	if err != nil {
		return err
	}
	log, err := a.begin(name, actionPlan, stepBuilding, func(s Status) error { return canPlan(s, name) })
	if err != nil {
		return err
	}
	defer func() { _ = log.Close() }()
	var plan Plan
	if h.Role == roleMac {
		plan, err = a.planMac(ctx, log, name, t)
	} else {
		plan, err = a.planWorkstation(ctx, log, string(st.Rev), h, t)
	}
	if err != nil {
		logf(log, "plan failed: %v\n", err)
	}
	return errors.Join(err, a.onHost(name, func(s *Status, h *Host) {
		s.Running = ""
		h.Plan = nil
		if err == nil {
			h.Plan = &plan
		}
		finish(h.Run, err, a.Now())
	}), a.Store.PruneRoots())
}

func (a *App) planWorkstation(ctx context.Context, log io.Writer, rev string, h Host, t Target) (Plan, error) {
	out, err := a.run(ctx, log, "nix", "build", flakeRef(a.Repo, rev)+"#"+t.Attribute, "--out-link", a.Store.Root(h.Name), "--print-out-paths")
	if err != nil {
		return Plan{}, fmt.Errorf("build: %w", err)
	}
	path := lastLine([]byte(out))
	if path != string(h.Target) {
		return Plan{}, fmt.Errorf("the build produced %s, not the evaluated target %s", path, h.Target)
	}
	a.step(h.Name, stepDiffing)
	out, err = a.run(ctx, log, "nvd", "--color", "never", "diff", currentSystem, path)
	if err != nil {
		return Plan{}, fmt.Errorf("diff: %w", err)
	}
	plan := parseNvd(out)
	plan.Rev = rev
	plan.Target = path
	plan.Kernel = a.kernel(ctx, log, currentSystem) != a.kernel(ctx, log, path)
	return plan, nil
}

func (a *App) planMac(ctx context.Context, log io.Writer, name string, t Target) (Plan, error) {
	out, err := a.run(ctx, log, "ssh", sshArgs(string(t.SSH), "sudo", "-n", darwinHelper, "plan")...)
	if err != nil {
		return Plan{}, fmt.Errorf("plan on %s: %w", name, err)
	}
	var plan Plan
	if err := json.Unmarshal([]byte(out), &plan); err != nil {
		return Plan{}, fmt.Errorf("fleet-darwin plan printed something other than a plan: %w", err)
	}
	if plan.Changes == nil {
		plan.Changes = []Change{}
	}
	if plan.AddedNames == nil {
		plan.AddedNames = []string{}
	}
	if plan.RemovedNames == nil {
		plan.RemovedNames = []string{}
	}
	st, err := a.Store.Load()
	if err != nil {
		return Plan{}, err
	}
	if plan.Rev != string(st.Rev) {
		logf(log, "%s planned %s, status has %s; refreshing\n", name, plan.Rev, st.Rev)
		if err := a.Refresh(ctx); err != nil {
			return Plan{}, err
		}
		if st, err = a.Store.Load(); err != nil {
			return Plan{}, err
		}
	}
	h := st.host(name)
	if h == nil || !planMatches(&plan, string(st.Rev), string(h.Target)) {
		return Plan{}, fmt.Errorf("%s built %s at %s, which is not what main evaluates to", name, plan.Target, plan.Rev)
	}
	return plan, nil
}

func (a *App) unchanged(ctx context.Context, log io.Writer, rev, target string, t Target) error {
	latest, err := resolveRev(ctx, a.Runner, log, a.Repo)
	if err != nil {
		return err
	}
	if latest != rev {
		return fmt.Errorf("main is at %s, not the reviewed %s: %w", latest, rev, errMainMoved)
	}
	built, err := a.evaluate(ctx, log, rev, t)
	if err != nil {
		return err
	}
	if built != target {
		return fmt.Errorf("main evaluates to %s, not the reviewed %s: %w", built, target, errMainMoved)
	}
	return nil
}

func (a *App) Apply(ctx context.Context, name, rev, target string) error {
	_, h, t, err := a.target(name)
	if err != nil {
		return err
	}
	first := stepActivating
	if h.Role == roleWorkstation {
		first = stepEvaluating
	}
	log, err := a.begin(name, actionApply, first, func(s Status) error { return canApplyReviewed(s, name, rev, target) })
	if err != nil {
		return err
	}
	defer func() { _ = log.Close() }()
	if h.Role == roleMac {
		_, err = a.Runner.Run(ctx, Command{
			Name:  "ssh",
			Args:  sshArgs(string(t.SSH), "sudo", "-n", darwinHelper, "apply"),
			Log:   log,
			Stdin: rev + " " + target + "\n",
		})
	} else if err = a.unchanged(ctx, log, rev, target, t); err == nil {
		a.step(name, stepWaiting)
		err = a.switchWorkstation(ctx, log, name, target)
	}
	stale := staleError(err)
	a.step(name, stepChecking)
	current, checkErr := a.current(ctx, log, name, t)
	reboot := a.rebootNeeded(ctx, log, name, t)
	switch {
	case err != nil:
	case checkErr != nil:
		err = fmt.Errorf("read the running system: %w", checkErr)
	case current != target:
		err = fmt.Errorf("%s still runs %s", name, current)
	}
	if err != nil {
		logf(log, "apply failed: %v\n", err)
	}
	return errors.Join(err, a.onHost(name, func(s *Status, h *Host) {
		s.Running = ""
		if checkErr == nil {
			h.Current = NullString(current)
			h.State = stateOf(Probe{Current: current, Target: string(h.Target)})
		}
		if h.State == stateCurrent || stale {
			h.Plan = nil
		}
		h.RebootNeeded = reboot
		finish(h.Run, err, a.Now())
	}), a.Store.PruneRoots())
}

func (a *App) switchWorkstation(ctx context.Context, log io.Writer, name, target string) error {
	script := fmt.Sprintf(`echo %s && %s -p %s --set "$1" && "$1"/bin/switch-to-configuration switch`, authorized, a.NixEnv, systemProfile)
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

func (a *App) Cancel(name string) error {
	err := a.Store.Update(func(s *Status) error {
		if err := canCancel(*s, name); err != nil {
			return err
		}
		s.host(name).Plan = nil
		return nil
	})
	if err != nil {
		return err
	}
	return a.Store.PruneRoots()
}

func (a *App) Start(ctx context.Context, action string, args []string) error {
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
	default:
		return fmt.Errorf("unknown action %q; use plan, apply or refresh", action)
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
