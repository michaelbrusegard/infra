package main

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"strings"
	"sync"
)

type job struct {
	log   io.WriteCloser
	rev   string
	nodes []string
	all   []string
	inv   map[string]Target
}

func (a *App) begin(name, action, step string, check func(Status) error, pick func(*Host) bool) (*job, error) {
	inv, err := a.Store.Inventory()
	if err != nil {
		return nil, err
	}
	j := &job{inv: inv}
	err = a.Store.Update(func(s *Status) error {
		if err := check(*s); err != nil {
			return err
		}
		hosts := members(s, name)
		for _, h := range hosts {
			if _, ok := inv[h.Name]; !ok {
				return fmt.Errorf("%s is missing from the inventory; refresh first", h.Name)
			}
		}
		s.Running = NullString(name)
		j.rev = string(s.Rev)
		for _, h := range hosts {
			j.all = append(j.all, h.Name)
			if pick(h) {
				j.nodes = append(j.nodes, h.Name)
				h.Run = startRun(action, step, a.Now())
			}
		}
		return nil
	})
	if err != nil {
		return nil, err
	}
	if j.log, err = a.Store.Log(name); err != nil {
		return nil, errors.Join(err, a.end(j, err))
	}
	return j, nil
}

func (a *App) end(j *job, err error) error {
	return a.update(func(s *Status) {
		s.Running = ""
		for _, name := range j.nodes {
			if h := s.host(name); h != nil && h.Run.active() {
				finish(h.Run, err, a.Now())
			}
		}
	})
}

func (a *App) finishNode(name string, err error) {
	_ = a.onHost(name, func(_ *Status, h *Host) { finish(h.Run, err, a.Now()) })
}

func (a *App) Plan(ctx context.Context, name string) error {
	if err := a.catchUp(ctx); err != nil {
		return err
	}
	j, err := a.begin(name, actionPlan, stepBuilding, func(s Status) error { return canPlan(s, name) }, func(h *Host) bool { return h.State == stateBehind })
	if err != nil {
		return err
	}
	defer func() { _ = j.log.Close() }()
	log := &syncWriter{w: j.log}
	st, err := a.Store.Load()
	if err != nil {
		return errors.Join(err, a.end(j, err))
	}
	var mu sync.Mutex
	var errs []error
	var wg sync.WaitGroup
	for _, node := range j.nodes {
		h := *st.host(node)
		wg.Go(func() {
			plan, err := a.planHost(ctx, log, j.rev, h, j.inv[node])
			if err != nil {
				logf(log, "%s: plan failed: %v\n", node, err)
				mu.Lock()
				errs = append(errs, fmt.Errorf("%s: %w", node, err))
				mu.Unlock()
			}
			_ = a.onHost(node, func(_ *Status, h *Host) {
				h.Plan = nil
				if err == nil {
					h.Plan = &plan
				}
				finish(h.Run, err, a.Now())
			})
		})
	}
	wg.Wait()
	err = errors.Join(errs...)
	return errors.Join(err, a.end(j, err), a.Store.PruneRoots())
}

func (a *App) catchUp(ctx context.Context) error {
	latest, err := resolveRev(ctx, a.Runner, io.Discard, a.Repo)
	if err != nil {
		return err
	}
	if st, err := a.Store.Load(); err == nil && string(st.Rev) == latest {
		return nil
	}
	return a.Refresh(ctx)
}

func (a *App) planHost(ctx context.Context, log io.Writer, rev string, h Host, t Target) (Plan, error) {
	switch {
	case h.Name == a.Hostname:
		return a.planWorkstation(ctx, log, rev, h, t)
	case t.Role == roleWorkstation:
		return a.planHelper(ctx, log, h.Name, t)
	default:
		return a.planRemote(ctx, log, rev, h, t)
	}
}

func (a *App) Apply(ctx context.Context, name, rev, targets string) error {
	j, err := a.begin(name, actionApply, stepEvaluating, func(s Status) error { return canApplyReviewed(s, name, rev, targets) }, func(h *Host) bool { return h.Plan != nil })
	if err != nil {
		return err
	}
	defer func() { _ = j.log.Close() }()
	st, err := a.Store.Load()
	if err != nil {
		return errors.Join(err, a.end(j, err))
	}
	planned := map[string]string{}
	for _, node := range j.nodes {
		planned[node] = st.host(node).Plan.Target
	}
	if t := j.inv[j.all[0]]; t.Cluster == "" {
		node := j.nodes[0]
		err = a.applyHost(ctx, j.log, node, rev, planned[node], j.inv, nil)
		a.finishNode(node, err)
	} else {
		err = a.walk(ctx, j, actionApply, func(node string) error {
			return a.applyHost(ctx, j.log, node, rev, planned[node], j.inv, j.all)
		})
	}
	if err != nil {
		logf(j.log, "apply failed: %v\n", err)
	}
	return errors.Join(err, a.end(j, err), a.Store.PruneRoots())
}

