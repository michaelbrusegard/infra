package main

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"strings"
	"time"
)

const (
	drainDeadline = 15 * time.Minute
	drainSettled  = drainDeadline + 2*time.Minute
	cordonMark    = "fleet/cordoned-by"
)

func newMark(controller string, at time.Time) string {
	return controller + " " + at.UTC().Format(time.RFC3339)
}

func markTime(mark string) (time.Time, bool) {
	_, at, ok := strings.Cut(mark, " ")
	if !ok {
		return time.Time{}, false
	}
	t, err := time.Parse(time.RFC3339, at)
	return t, err == nil
}

func kept(node string) string {
	return fmt.Sprintf("%s stays cordoned until the next cluster update or restart, or kubectl uncordon %s", node, node)
}

func (a *App) kubectl(ctx context.Context, log io.Writer, limit time.Duration, nodes []string, inv map[string]Target, args ...string) (string, error) {
	var lastErr error
	for _, n := range nodes {
		out, err := a.sshFor(ctx, log, limit, string(inv[n].SSH), append([]string{sudo, "-n", "k3s", "kubectl"}, args...)...)
		if err == nil {
			return out, nil
		}
		lastErr = err
	}
	return "", fmt.Errorf("no node answered kubectl: %w", lastErr)
}

func cordonPatch(resourceVersion, mark string) string {
	patch, _ := json.Marshal(map[string]any{
		"metadata": map[string]any{"resourceVersion": resourceVersion, "annotations": map[string]string{cordonMark: mark}},
		"spec":     map[string]bool{"unschedulable": true},
	})
	return string(patch)
}

func releasePatch(mark string) string {
	patch, _ := json.Marshal([]map[string]any{
		{"op": "test", "path": "/metadata/annotations/fleet~1cordoned-by", "value": mark},
		{"op": "remove", "path": "/metadata/annotations/fleet~1cordoned-by"},
		{"op": "replace", "path": "/spec/unschedulable", "value": false},
	})
	return string(patch)
}

func (a *App) release(ctx context.Context, log io.Writer, node, mark string, nodes []string, inv map[string]Target) error {
	ctx = context.WithoutCancel(ctx)
	_, err := a.kubectl(ctx, log, callTimeout, nodes, inv, "patch", "node", node, "--type=json", "-p", releasePatch(mark))
	if err == nil {
		return nil
	}
	if known, readErr := a.clusterNodes(ctx, log, nodes, inv); readErr == nil && known[node].Metadata.Annotations[cordonMark] == "" {
		return nil
	}
	return fmt.Errorf("uncordon %s: %w; %s", node, err, kept(node))
}

func (a *App) releaseStale(ctx context.Context, log io.Writer, nodes []string, inv map[string]Target) error {
	known, err := a.clusterNodes(ctx, log, nodes, inv)
	if err != nil {
		return err
	}
	for _, n := range nodes {
		mark := known[n].Metadata.Annotations[cordonMark]
		if mark == "" {
			continue
		}
		if at, ok := markTime(mark); ok && a.Now().Before(at.Add(drainSettled)) {
			return fmt.Errorf("an earlier run cordoned %s at %s and its drain may still be running; try again after %s", n, at.Local().Format("15:04"), at.Add(drainSettled).Local().Format("15:04"))
		}
		logf(log, "%s is still cordoned by an earlier run (%s); uncordoning it\n", n, mark)
		if err := a.release(ctx, log, n, mark, nodes, inv); err != nil {
			return err
		}
	}
	return nil
}

func (a *App) drain(ctx context.Context, log io.Writer, node string, nodes []string, inv map[string]Target) (string, error) {
	known, err := a.clusterNodes(ctx, log, nodes, inv)
	if err != nil {
		return "", err
	}
	if known[node].Spec.Unschedulable {
		return "", fmt.Errorf("%s is cordoned; uncordon it with kubectl first", node)
	}
	mark := newMark(a.Hostname, a.Now())
	if _, err := a.kubectl(ctx, log, callTimeout, nodes, inv, "patch", "node", node, "--type=merge", "-p", cordonPatch(known[node].Metadata.ResourceVersion, mark)); err != nil {
		return "", fmt.Errorf("cordon %s: %w", node, err)
	}
	a.step(node, stepDraining)
	cutoff := fmt.Sprintf("%ds", int((drainDeadline + 30*time.Second).Seconds()))
	_, err = a.sshFor(ctx, log, drainDeadline+time.Minute, string(inv[node].SSH), sudo, "-n", systemBin+"/timeout", cutoff, "k3s", "kubectl", "drain", node, "--ignore-daemonsets", "--delete-emptydir-data", "--timeout="+drainDeadline.String())
	if exit, ok := errors.AsType[*ExitError](err); err != nil && (!ok || exit.Code == sshFailed || exit.Code < 0) {
		return "", fmt.Errorf("drain %s: %w; the drain may still be running there, so %s", node, err, kept(node))
	}
	if err != nil {
		err = fmt.Errorf("drain %s: %w", node, err)
	} else if err = a.clusterHealthy(ctx, log, nodes, inv); err == nil {
		err = a.storageHealthy(ctx, log, nodes, inv)
	}
	if err != nil {
		return "", errors.Join(err, a.release(ctx, log, node, mark, nodes, inv))
	}
	return mark, nil
}
