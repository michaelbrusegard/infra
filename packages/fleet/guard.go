package main

import (
	"crypto/rand"
	"encoding/hex"
	"regexp"
	"slices"
	"strconv"
	"strings"
)

const (
	guardDir        = "/run/fleet"
	guardSeconds    = 90
	clusterSeconds  = 300
	activateTimeout = "20m"
	guardLifetime   = "90min"
	failsafeUnit    = "fleet-failsafe"
	failsafeDelay   = "95min"
	lockFile        = "/run/fleet.lock"
	switchUnit      = "fleet-switch"
	lockUnit        = "fleet-lock"
	rebootUnit      = "fleet-reboot"
	systemBin       = "/run/current-system/sw/bin"
)

var tokenPattern = regexp.MustCompile(`^[0-9a-f]{32}$`)

const activateFn = `activate() {
  timeout -k 30s 5m nix-env -p "$profile" --set "$1" && timeout -k 30s ` + activateTimeout + ` "$1/bin/switch-to-configuration" switch
}
`

const failsafeScript = `set -u
previous=$1 token=$2 dir=$3 profile=$4
` + activateFn + `say() { echo "$token $1" > "$dir/state"; }
case "$(cat "$dir/state" 2>/dev/null)" in
  "$token done" | "$token rolled-back" | "$token rollback-failed") exit 0 ;;
esac
echo "the switch was interrupted" > "$dir/reason"
say rolling-back
if activate "$previous"; then
  say rolled-back
  exit 1
fi
echo "the switch was interrupted, and switching back failed too" > "$dir/reason"
say rollback-failed
exit 2
`

const guardScript = `set -u
target=$1 token=$2 window=$3 dir=$4 profile=$5 running=$6 failsafe=$7
mkdir -p "$dir"
rm -f "$dir/confirm" "$dir/reason"
say() { echo "$token $1" > "$dir/state"; }
` + activateFn + `previous=$(readlink -f "$running")
systemd-run --unit=` + failsafeUnit + ` --collect --quiet --on-active=` + failsafeDelay + ` --setenv=PATH="$PATH" \
  sh -c "$failsafe" fleet-failsafe "$previous" "$token" "$dir" "$profile" || exit 3
finish() {
  say "$1"
  systemctl stop ` + failsafeUnit + `.timer
  exit "$2"
}
say switching
if activate "$target"; then
  say confirming
  i=0
  while [ "$i" -lt "$window" ]; do
    if [ "$(cat "$dir/confirm" 2>/dev/null)" = "$token" ]; then
      finish done 0
    fi
    sleep 1
    i=$((i + 1))
  done
  echo "no answer within $window s" > "$dir/reason"
else
  echo "the switch failed" > "$dir/reason"
fi
say rolling-back
if activate "$previous"; then
  finish rolled-back 1
fi
echo "$(cat "$dir/reason"), and switching back failed too" > "$dir/reason"
finish rollback-failed 2
`

func newToken() string {
	b := make([]byte, 16)
	_, _ = rand.Read(b)
	return hex.EncodeToString(b)
}

func guardUnit(target, token string, window int) []string {
	return []string{
		"--unit=" + switchUnit, "--collect", "--quiet",
		"--setenv=PATH=" + systemBin,
		"--property=RuntimeMaxSec=" + guardLifetime,
		systemBin + "/sh", "-c", guardScript, "fleet-guard", target, token, strconv.Itoa(window), guardDir, systemProfile, currentSystem, failsafeScript,
	}
}

func shellQuote(s string) string {
	if s != "" && strings.Trim(s, "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_./=:,@+") == "" {
		return s
	}
	return "'" + strings.ReplaceAll(s, "'", `'\''`) + "'"
}

func remoteCommand(args ...string) string {
	quoted := make([]string, len(args))
	for i, a := range args {
		quoted[i] = shellQuote(a)
	}
	return strings.Join(quoted, " ")
}

type guardState struct {
	State  string
	Reason string
}

func parseGuardState(out, token string) guardState {
	var g guardState
	for line := range strings.Lines(out) {
		key, value, ok := strings.Cut(strings.TrimSpace(line), "=")
		if !ok {
			continue
		}
		switch key {
		case "state":
			t, state, ok := strings.Cut(value, " ")
			if ok && t == token {
				g.State = state
			}
		case "reason":
			g.Reason = value
		}
	}
	return g
}

const guardRead = `echo "state=$(cat ` + guardDir + `/state 2>/dev/null)"; echo "reason=$(cat ` + guardDir + `/reason 2>/dev/null)"`