func (a *App) applyHost(ctx context.Context, log io.Writer, name, rev, target string, inv map[string]Target, cluster []string) error {
	t := inv[name]
	a.step(name, stepEvaluating)
	var err error
	switch {
	case name == a.Hostname:
		if attention := a.localAttention(); attention != "" {
			err = fmt.Errorf("%s needs a hand first: %s", name, attention)
		} else if err = a.unchanged(ctx, log, rev, target, t); err == nil {
			a.step(name, stepWaiting)
			err = a.switchWorkstation(ctx, log, name, target)
		}
	case t.Role == roleWorkstation && t.Platform == platformDarwin:
		a.step(name, stepActivating)
		_, err = a.runFor(ctx, helperTimeout, Command{
			Name:  "ssh",
			Args:  freshArgs(string(t.SSH), sudo, "-n", hostHelper, actionApply),
			Log:   log,
			Stdin: rev + " " + target + "\n",
		})
	case t.Role == roleWorkstation:
		if err = a.unchanged(ctx, log, rev, target, t); err == nil {
			err = a.guarded(ctx, log, name, string(t.SSH), a.workstationHooks(log, t, rev, target))
		}
	default:
		err = a.applyServer(ctx, log, name, rev, target, inv, cluster)
	}
	stale := staleError(err)
	a.step(name, stepChecking)
	current, reboot, checkErr := a.observe(ctx, log, name, t)
	switch {
	case err != nil:
	case checkErr != nil:
		err = fmt.Errorf("read the running system: %w", checkErr)
	case current != target:
		err = fmt.Errorf("%s still runs %s", name, current)
	}
	_ = a.onHost(name, func(_ *Status, h *Host) {
		if checkErr == nil {
			h.Current = NullString(current)
			h.State = stateOf(Probe{Current: current, Target: string(h.Target)})
			h.RebootNeeded = reboot
		}
		if h.State == stateCurrent || stale {
			h.Plan = nil
		}
	})
	return err
}

func (a *App) applyServer(ctx context.Context, log io.Writer, name, rev, target string, inv map[string]Target, cluster []string) error {
	if err := a.unchanged(ctx, log, rev, target, inv[name]); err != nil {
		return err
	}
	a.step(name, stepLocking)
	owners, err := a.jumps(ctx, log, inv)
	if err != nil {
		return err
	}
	if cluster == nil {
		if err := a.carriedStorageHealthy(ctx, log, name, inv, owners); err != nil {
			return fmt.Errorf("not switching: %w", err)
		}
		release, err := a.lockChecked(ctx, log, []string{name}, inv, owners)
		if err != nil {
			return err
		}
		defer release()
	} else if err := a.clusterHealthy(ctx, log, cluster, inv); err != nil {
		return fmt.Errorf("not switching: %w", err)
	}
	return a.guarded(ctx, log, name, string(inv[name].SSH), a.serverHooks(log, name, inv[name], target, inv, owners, cluster))
}

func (a *App) lockChecked(ctx context.Context, log io.Writer, names []string, inv map[string]Target, owners map[string]string) (func(), error) {
	release, err := a.lockAll(ctx, log, names, inv)
	if err != nil {
		return nil, err
	}
	if err := a.blocked(ctx, log, names, inv, owners); err != nil {
		release()
		return nil, err
	}
	for _, name := range names {
		p, err := a.probeRemote(ctx, log, string(inv[name].SSH))
		switch {
		case err != nil:
		case p.attention() != "":
			err = fmt.Errorf("%s needs a hand first: %s", name, p.attention())
		case p.switching():
			err = &BusyError{Running: "a switch still finishing on " + name}
		}
		if err != nil {
			release()
			return nil, err
		}
	}
	return release, nil
}

