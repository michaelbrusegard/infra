package main

import (
	"encoding/json"
	"errors"
	"strings"
	"testing"
	"time"
)

const (
	revA    = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
	revB    = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
	oldSys  = "/nix/store/old-nixos-system-forte"
	newSys  = "/nix/store/new-nixos-system-forte"
	newerSy = "/nix/store/newer-nixos-system-forte"
)

var now = time.Date(2026, 11, 29, 21, 0, 0, 0, time.UTC)

func behindHost() Host {
	return Host{Name: "forte", Role: roleWorkstation, Local: true, State: stateBehind, Current: oldSys, Target: newSys}
}

func withPlan(h Host, target string) Host {
	h.Plan = &Plan{Rev: revA, Target: target, Changes: []Change{}}
	return h
}

func statusWith(rev string, running string, hosts ...Host) Status {
	return Status{Rev: NullString(rev), Running: NullString(running), Hosts: hosts}
}

func TestCanPlan(t *testing.T) {
	locked := behindHost()
	locked.LockedBy = "ristretto"
	node := func(name, state string) Host {
		h := behindHost()
		h.Name, h.Role, h.Local, h.Cluster, h.State = name, roleCluster, false, "espresso", state
		return h
	}
	current := behindHost()
	current.State, current.Current = stateCurrent, newSys
	offline := behindHost()
	offline.State = stateOffline
	unknown := behindHost()
	unknown.State = stateUnknown
	tests := []struct {
		name   string
		status Status
		host   string
		want   string
	}{
		{name: "behind", status: statusWith(revA, "", behindHost()), host: "forte"},
		{name: "unknown host", status: statusWith(revA, "", behindHost()), host: "lungo", want: "not a managed host"},
		{name: "another run", status: statusWith(revA, "lungo", behindHost()), host: "forte", want: "busy with lungo"},
		{name: "locked by another controller", status: statusWith(revA, "", locked), host: "forte", want: "forte from ristretto"},
		{name: "cluster with one node behind", status: statusWith(revA, "", node("espresso-0", stateCurrent), node("espresso-1", stateBehind)), host: "espresso"},
		{name: "cluster all current", status: statusWith(revA, "", node("espresso-0", stateCurrent), node("espresso-1", stateCurrent)), host: "espresso", want: "already runs main"},
		{name: "cluster with a node offline", status: statusWith(revA, "", node("espresso-0", stateOffline), node("espresso-1", stateBehind)), host: "espresso", want: "espresso-0 is offline"},
		{name: "cluster node by name", status: statusWith(revA, "", node("espresso-0", stateBehind)), host: "espresso-0", want: "not a managed host"},
		{name: "current", status: statusWith(revA, "", current), host: "forte", want: "already runs main"},
		{name: "offline", status: statusWith(revA, "", offline), host: "forte", want: "offline"},
		{name: "unknown state", status: statusWith(revA, "", unknown), host: "forte", want: "unknown"},
		{name: "no rev", status: statusWith("", "", behindHost()), host: "forte", want: "refresh first"},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) { checkErr(t, canPlan(tt.status, tt.host), tt.want) })
	}
}

func TestCanApply(t *testing.T) {
	planned := withPlan(behindHost(), newSys)
	current := planned
	current.State = stateCurrent
	tests := []struct {
		name   string
		status Status
		want   string
	}{
		{name: "matching plan", status: statusWith(revA, "", planned)},
		{name: "no plan", status: statusWith(revA, "", behindHost()), want: "no plan"},
		{name: "rev moved", status: statusWith(revB, "", planned), want: "no longer matches"},
		{name: "target moved", status: statusWith(revA, "", withPlan(behindHost(), newerSy)), want: "no longer matches"},
		{name: "busy", status: statusWith(revA, "forte", planned), want: "busy with forte"},
		{name: "already current", status: statusWith(revA, "", current), want: "not behind"},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) { checkErr(t, canApply(tt.status, "forte"), tt.want) })
	}
}

func TestCanCancel(t *testing.T) {
	planned := withPlan(behindHost(), newSys)
	checkErr(t, canCancel(statusWith(revA, "", planned), "forte"), "")
	checkErr(t, canCancel(statusWith(revA, "lungo", planned), "forte"), "")
	checkErr(t, canCancel(statusWith(revA, "forte", planned), "forte"), "cannot be cancelled")
	checkErr(t, canCancel(statusWith(revA, "", planned), "lungo"), "not a managed host")
}

func TestActiveRun(t *testing.T) {
	tests := []struct {
		units string
		want  string
	}{
		{"", ""},
		{"fleet-lungo.service loaded active running /nix/store/x-fleet/bin/.fleet-wrapped apply lungo\n", "lungo"},
		{"fleet-refresh.service loaded active running fleet status --refresh\n", "a refresh"},
		{"fleet-status.service loaded activating start start Check which machines are behind main\n", "a refresh"},
	}
	for _, tt := range tests {
		if got := activeRun(tt.units); got != tt.want {
			t.Errorf("activeRun(%q) = %q, want %q", tt.units, got, tt.want)
		}
	}
}

