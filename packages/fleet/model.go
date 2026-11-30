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
	roleMac         = "mac"

	stateCurrent = "current"
	stateBehind  = "behind"
	stateOffline = "offline"
	stateUnknown = "unknown"

	actionPlan    = "plan"
	actionApply   = "apply"
	actionRefresh = "refresh"

	stepEvaluating = "evaluating"
	stepBuilding   = "building"
	stepDiffing    = "diffing"
	stepWaiting    = "waiting"
	stepActivating = "activating"
	stepChecking   = "checking"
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
	CheckedAt NullTime   `json:"checkedAt"`
	Rev       NullString `json:"rev"`
	Error     NullString `json:"error"`
	Running   NullString `json:"running"`
	Hosts     []Host     `json:"hosts"`
}

type Host struct {
	Name         string     `json:"name"`
	Role         string     `json:"role"`
	Local        bool       `json:"local"`
	State        string     `json:"state"`
	Current      NullString `json:"current"`
	Target       NullString `json:"target"`
	Error        NullString `json:"error"`
	Plan         *Plan      `json:"plan"`
	Run          *Run       `json:"run"`
	RebootNeeded bool       `json:"rebootNeeded"`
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

type Target struct {
	Role      string     `json:"role"`
	System    string     `json:"system"`
	SSH       NullString `json:"ssh"`
	Attribute string     `json:"attribute"`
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
	case roleMac:
		return 1
	default:
		return 2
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