func (a *App) Restart(ctx context.Context, name string) error {
	j, err := a.begin(name, actionRestart, stepLocking, func(s Status) error { return canRestart(s, name) }, func(h *Host) bool { return h.RebootNeeded })
	if err != nil {
		return err
	}
	defer func() { _ = j.log.Close() }()
	cluster := j.inv[j.all[0]].Cluster != ""
	var relocked []func()
	defer func() {
		for _, r := range relocked {
			r()
		}
	}()
	rebootNode := func(node string) error {
		if err := a.reboot(ctx, j.log, node, j.inv[node]); err != nil {
			return err
		}
		if !cluster {
			return nil
		}
		release, err := a.lock(ctx, j.log, node, j.inv[node])
		if err != nil {
			return fmt.Errorf("lock %s again after its restart: %w", node, err)
		}
		relocked = append(relocked, release)
		a.step(node, stepSettling)
		return a.rejoined(ctx, j.log, node, j.all, j.inv, settleDeadline)
	}
	record := func(node string) error {
		current, reboot, err := a.observe(ctx, j.log, node, j.inv[node])
		if err != nil {
			return fmt.Errorf("read the running system: %w", err)
		}
		return a.onHost(node, func(_ *Status, h *Host) {
			h.Current = NullString(current)
			h.State = stateOf(Probe{Current: current, Target: string(h.Target)})
			h.RebootNeeded = reboot
		})
	}
	restart := func(node string) error {
		if !cluster {
			if err := rebootNode(node); err != nil {
				return err
			}
			return record(node)
		}
		if err := a.clusterHealthy(ctx, j.log, j.all, j.inv); err != nil {
			return fmt.Errorf("not restarting: %w", err)
		}
		mark, err := a.drain(ctx, j.log, node, j.all, j.inv)
		if err != nil {
			return fmt.Errorf("not restarting: %w", err)
		}
		if err := rebootNode(node); err != nil {
			return fmt.Errorf("%w; %s", err, kept(node))
		}
		if err := a.release(ctx, j.log, node, mark, j.all, j.inv); err != nil {
			return err
		}
		return record(node)
	}
	switch {
	case cluster:
		err = a.walk(ctx, j, actionRestart, restart)
	case j.inv[j.nodes[0]].Role == roleWorkstation:
		err = restart(j.nodes[0])
		a.finishNode(j.nodes[0], err)
	default:
		node := j.nodes[0]
		var release func()
		var owners map[string]string
		if owners, err = a.jumps(ctx, j.log, j.inv); err == nil {
			if err = a.carriedStorageHealthy(ctx, j.log, node, j.inv, owners); err != nil {
				err = fmt.Errorf("not restarting: %w", err)
			}
		}
		if err == nil {
			if release, err = a.lockChecked(ctx, j.log, []string{node}, j.inv, owners); err == nil {
				err = restart(node)
				release()
			}
		}
		a.finishNode(node, err)
	}
	if err != nil {
		logf(j.log, "restart failed: %v\n", err)
	}
	return errors.Join(err, a.end(j, err))
}

func (a *App) walk(ctx context.Context, j *job, action string, do func(node string) error) error {
	for _, node := range j.nodes {
		a.step(node, stepQueued)
	}
	first := j.nodes[0]
	a.step(first, stepLocking)
	owners, err := a.jumps(ctx, j.log, j.inv)
	if err != nil {
		return err
	}
	release, err := a.lockChecked(ctx, j.log, j.all, j.inv, owners)
	if err != nil {
		return err
	}
	defer release()
	if err := a.releaseStale(ctx, j.log, j.all, j.inv); err != nil {
		return fmt.Errorf("not starting: %w", err)
	}
	if err := a.clusterHealthy(ctx, j.log, j.all, j.inv); err != nil {
		return fmt.Errorf("not starting: %w", err)
	}
	if err := a.storageHealthy(ctx, j.log, j.all, j.inv); err != nil {
		return fmt.Errorf("not starting: %w", err)
	}
	for i, node := range j.nodes {
		err := do(node)
		if err == nil {
			err = a.storageSettled(ctx, j.log, node, j.all, j.inv)
		}
		a.finishNode(node, err)
		if err != nil {
			skipped := fmt.Errorf("not %s: %s failed", map[string]string{actionApply: "updated", actionRestart: "restarted"}[action], node)
			for _, rest := range j.nodes[i+1:] {
				a.finishNode(rest, skipped)
			}
			return fmt.Errorf("%s: %w", node, err)
		}
	}
	return nil
}

func (a *App) Reboot(ctx context.Context) error {
	state, _ := a.run(ctx, nil, "systemctl", append([]string{"is-active"}, strings.Fields(busyUnits)...)...)
	if !idleStates(state) {
		return errors.New("a switch is running here; restart once it has finished")
	}
	_, err := a.run(ctx, nil, "systemctl", "reboot")
	return err
}