func TestStateOf(t *testing.T) {
	tests := []struct {
		probe Probe
		want  string
	}{
		{Probe{Current: newSys, Target: newSys}, stateCurrent},
		{Probe{Current: oldSys, Target: newSys}, stateBehind},
		{Probe{Offline: true, Target: newSys}, stateOffline},
		{Probe{Current: oldSys}, stateUnknown},
		{Probe{Target: newSys}, stateUnknown},
	}
	for _, tt := range tests {
		if got := stateOf(tt.probe); got != tt.want {
			t.Errorf("stateOf(%+v) = %s, want %s", tt.probe, got, tt.want)
		}
	}
}

func TestMergeRefresh(t *testing.T) {
	inventory := map[string]Target{
		"lungo":     {Role: roleWorkstation, Platform: platformDarwin, SSH: "lungo"},
		"forte":     {Role: roleWorkstation},
		"ristretto": {Role: "router"},
		"cortado":   {Role: "server"},
	}
	finished := &Run{Action: actionApply, Step: stepFailed, Message: "boom"}
	tests := []struct {
		name     string
		old      Status
		rev      string
		probes   map[string]Probe
		wantPlan bool
		check    func(t *testing.T, s Status)
	}{
		{
			name:     "plan kept when rev and target match",
			old:      statusWith(revA, "", withPlan(behindHost(), newSys)),
			rev:      revA,
			probes:   map[string]Probe{"forte": {Local: true, Current: oldSys, Target: newSys}},
			wantPlan: true,
		},
		{
			name: "plan dropped when rev moved, and the row says so",
			old: func() Status {
				h := withPlan(behindHost(), newSys)
				h.Run = startRun(actionRefresh, stepEvaluating, now)
				return statusWith(revA, "", h)
			}(),
			rev:    revB,
			probes: map[string]Probe{"forte": {Local: true, Current: oldSys, Target: newSys}},
			check: func(t *testing.T, s Status) {
				forte := s.host("forte")
				if forte.Plan != nil || !forte.Run.failed() || forte.Run.Action != actionPlan || forte.Run.Message != errPlanStale.Error() {
					t.Fatalf("forte = %+v run %+v", forte, forte.Run)
				}
			},
		},

		{
			name: "failure cleared once the host is current",
			old: func() Status {
				h := behindHost()
				h.Run = startRun(actionApply, stepSwitching, now)
				finish(h.Run, errors.New("boom"), now)
				return statusWith(revA, "", h)
			}(),
			rev:    revA,
			probes: map[string]Probe{"forte": {Local: true, Current: newSys, Target: newSys}},
			check: func(t *testing.T, s Status) {
				if r := s.host("forte").Run; r != nil {
					t.Fatalf("run = %+v", r)
				}
			},
		},
		{
			name:   "plan dropped when target moved",
			old:    statusWith(revA, "", withPlan(behindHost(), newSys)),
			rev:    revA,
			probes: map[string]Probe{"forte": {Local: true, Current: oldSys, Target: newerSy}},
		},
		{
			name: "run carried and hosts ordered",
			old: func() Status {
				h := behindHost()
				h.Run = finished
				gone := behindHost()
				gone.Name = "retired"
				return statusWith(revA, "", h, gone)
			}(),
			rev: revA,
			probes: map[string]Probe{
				"forte": {Local: true, Current: oldSys, Target: newSys, RebootNeeded: true},
				"lungo": {Offline: true, Target: "/nix/store/darwin"},
			},
			check: func(t *testing.T, s Status) {
				var names []string
				for _, h := range s.Hosts {
					names = append(names, h.Name)
				}
				if got := strings.Join(names, " "); got != "forte lungo cortado ristretto" {
					t.Fatalf("order = %s", got)
				}
				forte := s.host("forte")
				if forte.Run != finished || !forte.RebootNeeded || !forte.Local {
					t.Fatalf("forte = %+v", forte)
				}
				if s.host("lungo").State != stateOffline || s.host("cortado").State != stateUnknown {
					t.Fatalf("states = %+v", s.Hosts)
				}
			},
		},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			got := mergeRefresh(tt.old, tt.rev, inventory, tt.probes, now)
			if string(got.Rev) != tt.rev || !got.CheckedAt.Equal(now) || got.Error != "" {
				t.Fatalf("header = %+v", got)
			}
			if forte := got.host("forte"); (forte.Plan != nil) != tt.wantPlan && tt.check == nil {
				t.Fatalf("plan = %+v, want kept %v", forte.Plan, tt.wantPlan)
			}
			if tt.check != nil {
				tt.check(t, got)
			}
		})
	}
}

