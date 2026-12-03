package main

import (
	"bytes"
	"encoding/json"
	"slices"
	"strings"
	"time"
)

const (
	roleWorkstation = "workstation"
	roleServer      = "server"
	roleRouter      = "router"
	roleCluster     = "cluster"

	platformDarwin = "darwin"

	stateCurrent = "current"
	stateBehind  = "behind"
	stateOffline = "offline"
	stateAsleep  = "asleep"
	stateUnknown = "unknown"

	actionPlan    = "plan"
	actionApply   = "apply"
	actionRefresh = "refresh"
	actionRestart = "restart"
	actionWake    = "wake"

	stepEvaluating = "evaluating"
	stepBuilding   = "building"
	stepDiffing    = "diffing"
	stepWaiting    = "waiting"
	stepActivating = "activating"
	stepChecking   = "checking"
	stepCopying    = "copying"
	stepLocking    = "locking"
	stepSwitching  = "switching"
	stepConfirming = "confirming"
	stepRolling    = "rolling-back"
	stepDraining   = "draining"
	stepRestarting = "restarting"
	stepSettling   = "settling"
	stepWaking     = "waking"
	stepRebuilding = "rebuilding"
	stepQueued     = "queued"
	stepDone       = "done"
	stepFailed     = "failed"
)

type NullString string

func (s NullString) MarshalJSON() ([]byte, error) {
	if s == "" {
		return []byte("null"), nil
	}
	return json.Marshal(string(s))
}

func (s *NullString) UnmarshalJSON(data []byte) error {
	if bytes.Equal(data, []byte("null")) {
		*s = ""
		return nil
	}
	var v string
	if err := json.Unmarshal(data, &v); err != nil {
		return err
	}
	*s = NullString(v)
	return nil
}

type NullTime struct{ time.Time }

func (t NullTime) MarshalJSON() ([]byte, error) {
	if t.IsZero() {
		return []byte("null"), nil
	}
	return json.Marshal(t.UTC().Format(time.RFC3339))
}

func (t *NullTime) UnmarshalJSON(data []byte) error {
	if bytes.Equal(data, []byte("null")) {
		t.Time = time.Time{}
		return nil
	}
	return json.Unmarshal(data, &t.Time)
}

func at(t time.Time) NullTime { return NullTime{t.UTC().Truncate(time.Second)} }

type Status struct {
	CheckedAt  NullTime   `json:"checkedAt"`
	Rev        NullString `json:"rev"`
	Error      NullString `json:"error"`
	Running    NullString `json:"running"`
	Refreshing bool       `json:"refreshing"`
	Controller string     `json:"controller"`
	Hosts      []Host     `json:"hosts"`
}

type Host struct {
	Name         string     `json:"name"`
	Role         string     `json:"role"`
	Platform     string     `json:"platform"`
	Local        bool       `json:"local"`
	Cluster      NullString `json:"cluster"`
	LockedBy     NullString `json:"lockedBy"`
	Attention    NullString `json:"attention"`
	State        string     `json:"state"`
	Current      NullString `json:"current"`
	Target       NullString `json:"target"`
	Error        NullString `json:"error"`
	Plan         *Plan      `json:"plan"`
	Run          *Run       `json:"run"`
	RebootNeeded bool       `json:"rebootNeeded"`
	Facts        *Facts     `json:"facts"`
}

type Plan struct {
	Rev          string   `json:"rev"`
	Target       string   `json:"target"`
	Packages     int      `json:"packages"`
	Added        int      `json:"added"`
	Removed      int      `json:"removed"`
	AddedNames   []string `json:"addedNames"`
	RemovedNames []string `json:"removedNames"`
	Kernel       bool     `json:"kernel"`
	Changes      []Change `json:"changes"`
}

type Change struct {
	Name string `json:"name"`
	From string `json:"from"`
	To   string `json:"to"`
}

type Run struct {
	Action     string   `json:"action"`
	Step       string   `json:"step"`
	Message    string   `json:"message"`
	StartedAt  NullTime `json:"startedAt"`
	FinishedAt NullTime `json:"finishedAt"`
	OK         *bool    `json:"ok"`
}

func (r *Run) active() bool { return r != nil && r.FinishedAt.IsZero() }

func (r *Run) failed() bool {
	return r != nil && r.OK != nil && !*r.OK
}

type Target struct {
	Role          string     `json:"role"`
	Platform      string     `json:"platform"`
	System        string     `json:"system"`
	SSH           NullString `json:"ssh"`
	Check         NullString `json:"check"`
	BuildOnTarget bool       `json:"buildOnTarget"`
	Cluster       NullString `json:"cluster"`
	Attribute     string     `json:"attribute"`
}

func (s *Status) host(name string) *Host {
	for i := range s.Hosts {
		if s.Hosts[i].Name == name {
			return &s.Hosts[i]
		}
	}
	return nil
}

func roleRank(role string) int {
	switch role {
	case roleWorkstation:
		return 0
	case roleServer:
		return 1
	case roleRouter:
		return 2
	default:
		return 3
	}
}

func sortHosts(hosts []Host) {
	slices.SortStableFunc(hosts, func(a, b Host) int {
		if d := roleRank(a.Role) - roleRank(b.Role); d != 0 {
			return d
		}
		return strings.Compare(a.Name, b.Name)
	})
}
