package main

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"maps"
	"slices"
	"strings"
	"time"
)

const (
	sshFailed       = 255
	pollEvery       = 3 * time.Second
	switchDeadline  = 130 * time.Minute
	startDeadline   = 2 * time.Minute
	evalTimeout     = 15 * time.Minute
	callTimeout     = 30 * time.Second
	buildTimeout    = 3 * time.Hour
	diffTimeout     = 5 * time.Minute
	helperTimeout   = 30 * time.Minute
	settleDeadline  = 10 * time.Minute
	storageDeadline = 3 * time.Hour
	rebootDeadline  = 15 * time.Minute
	wakeTimeout     = 3 * time.Minute
	wakeSettle      = 30 * time.Second
	wakeConnect     = "150"
	lockLifetime    = "18h"
	sudo            = "sudo"
	nixStoreRoot    = ".fleet-plan"
)

func freshArgs(alias string, remote ...string) []string {
	return append([]string{"-o", "BatchMode=yes", "-o", "ConnectTimeout=10", "-o", "ControlMaster=no", "-o", "ControlPath=none", alias}, remote...)
}

func wakeArgs(alias string) []string {
	return []string{"-o", "BatchMode=yes", "-o", "ConnectTimeout=" + wakeConnect, "-o", "ControlMaster=no", "-o", "ControlPath=none", alias, "true"}
}

func (a *App) ssh(ctx context.Context, log io.Writer, alias string, args ...string) (string, error) {
	return a.sshFor(ctx, log, callTimeout, alias, args...)
}

func (a *App) sshFor(ctx context.Context, log io.Writer, limit time.Duration, alias string, args ...string) (string, error) {
	return a.runFor(ctx, limit, Command{Name: "ssh", Args: freshArgs(alias, remoteCommand(args...)), Log: log})
}

func (a *App) runFor(ctx context.Context, limit time.Duration, c Command) (string, error) {
	ctx, cancel := context.WithTimeout(ctx, limit)
	defer cancel()
	out, err := a.Runner.Run(ctx, c)
	if err != nil && ctx.Err() != nil {
		return out, fmt.Errorf("%s did not finish within %s: %w", c.Name, limit, err)
	}
	return out, err
}

func (a *App) sshSh(ctx context.Context, log io.Writer, alias, script string) (string, error) {
	return a.ssh(ctx, log, alias, "sh", "-c", script)
}

func (a *App) pause(ctx context.Context) error {
	if a.Sleep != nil {
		return a.Sleep(ctx, pollEvery)
	}
	select {
	case <-ctx.Done():
		return ctx.Err()
	case <-time.After(pollEvery):
		return nil
	}
}

func (a *App) probeRemote(ctx context.Context, log io.Writer, alias string) (remoteProbe, error) {
	out, err := a.sshSh(ctx, log, alias, probeScript)
	if err != nil {
		return remoteProbe{}, err
	}
	p := parseProbe(out)
	p.Facts = parseFacts(out, a.Now())
	if p.Current == "" {
		return p, fmt.Errorf("%s did not report its running system", alias)
	}
	return p, nil
}

func (a *App) token() string {
	if a.Token != nil {
		return a.Token()
	}
	return newToken()
}

func (a *App) lock(ctx context.Context, log io.Writer, name string, t Target) (func(), error) {
	alias := string(t.SSH)
	description := lockDescription(a.Hostname, a.token())
	release := func() {
		ctx, cancel := context.WithTimeout(context.Background(), time.Minute)
		defer cancel()
		_, _ = a.ssh(ctx, log, alias, releaseCommand(description)...)
	}
	_, err := a.ssh(ctx, log, alias, lockCommand(description)...)
	if err != nil {
		p, probeErr := a.probeRemote(ctx, log, alias)
		switch {
		case probeErr != nil:
		case p.lockedBy() != "" && p.Holder == description:
			return release, nil
		case p.lockedBy() != "":
			return nil, &BusyError{Running: name + " from " + p.lockedBy()}
		}
		return nil, fmt.Errorf("lock %s: %w", name, err)
	}
	return release, nil
}