func TestRefreshRuns(t *testing.T) {
	applying := behindHost()
	applying.Run = startRun(actionApply, stepActivating, now)
	idleHost := behindHost()
	idleHost.Name = "lungo"
	idleHost.Error = "evaluate target: boom"
	s := statusWith(revA, "forte", applying, idleHost)
	markRefreshing(&s, now)
	if s.host("forte").Run.Action != actionApply || s.host("lungo").Run.Action != actionRefresh {
		t.Fatalf("mark = %+v", s.Hosts)
	}
	if !s.Refreshing {
		t.Fatal("status does not say it is refreshing")
	}
	finishRefreshing(&s, nil, now)
	if s.Refreshing {
		t.Fatal("status still says it is refreshing")
	}
	if s.host("forte").Run.active() == false {
		t.Fatal("refresh finished another host's apply")
	}
	if r := s.host("lungo").Run; r.Step != stepFailed || *r.OK || r.Message != "evaluate target: boom" {
		t.Fatalf("lungo run = %+v", r)
	}
}

func TestSettle(t *testing.T) {
	h := behindHost()
	h.Run = startRun(actionApply, stepActivating, now)
	s := statusWith(revA, "forte", h)
	if !settle(&s, now) {
		t.Fatal("settle found nothing to do")
	}
	if s.Running != "" || s.host("forte").Run.Step != stepFailed || s.host("forte").Run.Message != errInterrupted.Error() {
		t.Fatalf("settled = %+v", s)
	}
	if settle(&s, now) {
		t.Fatal("settle changed a settled status")
	}
}

func TestStatusJSON(t *testing.T) {
	ok := true
	h := withPlan(behindHost(), newSys)
	h.Plan.Changes = []Change{{Name: "netbird", From: "0.62.1", To: "0.63.0"}}
	h.Plan.Added, h.Plan.AddedNames, h.Plan.RemovedNames = 1, []string{"foo"}, []string{}
	h.Run = &Run{Action: actionPlan, Step: stepDone, StartedAt: at(now), FinishedAt: at(now), OK: &ok}
	s := Status{CheckedAt: at(now), Rev: revA, Hosts: []Host{h, {Name: "lungo", Role: roleWorkstation, Platform: platformDarwin, State: stateUnknown}}}
	data, err := json.Marshal(s)
	if err != nil {
		t.Fatal(err)
	}
	want := `{"checkedAt":"2026-11-29T21:00:00Z","rev":"` + revA + `","error":null,"running":null,"refreshing":false,"controller":"","hosts":[` +
		`{"name":"forte","role":"workstation","platform":"","local":true,"cluster":null,"lockedBy":null,"attention":null,"state":"behind","current":"` + oldSys + `","target":"` + newSys + `","error":null,` +
		`"plan":{"rev":"` + revA + `","target":"` + newSys + `","packages":0,"added":1,"removed":0,"addedNames":["foo"],"removedNames":[],"kernel":false,"changes":[{"name":"netbird","from":"0.62.1","to":"0.63.0"}]},` +
		`"run":{"action":"plan","step":"done","message":"","startedAt":"2026-11-29T21:00:00Z","finishedAt":"2026-11-29T21:00:00Z","ok":true},"rebootNeeded":false,"facts":null},` +
		`{"name":"lungo","role":"workstation","platform":"darwin","local":false,"cluster":null,"lockedBy":null,"attention":null,"state":"unknown","current":null,"target":null,"error":null,"plan":null,"run":null,"rebootNeeded":false,"facts":null}]}`
	if string(data) != want {
		t.Fatalf("got\n%s\nwant\n%s", data, want)
	}
	var back Status
	if err := json.Unmarshal(data, &back); err != nil {
		t.Fatal(err)
	}
	again, _ := json.Marshal(back)
	if string(again) != want {
		t.Fatalf("round trip changed the document:\n%s", again)
	}
}

func checkErr(t *testing.T, err error, want string) {
	t.Helper()
	if want == "" {
		if err != nil {
			t.Fatalf("unexpected error: %v", err)
		}
		return
	}
	if err == nil || !strings.Contains(err.Error(), want) {
		t.Fatalf("error = %v, want it to mention %q", err, want)
	}
}

func TestRefreshKeepsAFailure(t *testing.T) {
	h := behindHost()
	h.Run = startRun(actionApply, stepSwitching, now)
	finish(h.Run, errors.New("boom"), now)
	s := statusWith(revA, "", h)
	markRefreshing(&s, now)
	finishRefreshing(&s, nil, now)
	if r := s.host("forte").Run; r.Action != actionApply || r.Message != "boom" {
		t.Fatalf("run = %+v", r)
	}
}