func (a *App) Cancel(name string) error {
	err := a.Store.Update(func(s *Status) error {
		if err := canCancel(*s, name); err != nil {
			return err
		}
		for _, h := range members(s, name) {
			h.Plan = nil
		}
		return nil
	})
	if err != nil {
		return err
	}
	return a.Store.PruneRoots()
}

func reviewedTargets(hosts []*Host) (string, string) {
	var rev string
	var targets []string
	for _, h := range hosts {
		if h.Plan == nil {
			continue
		}
		rev = h.Plan.Rev
		targets = append(targets, h.Plan.Target)
	}
	return rev, strings.Join(targets, ",")
}

func (a *App) planWorkstation(ctx context.Context, log io.Writer, rev string, h Host, t Target) (Plan, error) {
	out, err := a.runIn(ctx, log, buildTimeout, "nix", "build", flakeRef(a.Repo, rev)+"#"+t.Attribute, "--out-link", a.Store.Root(h.Name), "--print-out-paths")
	if err != nil {
		return Plan{}, fmt.Errorf("build: %w", err)
	}
	path := lastLine([]byte(out))
	if path != string(h.Target) {
		return Plan{}, fmt.Errorf("the build produced %s, not the evaluated target %s", path, h.Target)
	}
	a.step(h.Name, stepDiffing)
	out, err = a.runIn(ctx, log, diffTimeout, "nvd", "--color", "never", "diff", currentSystem, path)
	if err != nil {
		return Plan{}, fmt.Errorf("diff: %w", err)
	}
	plan := parseNvd(out)
	plan.Rev = rev
	plan.Target = path
	plan.Kernel = a.kernel(ctx, log, currentSystem) != a.kernel(ctx, log, path)
	return plan, nil
}

func (a *App) planHelper(ctx context.Context, log io.Writer, name string, t Target) (Plan, error) {
	out, err := a.runFor(ctx, buildTimeout, Command{Name: "ssh", Args: freshArgs(string(t.SSH), sudo, "-n", hostHelper, actionPlan), Log: log})
	if err != nil {
		return Plan{}, fmt.Errorf("plan on %s: %w", name, err)
	}
	var plan Plan
	if err := json.Unmarshal([]byte(out), &plan); err != nil {
		return Plan{}, fmt.Errorf("fleet-host plan printed something other than a plan: %w", err)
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
		return Plan{}, errors.New("main moved while planning; plan again")
	}
	if h := st.host(name); h == nil || !planMatches(&plan, string(st.Rev), string(h.Target)) {
		return Plan{}, fmt.Errorf("%s built %s at %s, which is not what main evaluates to", name, plan.Target, plan.Rev)
	}
	return plan, nil
}

func (a *App) unchanged(ctx context.Context, log io.Writer, rev, target string, t Target) error {
	ctx, cancel := context.WithTimeout(ctx, evalTimeout)
	defer cancel()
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

func (a *App) Wake(ctx context.Context, name string) error {
	j, err := a.begin(name, actionWake, stepWaking, func(s Status) error { return canWake(s, name) }, func(*Host) bool { return true })
	if err != nil {
		return err
	}
	defer func() { _ = j.log.Close() }()
	node := j.nodes[0]
	t := j.inv[node]
	_, err = a.runFor(ctx, wakeTimeout, Command{Name: "ssh", Args: wakeArgs(string(t.SSH)), Log: j.log})
	if err == nil {
		var p remoteProbe
		settled := a.Now().Add(wakeSettle)
		for {
			if p, err = a.probeRemote(ctx, j.log, string(t.Check)); err == nil || a.Now().After(settled) || a.pause(ctx) != nil {
				break
			}
		}
		if err == nil {
			err = a.onHost(node, func(_ *Status, h *Host) {
				h.Current = NullString(p.Current)
				h.State = stateOf(Probe{Current: p.Current, Target: string(h.Target)})
				h.RebootNeeded = p.rebootNeeded()
				h.Attention = NullString(p.attention())
				if holder := p.lockedBy(); holder != a.Hostname {
					h.LockedBy = NullString(holder)
				}
			})
		}
	}
	if err != nil {
		logf(j.log, "wake failed: %v\n", err)
	}
	a.finishNode(node, err)
	return errors.Join(err, a.end(j, err))
}