const probeScript = `echo "current=$(readlink /run/current-system)"
echo "booted=$(readlink -f /run/booted-system/kernel 2>/dev/null)"
echo "kernel=$(readlink -f /run/current-system/kernel 2>/dev/null)"
echo "lock=$(systemctl is-active ` + lockUnit + ` 2>/dev/null)"
echo "holder=$(systemctl show -p Description --value ` + lockUnit + ` 2>/dev/null)"
echo "boot=$(cat /proc/sys/kernel/random/boot_id 2>/dev/null)"
echo "guard=$(cat ` + guardDir + `/state 2>/dev/null)"
echo "why=$(cat ` + guardDir + `/reason 2>/dev/null)"
echo "busy=$(systemctl is-active ` + busyUnits + ` 2>/dev/null | tr "\n" " ")"
` + factsScript

func lockCommand(description string) []string {
	return []string{
		sudo, "-n", systemBin + "/flock", "-w", "20", lockFile, systemBin + "/systemd-run", "--unit=" + lockUnit, "--collect", "--quiet",
		"--description=" + description, "--property=RuntimeMaxSec=" + lockLifetime, systemBin + "/sleep", "infinity",
	}
}

func releaseCommand(description string) []string {
	return []string{sudo, "-n", systemBin + "/flock", "-w", "20", lockFile, systemBin + "/timeout", "20", systemBin + "/sh", "-c", releaseScript(description)}
}

func releaseScript(description string) string {
	return `[ "$(systemctl show -p Description --value ` + lockUnit + `)" = "` + description + `" ] && systemctl stop ` + lockUnit + ` || true`
}

const realiseScript = `nix-store --realise "$1" --add-root ` + nixStoreRoot + ` >/dev/null && readlink -f ` + nixStoreRoot

type remoteProbe struct {
	Current, Booted, Kernel, Lock, Holder, Boot, Guard, Why, Busy string
	Facts                                                         *Facts
}

const busyUnits = switchUnit + " " + failsafeUnit + ".timer " + failsafeUnit + ".service " + rebootUnit + ".timer"

func idleStates(out string) bool {
	states := strings.Fields(out)
	return len(states) == len(strings.Fields(busyUnits)) && !slices.ContainsFunc(states, func(s string) bool { return s != "inactive" && s != "failed" })
}

func (p remoteProbe) switching() bool { return !idleStates(p.Busy) }

func (p remoteProbe) attention() string {
	if strings.HasSuffix(p.Guard, " rollback-failed") {
		return p.Why
	}
	return ""
}

func parseProbe(out string) remoteProbe {
	var p remoteProbe
	for line := range strings.Lines(out) {
		key, value, ok := strings.Cut(strings.TrimRight(line, "\r\n"), "=")
		if !ok {
			continue
		}
		switch key {
		case "current":
			p.Current = value
		case "booted":
			p.Booted = value
		case "kernel":
			p.Kernel = value
		case "lock":
			p.Lock = value
		case "holder":
			p.Holder = value
		case "boot":
			p.Boot = value
		case "guard":
			p.Guard = value
		case "why":
			p.Why = value
		case "busy":
			p.Busy = value
		}
	}
	return p
}

const lockPrefix = "fleet: "

func lockDescription(controller, token string) string { return lockPrefix + controller + " " + token }

func (p remoteProbe) lockedBy() string {
	if p.Lock != "active" && p.Lock != "activating" {
		return ""
	}
	if holder, ok := strings.CutPrefix(p.Holder, lockPrefix); ok {
		if fields := strings.Fields(holder); len(fields) > 0 {
			return fields[0]
		}
	}
	return "another controller"
}

func (p remoteProbe) rebootNeeded() bool {
	return p.Booted != "" && p.Kernel != "" && p.Booted != p.Kernel
}

var (
	ansiEscape    = regexp.MustCompile(`\x1b\[[0-9;]*m`)
	closureSize   = regexp.MustCompile(`, [+-]?[0-9.]+ [KMGT]?i?B$`)
	closureChange = regexp.MustCompile(`^([^:\s]+): (.*)$`)
)

func parseDiffClosures(out string) Plan {
	plan := Plan{Changes: []Change{}, AddedNames: []string{}, RemovedNames: []string{}}
	for line := range strings.Lines(out) {
		m := closureChange.FindStringSubmatch(strings.TrimSpace(ansiEscape.ReplaceAllString(line, "")))
		if m == nil {
			continue
		}
		from, to, ok := strings.Cut(closureSize.ReplaceAllString(m[2], ""), " → ")
		if !ok {
			continue
		}
		switch {
		case from == "∅" && to == "∅":
		case from == "∅":
			plan.AddedNames = append(plan.AddedNames, m[1])
		case to == "∅":
			plan.RemovedNames = append(plan.RemovedNames, m[1])
		default:
			before, after := versions(from), versions(to)
			if strings.Join(before, ", ") == strings.Join(after, ", ") {
				continue
			}
			plan.Changes = append(plan.Changes, Change{Name: m[1], From: strings.Join(before, ", "), To: strings.Join(after, ", ")})
		}
	}
	plan.Packages = len(plan.Changes)
	plan.Added, plan.Removed = len(plan.AddedNames), len(plan.RemovedNames)
	return plan
}
