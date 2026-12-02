package main

import (
	"errors"
	"fmt"
	"slices"
	"strings"
	"time"
)

var (
	errInterrupted = errors.New("interrupted before it finished")
	errPlanStale   = errors.New("main moved since this plan; plan again")
)

type Probe struct {
	Local        bool
	Current      string
	Target       string
	Offline      bool
	Asleep       bool
	Error        string
	RebootNeeded bool
	LockedBy     string
	Attention    string
	Facts        *Facts
}

func planMatches(p *Plan, rev, target string) bool {
	return p != nil && rev != "" && target != "" && p.Rev == rev && p.Target == target
}

func members(s *Status, name string) []*Host {
	if h := s.host(name); h != nil && h.Cluster == "" {
		return []*Host{h}
	}
	var out []*Host
	for i := range s.Hosts {
		if string(s.Hosts[i].Cluster) == name {
			out = append(out, &s.Hosts[i])
		}
	}
	return out
}

func managed(s *Status, name string) ([]*Host, error) {
	hosts := members(s, name)
	if len(hosts) == 0 {
		return nil, fmt.Errorf("%s is not a managed host or cluster; known ones come from fleet status --refresh", name)
	}
	return hosts, nil
}

func idle(s Status) error {
	if s.Running != "" {
		return fmt.Errorf("fleet is busy with %s; wait for it to finish", s.Running)
	}
	return nil
}

func reachable(hosts []*Host) error {
	for _, h := range hosts {
		if h.Attention != "" {
			return fmt.Errorf("%s needs a hand first: %s", h.Name, h.Attention)
		}
		if h.LockedBy != "" {
			return &BusyError{Running: h.Name + " from " + string(h.LockedBy)}
		}
		if h.State == stateOffline {
			return fmt.Errorf("%s is offline", h.Name)
		}
		if h.State == stateAsleep {
			return fmt.Errorf("%s is asleep; wake it first", h.Name)
		}
	}
	return nil
}

func canPlan(s Status, name string) error {
	hosts, err := managed(&s, name)
	if err != nil {
		return err
	}
	if err := idle(s); err != nil {
		return err
	}
	if err := reachable(hosts); err != nil {
		return err
	}
	behind := 0
	for _, h := range hosts {
		switch h.State {
		case stateBehind:
			if s.Rev == "" || h.Target == "" {
				return fmt.Errorf("%s has no target; refresh first", h.Name)
			}
			behind++
		case stateCurrent:
		default:
			return fmt.Errorf("the state of %s is unknown; refresh first", h.Name)
		}
	}
	if behind == 0 {
		return fmt.Errorf("%s already runs main", name)
	}
	return nil
}

func canApply(s Status, name string) error {
	hosts, err := managed(&s, name)
	if err != nil {
		return err
	}
	if err := idle(s); err != nil {
		return err
	}
	if err := reachable(hosts); err != nil {
		return err
	}
	planned := 0
	for _, h := range hosts {
		if h.State == stateBehind && !planMatches(h.Plan, string(s.Rev), string(h.Target)) {
			if h.Plan == nil {
				return fmt.Errorf("%s has no plan; plan it first", h.Name)
			}
			return fmt.Errorf("the plan for %s no longer matches main; plan it again", h.Name)
		}
		if h.Plan == nil {
			continue
		}
		if h.State != stateBehind {
			return fmt.Errorf("%s is %s, not behind", h.Name, h.State)
		}
		planned++
	}
	if planned == 0 {
		return fmt.Errorf("%s has no plan; plan it first", name)
	}
	return nil
}

func canApplyReviewed(s Status, name, rev, targets string) error {
	if err := canApply(s, name); err != nil {
		return err
	}
	if r, t := reviewedTargets(members(&s, name)); r != rev || t != targets {
		return fmt.Errorf("the plan for %s is not the one reviewed; review it again", name)
	}
	return nil
}

func canRestart(s Status, name string) error {
	hosts, err := managed(&s, name)
	if err != nil {
		return err
	}
	if err := idle(s); err != nil {
		return err
	}
	if hosts[0].Local {
		return fmt.Errorf("restart %s from its own menu", name)
	}
	if err := reachable(hosts); err != nil {
		return err
	}
	if !slices.ContainsFunc(hosts, func(h *Host) bool { return h.RebootNeeded }) {
		return fmt.Errorf("%s does not need a restart", name)
	}
	return nil
}