func (a *App) lockAll(ctx context.Context, log io.Writer, names []string, inv map[string]Target) (func(), error) {
	var releases []func()
	release := func() {
		for _, r := range slices.Backward(releases) {
			r()
		}
	}
	for _, name := range names {
		r, err := a.lock(ctx, log, name, inv[name])
		if err != nil {
			release()
			return nil, err
		}
		releases = append(releases, r)
	}
	return release, nil
}

func (a *App) drvPath(ctx context.Context, log io.Writer, rev string, t Target) (string, error) {
	out, err := a.runIn(ctx, log, evalTimeout, "nix", "eval", "--raw", flakeRef(a.Repo, rev)+"#"+t.Attribute+".drvPath")
	if err != nil {
		return "", fmt.Errorf("evaluate the derivation: %w", err)
	}
	return strings.TrimSpace(out), nil
}

func (a *App) planRemote(ctx context.Context, log io.Writer, rev string, h Host, t Target) (Plan, error) {
	alias := string(t.SSH)
	store := "ssh-ng://" + alias
	var realise string
	if t.BuildOnTarget {
		drv, err := a.drvPath(ctx, log, rev, t)
		if err != nil {
			return Plan{}, err
		}
		a.step(h.Name, stepCopying)
		if _, err := a.runIn(ctx, log, buildTimeout, "nix", "copy", "--derivation", "--to", store, drv); err != nil {
			return Plan{}, fmt.Errorf("copy the derivation: %w", err)
		}
		a.step(h.Name, stepBuilding)
		realise = drv
	} else {
		out, err := a.runIn(ctx, log, buildTimeout, "nix", "build", flakeRef(a.Repo, rev)+"#"+t.Attribute, "--out-link", a.Store.Root(h.Name), "--print-out-paths")
		if err != nil {
			return Plan{}, fmt.Errorf("build: %w", err)
		}
		if path := lastLine([]byte(out)); path != string(h.Target) {
			return Plan{}, fmt.Errorf("the build produced %s, not the evaluated target %s", path, h.Target)
		}
		a.step(h.Name, stepCopying)
		if _, err := a.runIn(ctx, log, buildTimeout, "nix", "copy", "--no-check-sigs", "--to", store, string(h.Target)); err != nil {
			return Plan{}, fmt.Errorf("copy the system: %w", err)
		}
		realise = string(h.Target)
	}
	out, err := a.sshFor(ctx, log, buildTimeout, alias, "sh", "-c", realiseScript, "fleet-plan", realise)
	if err != nil {
		return Plan{}, fmt.Errorf("build on %s: %w", h.Name, err)
	}
	if path := lastLine([]byte(out)); path != string(h.Target) {
		return Plan{}, fmt.Errorf("%s built %s, not the evaluated target %s", h.Name, path, h.Target)
	}
	a.step(h.Name, stepDiffing)
	out, err = a.sshFor(ctx, log, diffTimeout, alias, "nix", "--extra-experimental-features", "nix-command", "store", "diff-closures", currentSystem, string(h.Target))
	if err != nil {
		return Plan{}, fmt.Errorf("diff: %w", err)
	}
	plan := parseDiffClosures(out)
	plan.Rev = rev
	plan.Target = string(h.Target)
	kernels, err := a.ssh(ctx, log, alias, "readlink", "-f", currentSystem+"/kernel", string(h.Target)+"/kernel")
	if err != nil {
		return Plan{}, fmt.Errorf("compare kernels: %w", err)
	}
	if lines := strings.Fields(kernels); len(lines) == 2 {
		plan.Kernel = lines[0] != lines[1]
	}
	return plan, nil
}

type guardHooks struct {
	window  int
	start   func(ctx context.Context, token string) error
	confirm func(ctx context.Context, token string) error
	check   func(ctx context.Context) error
}

func bounded(ctx context.Context, d time.Duration, fn func(context.Context) error) error {
	ctx, cancel := context.WithTimeout(ctx, d)
	defer cancel()
	return fn(ctx)
}

