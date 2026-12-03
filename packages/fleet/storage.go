package main

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"strings"
)

const volumesPath = "/api/v1/namespaces/openebs/services/openebs-api-rest:8081/proxy/v0/volumes?max_entries=1000"

type volumeList struct {
	Entries []struct {
		State struct {
			Status string `json:"status"`
		} `json:"state"`
	} `json:"entries"`
}

func degradedVolumes(out string) (int, int, error) {
	var list volumeList
	if err := json.Unmarshal([]byte(out), &list); err != nil {
		return 0, 0, fmt.Errorf("read the volumes: %w", err)
	}
	degraded := 0
	for _, v := range list.Entries {
		if v.State.Status != "Online" {
			degraded++
		}
	}
	return degraded, len(list.Entries), nil
}

func (a *App) carriedStorageHealthy(ctx context.Context, log io.Writer, name string, inv map[string]Target, owners map[string]string) error {
	var nodes []string
	for _, n := range behind(owners, name) {
		if inv[n].Cluster != "" {
			nodes = append(nodes, n)
		}
	}
	if len(nodes) == 0 {
		return nil
	}
	return a.storageHealthy(ctx, log, nodes, inv)
}

func (a *App) storageHealthy(ctx context.Context, log io.Writer, nodes []string, inv map[string]Target) error {
	var lastErr error
	for _, n := range nodes {
		out, err := a.runFor(ctx, callTimeout, Command{Name: "ssh", Args: freshArgs(string(inv[n].SSH), remoteCommand(sudo, "-n", "k3s", "kubectl", "get", "--raw", volumesPath)), Log: log, Quiet: true})
		if exit, ok := errors.AsType[*ExitError](err); ok && strings.Contains(exit.Detail, "NotFound") {
			return nil
		}
		if err != nil {
			lastErr = err
			continue
		}
		degraded, total, err := degradedVolumes(out)
		if err != nil {
			return err
		}
		if degraded > 0 {
			return fmt.Errorf("storage is rebuilding: %d of %d volumes are degraded", degraded, total)
		}
		return nil
	}
	return fmt.Errorf("no node answered for the storage: %w", lastErr)
}

func (a *App) storageSettled(ctx context.Context, log io.Writer, name string, nodes []string, inv map[string]Target) error {
	deadline := a.Now().Add(storageDeadline)
	for {
		err := a.storageHealthy(ctx, log, nodes, inv)
		if err == nil {
			return nil
		}
		_ = a.onHost(name, func(_ *Status, h *Host) {
			if h.Run.active() {
				h.Run.Step = stepRebuilding
				h.Run.Message = err.Error()
			}
		})
		logf(log, "waiting for the storage: %v\n", err)
		if a.Now().After(deadline) {
			return fmt.Errorf("the storage did not settle within %s: %w", storageDeadline, err)
		}
		if pauseErr := a.pause(ctx); pauseErr != nil {
			return pauseErr
		}
	}
}
