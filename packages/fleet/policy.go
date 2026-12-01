package main

import (
	"errors"
	"fmt"
	"strings"
	"time"
)

var errInterrupted = errors.New("interrupted before it finished")

type Probe struct {
	Local        bool
	Current      string
	Target       string
	Offline      bool
	Error        string
	RebootNeeded bool
}

func supported(role string) bool { return role == roleWorkstation || role == roleMac }

func planMatches(p *Plan, rev, target string) bool {
	return p != nil && rev != "" && target != "" && p.Rev == rev && p.Target == target
}

func managed(s Status, name string) (*Host, error) {
	h := s.host(name)
	if h == nil {
		return nil, fmt.Errorf("%s is not a managed host; known hosts come from fleet status --refresh", name)
	}
	return h, nil
}

func idle(s Status) error {
	if s.Running != "" {
		return fmt.Errorf("fleet is busy with %s; wait for it to finish", s.Running)
	}
	return nil
}

func canPlan(s Status, name string) error {
	h, err := managed(s, name)
	if err != nil {
		return err
	}
	if err := idle(s); err != nil {
		return err
	}
	if !supported(h.Role) {
		return fmt.Errorf("fleet cannot update %s hosts yet", h.Role)
	}
	switch h.State {
	case stateBehind:
	case stateCurrent:
		return fmt.Errorf("%s already runs main", name)
	case stateOffline:
		return fmt.Errorf("%s is offline", name)
	default:
		return fmt.Errorf("the state of %s is unknown; refresh first", name)
	}
	if s.Rev == "" || h.Target == "" {
		return fmt.Errorf("%s has no target; refresh first", name)
	}
	return nil
}

func canApply(s Status, name string) error {
	h, err := managed(s, name)
	if err != nil {
		return err
	}
	if err := idle(s); err != nil {
		return err
	}
	if !supported(h.Role) {
		return fmt.Errorf("fleet cannot update %s hosts yet", h.Role)
	}
	if h.Plan == nil {
		return fmt.Errorf("%s has no plan; plan it first", name)
	}
	if !planMatches(h.Plan, string(s.Rev), string(h.Target)) {
		return fmt.Errorf("the plan for %s no longer matches main; plan it again", name)
	}
	if h.State != stateBehind {
		return fmt.Errorf("%s is %s, not behind", name, h.State)
	}
	return nil
}

func canApplyReviewed(s Status, name, rev, target string) error {
	if err := canApply(s, name); err != nil {
		return err
	}
	if !planMatches(s.host(name).Plan, rev, target) {
		return fmt.Errorf("the plan for %s is not the one reviewed; review it again", name)
	}
	return nil
}

func canCancel(s Status, name string) error {
	if _, err := managed(s, name); err != nil {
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
		CheckedAt: at(now),
		Rev:       NullString(rev),
		Running:   old.Running,
		Hosts:     []Host{},
	}
	for name, t := range inventory {
		p := probes[name]
		h := Host{
			Name:         name,
			Role:         t.Role,
			Local:        p.Local,
			State:        stateOf(p),
			Current:      NullString(p.Current),
			Target:       NullString(p.Target),
			Error:        NullString(p.Error),
			RebootNeeded: p.RebootNeeded,
		}
		if prev := old.host(name); prev != nil {
			h.Run = prev.Run
			if planMatches(prev.Plan, rev, p.Target) {
				h.Plan = prev.Plan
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
	for i := range s.Hosts {
		if !s.Hosts[i].Run.active() {
			s.Hosts[i].Run = startRun(actionRefresh, stepEvaluating, now)
		}
	}
}

func finishRefreshing(s *Status, failure error, now time.Time) {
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
	changed := s.Running != ""
	s.Running = ""
	for i := range s.Hosts {
		if s.Hosts[i].Run.active() {
			finish(s.Hosts[i].Run, errInterrupted, now)
			changed = true
		}
	}
	return changed
}