func (a *App) serverHooks(log io.Writer, name string, t Target, target string, inv map[string]Target, owners map[string]string, cluster []string) guardHooks {
	alias := string(t.SSH)
	window := guardSeconds
	if cluster != nil {
		window = clusterSeconds
	}
	return guardHooks{
		window: window,
		start: func(ctx context.Context, token string) error {
			_, err := a.ssh(ctx, log, alias, append([]string{sudo, "-n", systemBin + "/systemd-run"}, guardUnit(target, token, window)...)...)
			return err
		},
		confirm: func(ctx context.Context, token string) error {
			_, err := a.sshSh(ctx, log, alias, "echo "+token+" | sudo -n tee "+guardDir+"/confirm >/dev/null")
			return err
		},
		check: func(ctx context.Context) error {
			for _, other := range behind(owners, name) {
				if _, err := a.ssh(ctx, log, string(inv[other].SSH), "true"); err != nil {
					return fmt.Errorf("%s cannot be reached through %s", other, name)
				}
			}
			if cluster == nil {
				return nil
			}
			return a.rejoined(ctx, log, name, cluster, inv, time.Duration(clusterSeconds-30)*time.Second)
		},
	}
}

func (a *App) workstationHooks(log io.Writer, t Target, rev, target string) guardHooks {
	alias := string(t.SSH)
	return guardHooks{
		window: guardSeconds,
		start: func(ctx context.Context, token string) error {
			_, err := a.runFor(ctx, helperTimeout, Command{
				Name:  "ssh",
				Args:  freshArgs(alias, sudo, "-n", hostHelper, actionApply),
				Log:   log,
				Stdin: rev + " " + target + " " + token + "\n",
			})
			return err
		},
		confirm: func(ctx context.Context, token string) error {
			_, err := a.runFor(ctx, callTimeout, Command{
				Name:  "ssh",
				Args:  freshArgs(alias, sudo, "-n", hostHelper, "confirm"),
				Log:   log,
				Stdin: token + "\n",
			})
			return err
		},
		check: func(context.Context) error { return nil },
	}
}

func (a *App) guarded(ctx context.Context, log io.Writer, name, alias string, hooks guardHooks) error {
	token := a.token()
	a.step(name, stepSwitching)
	if err := hooks.start(ctx, token); err != nil {
		started := false
		for range 3 {
			p, probeErr := a.probeRemote(ctx, log, alias)
			out, readErr := a.sshSh(ctx, log, alias, guardRead)
			started = probeErr == nil && p.switching() || readErr == nil && parseGuardState(out, token).State != ""
			if started || probeErr == nil && readErr == nil {
				break
			}
			if pauseErr := a.pause(ctx); pauseErr != nil {
				break
			}
		}
		if !started {
			return fmt.Errorf("start the switch: %w", err)
		}
		logf(log, "the switch started although its reply was lost: %v\n", err)
	}
	startBy := a.Now().Add(startDeadline)
	deadline := a.Now().Add(switchDeadline)
	seen := false
	confirmed := false
	var confirmErr error
	for {
		if a.Now().After(deadline) {
			return fmt.Errorf("lost track of %s's switch; check it by hand", name)
		}
		var out string
		err := bounded(ctx, callTimeout, func(ctx context.Context) error {
			var err error
			out, err = a.sshSh(ctx, log, alias, guardRead)
			return err
		})
		g := parseGuardState(out, token)
		seen = seen || g.State != ""
		if !seen && err == nil && a.Now().After(startBy) {
			if p, probeErr := a.probeRemote(ctx, log, alias); probeErr == nil && !p.switching() {
				return fmt.Errorf("%s's switch never started, so nothing changed there", name)
			}
		}
		switch {
		case err != nil:
		case g.State == "done":
			return nil
		case g.State == "rollback-failed":
			_ = a.onHost(name, func(_ *Status, h *Host) { h.Attention = NullString(g.Reason) })
			return fmt.Errorf("%s; it needs fixing by hand", g.Reason)
		case g.State == "rolled-back":
			if confirmErr != nil {
				return fmt.Errorf("rolled back: %w", confirmErr)
			}
			return fmt.Errorf("rolled back: %s", g.Reason)
		case g.State == "rolling-back":
			a.step(name, stepRolling)
		case g.State == "confirming" && !confirmed:
			a.step(name, stepConfirming)
			if confirmErr = bounded(ctx, time.Duration(hooks.window-15)*time.Second, hooks.check); confirmErr == nil {
				if confirmErr = hooks.confirm(ctx, token); confirmErr == nil {
					confirmed = true
				}
			}
			if confirmErr != nil {
				logf(log, "not confirming: %v\n", confirmErr)
			}
		}
		if err := a.pause(ctx); err != nil {
			return err
		}
	}
}