func canWake(s Status, name string) error {
	hosts, err := managed(&s, name)
	if err != nil {
		return err
	}
	if err := idle(s); err != nil {
		return err
	}
	if len(hosts) != 1 || hosts[0].State != stateAsleep {
		return fmt.Errorf("%s is not asleep", name)
	}
	return nil
}

func canCancel(s Status, name string) error {
	if _, err := managed(&s, name); err != nil {
		return err
	}
	if s.Running == NullString(name) {
		return fmt.Errorf("%s is running; its run cannot be cancelled", name)
	}
	return nil
}

func activeRun(units string) string {
	for line := range strings.Lines(units) {
		fields := strings.Fields(line)
		if len(fields) == 0 {
			continue
		}
		name := strings.TrimSuffix(strings.TrimPrefix(fields[0], "fleet-"), ".service")
		if name == actionRefresh || name == "status" {
			return "a refresh"
		}
		return name
	}
	return ""
}

func stateOf(p Probe) string {
	switch {
	case p.Asleep:
		return stateAsleep
	case p.Offline:
		return stateOffline
	case p.Target == "" || p.Current == "":
		return stateUnknown
	case p.Current == p.Target:
		return stateCurrent
	default:
		return stateBehind
	}
}

func knownTarget(old Status, rev, name string) string {
	h := old.host(name)
	if h == nil || string(old.Rev) != rev || h.Error != "" {
		return ""
	}
	return string(h.Target)
}

func mergeRefresh(old Status, rev string, inventory map[string]Target, probes map[string]Probe, now time.Time) Status {
	merged := Status{
		CheckedAt:  at(now),
		Rev:        NullString(rev),
		Running:    old.Running,
		Controller: old.Controller,
		Hosts:      []Host{},
	}
	for name, t := range inventory {
		p := probes[name]
		h := Host{
			Name:         name,
			Role:         t.Role,
			Platform:     t.Platform,
			Local:        p.Local,
			Cluster:      t.Cluster,
			LockedBy:     NullString(p.LockedBy),
			Attention:    NullString(p.Attention),
			State:        stateOf(p),
			Current:      NullString(p.Current),
			Target:       NullString(p.Target),
			Error:        NullString(p.Error),
			RebootNeeded: p.RebootNeeded,
			Facts:        p.Facts,
		}
		if prev := old.host(name); prev != nil {
			h.Run = prev.Run
			switch {
			case planMatches(prev.Plan, rev, p.Target):
				h.Plan = prev.Plan
			case prev.Plan != nil && h.State == stateBehind && (h.Run == nil || h.Run.Action == actionRefresh):
				h.Run = startRun(actionPlan, stepFailed, now)
				finish(h.Run, errPlanStale, now)
			case h.Run.failed() && h.State == stateCurrent && !h.RebootNeeded:
				h.Run = nil
			}
		}
		merged.Hosts = append(merged.Hosts, h)
	}
	sortHosts(merged.Hosts)
	return merged
}

func startRun(action, step string, now time.Time) *Run {
	return &Run{Action: action, Step: step, StartedAt: at(now)}
}

func finish(r *Run, err error, now time.Time) {
	ok := err == nil
	r.OK = &ok
	r.FinishedAt = at(now)
	if ok {
		r.Step = stepDone
		return
	}
	r.Step = stepFailed
	r.Message = err.Error()
}

func markRefreshing(s *Status, now time.Time) {
	s.Refreshing = true
	for i := range s.Hosts {
		if run := s.Hosts[i].Run; !run.active() && !run.failed() {
			s.Hosts[i].Run = startRun(actionRefresh, stepEvaluating, now)
		}
	}
}

func finishRefreshing(s *Status, failure error, now time.Time) {
	s.Refreshing = false
	for i := range s.Hosts {
		h := &s.Hosts[i]
		if !h.Run.active() || h.Run.Action != actionRefresh {
			continue
		}
		err := failure
		if err == nil && h.Error != "" {
			err = fmt.Errorf("%s", h.Error)
		}
		finish(h.Run, err, now)
	}
}

func settle(s *Status, now time.Time) bool {
	changed := s.Running != "" || s.Refreshing
	s.Running = ""
	s.Refreshing = false
	for i := range s.Hosts {
		if s.Hosts[i].Run.active() {
			finish(s.Hosts[i].Run, errInterrupted, now)
			changed = true
		}
	}
	return changed
}