func (a *App) jumpHost(ctx context.Context, log io.Writer, alias string) (host, jump string, err error) {
	out, err := a.runFor(ctx, callTimeout, Command{Name: "ssh", Args: []string{"-G", alias}, Log: log})
	if err != nil {
		return "", "", fmt.Errorf("read the ssh settings for %s: %w", alias, err)
	}
	for line := range strings.Lines(out) {
		key, value, _ := strings.Cut(strings.TrimSpace(line), " ")
		switch key {
		case "hostname":
			host = value
		case "proxyjump":
			if value != "none" {
				jump = value
			}
		}
	}
	if host == "" {
		return "", "", fmt.Errorf("ssh -G %s printed no hostname", alias)
	}
	return host, jump, nil
}

func (a *App) jumps(ctx context.Context, log io.Writer, inv map[string]Target) (map[string]string, error) {
	hosts := map[string]string{}
	via := map[string]string{}
	for _, name := range slices.Sorted(maps.Keys(inv)) {
		if inv[name].SSH == "" || inv[name].Role == roleWorkstation {
			continue
		}
		host, jump, err := a.jumpHost(ctx, log, string(inv[name].SSH))
		if err != nil {
			return nil, err
		}
		hosts[name] = host
		if jump != "" {
			if via[name], _, err = a.jumpHost(ctx, log, jump); err != nil {
				return nil, err
			}
		}
	}
	owners := map[string]string{}
	for name, jumpHost := range via {
		for owner, host := range hosts {
			if owner != name && host != "" && host == jumpHost {
				owners[name] = owner
			}
		}
	}
	return owners, nil
}

func behind(owners map[string]string, name string) []string {
	var out []string
	for host, owner := range owners {
		if owner == name {
			out = append(out, host)
		}
	}
	slices.Sort(out)
	return out
}

func (a *App) blocked(ctx context.Context, log io.Writer, names []string, inv map[string]Target, owners map[string]string) error {
	var related []string
	for _, name := range names {
		related = append(related, behind(owners, name)...)
		if owner, ok := owners[name]; ok {
			related = append(related, owner)
		}
	}
	slices.Sort(related)
	for _, other := range slices.Compact(related) {
		if slices.Contains(names, other) {
			continue
		}
		p, err := a.probeRemote(ctx, log, string(inv[other].SSH))
		if err == nil && p.Lock == "" {
			err = errors.New("its lock state did not read")
		}
		if err != nil {
			return fmt.Errorf("cannot tell whether %s is being updated: %w", other, err)
		}
		if p.lockedBy() != "" {
			return &BusyError{Running: other + " from " + p.lockedBy()}
		}
		if p.switching() {
			return &BusyError{Running: "a switch or restart still finishing on " + other}
		}
	}
	return nil
}

func (a *App) reboot(ctx context.Context, log io.Writer, name string, t Target) error {
	alias := string(t.SSH)
	if t.Check != "" {
		alias = string(t.Check)
	}
	before, err := a.probeRemote(ctx, log, alias)
	if err != nil {
		return err
	}
	if before.Boot == "" {
		return fmt.Errorf("%s did not report its boot id", name)
	}
	a.step(name, stepRestarting)
	command := []string{sudo, "-n", systemBin + "/systemd-run", "--unit=" + rebootUnit, "--collect", "--quiet", "--on-active=3", systemBin + "/systemctl", "reboot"}
	if t.Role == roleWorkstation {
		command = []string{sudo, "-n", hostHelper, actionRestart}
	}
	if _, err := a.ssh(ctx, log, string(t.SSH), command...); err != nil {
		if exit, ok := errors.AsType[*ExitError](err); t.Role == roleWorkstation || ok && exit.Code != sshFailed {
			return fmt.Errorf("restart %s: %w", name, err)
		}
		logf(log, "the restart's reply was lost, so waiting for %s to come back anyway: %v\n", name, err)
	}
	deadline := a.Now().Add(rebootDeadline)
	for {
		if err := a.pause(ctx); err != nil {
			return err
		}
		if a.Now().After(deadline) {
			return fmt.Errorf("%s did not come back within %s", name, rebootDeadline)
		}
		if p, err := a.probeRemote(ctx, log, alias); err == nil && p.Boot != "" && p.Boot != before.Boot {
			return nil
		}
	}
}

type kubeNode struct {
	Metadata struct {
		Name            string            `json:"name"`
		ResourceVersion string            `json:"resourceVersion"`
		Annotations     map[string]string `json:"annotations"`
	} `json:"metadata"`
	Spec struct {
		Unschedulable bool `json:"unschedulable"`
	} `json:"spec"`
	Status struct {
		Conditions []struct {
			Type   string `json:"type"`
			Status string `json:"status"`
		} `json:"conditions"`
	} `json:"status"`
}

func (n kubeNode) ready() bool {
	for _, c := range n.Status.Conditions {
		if c.Type == "Ready" {
			return c.Status == "True"
		}
	}
	return false
}

func parseNodes(out string) (map[string]kubeNode, error) {
	var list struct {
		Items []kubeNode `json:"items"`
	}
	if err := json.Unmarshal([]byte(out), &list); err != nil {
		return nil, fmt.Errorf("kubectl get nodes: %w", err)
	}
	nodes := map[string]kubeNode{}
	for _, n := range list.Items {
		nodes[n.Metadata.Name] = n
	}
	return nodes, nil
}

func (a *App) clusterNodes(ctx context.Context, log io.Writer, nodes []string, inv map[string]Target) (map[string]kubeNode, error) {
	out, err := a.kubectl(ctx, log, callTimeout, nodes, inv, "get", "nodes", "-o", "json")
	if err != nil {
		return nil, err
	}
	return parseNodes(out)
}

func (a *App) clusterHealthy(ctx context.Context, log io.Writer, nodes []string, inv map[string]Target) error {
	known, err := a.clusterNodes(ctx, log, nodes, inv)
	if err != nil {
		return err
	}
	for _, n := range nodes {
		if !known[n].ready() {
			return fmt.Errorf("%s is not Ready", n)
		}
		out, err := a.ssh(ctx, log, string(inv[n].SSH), sudo, "-n", "k3s", "kubectl", "get", "--raw", "/readyz/etcd")
		if err != nil || strings.TrimSpace(out) != "ok" {
			return fmt.Errorf("etcd on %s is not healthy", n)
		}
	}
	return nil
}

func (a *App) lease(ctx context.Context, log io.Writer, node string, nodes []string, inv map[string]Target) (string, error) {
	var lastErr error
	for _, n := range nodes {
		out, err := a.ssh(ctx, log, string(inv[n].SSH), sudo, "-n", "k3s", "kubectl", "get", "lease", "-n", "kube-node-lease", node, "-o", "jsonpath={.spec.renewTime}")
		if err == nil && strings.TrimSpace(out) != "" {
			return strings.TrimSpace(out), nil
		}
		lastErr = err
	}
	return "", fmt.Errorf("read %s's node lease: %w", node, lastErr)
}

func (a *App) rejoined(ctx context.Context, log io.Writer, node string, nodes []string, inv map[string]Target, within time.Duration) error {
	since, err := a.lease(ctx, log, node, nodes, inv)
	if err != nil {
		return err
	}
	deadline := a.Now().Add(within)
	for {
		err := a.clusterHealthy(ctx, log, nodes, inv)
		if err == nil {
			renewed, leaseErr := a.lease(ctx, log, node, nodes, inv)
			switch {
			case leaseErr != nil:
				err = leaseErr
			case renewed <= since:
				err = fmt.Errorf("%s's kubelet has not checked in since the switch", node)
			default:
				return nil
			}
		}
		logf(log, "waiting for %s to rejoin: %v\n", node, err)
		if a.Now().After(deadline) {
			return fmt.Errorf("%s did not rejoin within %s: %w", node, within, err)
		}
		if sleepErr := a.pause(ctx); sleepErr != nil {
			return err
		}
	}
}
