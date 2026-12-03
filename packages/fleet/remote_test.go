package main

import (
	"context"
	"errors"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"testing"
	"time"
)

const (
	macOld    = "/nix/store/old-nixos-system-macchiato"
	macNew    = "/nix/store/new-nixos-system-macchiato"
	kernelOne = "/nix/store/linux-a/bzImage"
	serversJ  = `{"forte":{"role":"workstation","platform":"nixos","system":"x86_64-linux","ssh":null,"attribute":"nixosConfigurations.forte.config.system.build.toplevel"},` +
		`"macchiato":{"role":"router","platform":"nixos","system":"x86_64-linux","ssh":"deploy-macchiato","buildOnTarget":true,"attribute":"nixosConfigurations.macchiato.config.system.build.toplevel"},` +
		`"freddo":{"role":"server","platform":"nixos","system":"aarch64-linux","ssh":"deploy-freddo","attribute":"nixosConfigurations.freddo.config.system.build.toplevel"},` +
		`"espresso-0":{"role":"cluster","platform":"nixos","system":"x86_64-linux","ssh":"deploy-espresso-0","buildOnTarget":true,"cluster":"espresso","attribute":"nixosConfigurations.espresso-0.config.system.build.toplevel"},` +
		`"espresso-1":{"role":"cluster","platform":"nixos","system":"x86_64-linux","ssh":"deploy-espresso-1","buildOnTarget":true,"cluster":"espresso","attribute":"nixosConfigurations.espresso-1.config.system.build.toplevel"}}`
	nodesReady = `{"items":[{"metadata":{"name":"espresso-0","resourceVersion":"7"},"status":{"conditions":[{"type":"Ready","status":"True"}]}},` +
		`{"metadata":{"name":"espresso-1","resourceVersion":"7"},"status":{"conditions":[{"type":"Ready","status":"True"}]}}]}`
)

var token = strings.Repeat("0f", 16)

func sshCmd(alias string, args ...string) string {
	return "ssh " + strings.Join(freshArgs(alias, remoteCommand(args...)), " ")
}

func shCmd(alias, script string) string { return sshCmd(alias, "sh", "-c", script) }

func probeOut(system, holder string) string {
	lock := "inactive"
	if holder != "" {
		lock = "active"
	}
	return "current=" + system + "\nbooted=" + kernelOne + "\nkernel=" + kernelOne + "\nlock=" + lock + "\nholder=" + holder + "\nboot=boot-1\nbusy=inactive inactive inactive inactive \n"
}

type fleetSim struct {
	t       *testing.T
	a       *App
	f       *fakeRunner
	targets map[string]string
}

func newFleetSim(t *testing.T) *fleetSim {
	t.Helper()
	a, f := newTestApp(t)
	a.Token = func() string { return token }
	clock := now
	a.Now = func() time.Time { return clock }
	a.Sleep = func(_ context.Context, d time.Duration) error {
		clock = clock.Add(d)
		return nil
	}
	s := &fleetSim{t: t, a: a, f: f, targets: map[string]string{
		"macchiato":  macNew,
		"freddo":     "/nix/store/new-nixos-system-freddo",
		"espresso-0": "/nix/store/new-nixos-system-espresso-0",
		"espresso-1": "/nix/store/new-nixos-system-espresso-1",
	}}
	ref := flakeRef(repo, revA)
	f.set("nix eval --json "+ref+"#fleet.hosts", reply{out: serversJ})
	jumps := map[string]string{
		"deploy-macchiato":  "hostname router.asgard\nproxyjump none\n",
		"macchiato":         "hostname router.asgard\nproxyjump none\n",
		"deploy-freddo":     "hostname 10.0.186.17\nproxyjump macchiato\n",
		"deploy-espresso-0": "hostname 10.0.187.2\nproxyjump macchiato\n",
		"deploy-espresso-1": "hostname 10.0.187.3\nproxyjump macchiato\n",
	}
	for alias, out := range jumps {
		f.set("ssh -G "+alias, reply{out: out})
	}
	for name, target := range s.targets {
		alias := "deploy-" + name
		f.set("nix eval --raw "+ref+"#nixosConfigurations."+name+".config.system.build.toplevel.outPath", reply{out: target})
		s.probe(name, "/nix/store/old-nixos-system-"+name, "")
		f.set(sshCmd(alias, lockCommand(lockDescription("forte", token))...), reply{})
		f.set(sshCmd(alias, releaseCommand(lockDescription("forte", token))...), reply{})
		f.set(sshCmd(alias, "true"), reply{})
		f.set(sshCmd(alias, sudo, "-n", "k3s", "kubectl", "get", "nodes", "-o", "json"), reply{out: nodesReady})
		f.set(sshCmd(alias, sudo, "-n", "k3s", "kubectl", "get", "--raw", "/readyz/etcd"), reply{out: "ok\n"})
		s.storage(alias, 0)
		s.guard(name, "")
		s.f.set(drainCmd(name), reply{})
		for _, peer := range []string{"espresso-0", "espresso-1"} {
			f.set(cordonCmd(peer, name)+"*", reply{})
			f.set(releaseCmd(peer, name)+"*", reply{})
		}
		renewals := 0
		for _, peer := range []string{"espresso-0", "espresso-1"} {
			key := sshCmd("deploy-"+peer, sudo, "-n", "k3s", "kubectl", "get", "lease", "-n", "kube-node-lease", name, "-o", "jsonpath={.spec.renewTime}")
			var renew func()
			renew = func() {
				renewals++
				s.f.set(key, reply{out: fmt.Sprintf("2026-12-01T00:00:%02d.000000Z", renewals), do: renew})
			}
			f.set(key, reply{out: "2026-12-01T00:00:00.000000Z", do: renew})
		}
	}
	return s
}

func (s *fleetSim) storage(alias string, degraded int) {
	entries := []string{`{"state":{"status":"Online"}}`}
	for range degraded {
		entries = append(entries, `{"state":{"status":"Degraded"}}`)
	}
	s.f.set(sshCmd(alias, sudo, "-n", "k3s", "kubectl", "get", "--raw", volumesPath), reply{out: `{"entries":[` + strings.Join(entries, ",") + `]}`})
}

func (s *fleetSim) probe(name, system, holder string) {
	s.f.set(shCmd("deploy-"+name, probeScript), reply{out: probeOut(system, holder)})
}

func (s *fleetSim) guard(name, state string) {
	s.f.set(shCmd("deploy-"+name, guardRead), reply{out: "state=" + token + " " + state + "\nreason=\n"})
}

func (s *fleetSim) switchStarts(name string, then func()) string {
	window := guardSeconds
	if strings.HasPrefix(name, "espresso") {
		window = clusterSeconds
	}
	key := sshCmd("deploy-"+name, append([]string{sudo, "-n", systemBin + "/systemd-run"}, guardUnit(s.targets[name], token, window)...)...)
	s.f.set(key, reply{do: then})
	return key
}

func (s *fleetSim) confirms(name string, then func()) string {
	key := shCmd("deploy-"+name, "echo "+token+" | sudo -n tee "+guardDir+"/confirm >/dev/null")
	s.f.set(key, reply{do: then})
	return key
}

func (s *fleetSim) healthySwitch(name string) (string, string) {
	start := s.switchStarts(name, func() { s.guard(name, "confirming") })
	confirm := s.confirms(name, func() {
		s.guard(name, "done")
		s.probe(name, s.targets[name], "")
	})
	return start, confirm
}

func (s *fleetSim) planned(names ...string) {
	s.t.Helper()
	refreshed(s.t, s.a)
	err := s.a.Store.Update(func(st *Status) error {
		for _, name := range names {
			st.host(name).Plan = &Plan{Rev: revA, Target: s.targets[name], Changes: []Change{}}
		}
		return nil
	})
	if err != nil {
		s.t.Fatal(err)
	}
}

func (s *fleetSim) index(key string) int {
	s.f.mu.Lock()
	defer s.f.mu.Unlock()
	return slices.Index(s.f.calls, key)
}

func TestRefreshSeesServersAndLocks(t *testing.T) {
	s := newFleetSim(t)
	s.probe("macchiato", macOld, lockPrefix+"ristretto")
	st := refreshed(t, s.a)
	mac := st.host("macchiato")
	if mac.Role != roleRouter || mac.State != stateBehind || mac.LockedBy != "ristretto" || mac.Platform != "nixos" {
		t.Fatalf("macchiato = %+v", mac)
	}
	if node := st.host("espresso-1"); node.Cluster != "espresso" || node.Role != roleCluster {
		t.Fatalf("espresso-1 = %+v", node)
	}
	if st.Controller != "forte" {
		t.Fatalf("controller = %q", st.Controller)
	}
}

func TestRouterApplyConfirmsThroughFreshConnections(t *testing.T) {
	s := newFleetSim(t)
	s.planned("macchiato")
	start, confirm := s.healthySwitch("macchiato")
	if err := s.a.Apply(context.Background(), "macchiato", revA, macNew); err != nil {
		t.Fatal(err)
	}
	mac := load(t, s.a).host("macchiato")
	if mac.State != stateCurrent || mac.Plan != nil || mac.Run.Step != stepDone {
		t.Fatalf("macchiato = %+v run %+v", mac, mac.Run)
	}
	lock := s.index(sshCmd("deploy-macchiato", lockCommand(lockDescription("forte", token))...))
	reached := s.index(sshCmd("deploy-freddo", "true"))
	release := s.index(sshCmd("deploy-macchiato", releaseCommand(lockDescription("forte", token))...))
	if order := []int{lock, s.index(start), reached, s.index(confirm), release}; lock < 0 || !slices.IsSorted(order) {
		t.Fatalf("lock %d, start %d, behind %d, confirm %d, release %d", lock, s.index(start), reached, s.index(confirm), release)
	}
}

func TestRouterRollsBackWhenItCutsOffTheHostsBehindIt(t *testing.T) {
	s := newFleetSim(t)
	s.planned("macchiato")
	s.switchStarts("macchiato", func() { s.guard("macchiato", "confirming") })
	confirm := s.confirms("macchiato", nil)
	s.f.set(sshCmd("deploy-freddo", "true"), reply{err: &ExitError{Command: "ssh", Code: 255}, do: func() {
		s.f.set(shCmd("deploy-macchiato", guardRead), reply{out: "state=" + token + " rolled-back\nreason=no answer within 90 s\n"})
	}})
	err := s.a.Apply(context.Background(), "macchiato", revA, macNew)
	checkErr(t, err, "rolled back: freddo cannot be reached through macchiato")
	if s.f.ran(confirm) {
		t.Fatal("confirmed a switch that cut off freddo")
	}
	mac := load(t, s.a).host("macchiato")
	if mac.State != stateBehind || mac.Plan == nil || mac.Run.Step != stepFailed {
		t.Fatalf("macchiato = %+v run %+v", mac, mac.Run)
	}
}

func TestApplyWaitsForAnotherController(t *testing.T) {
	s := newFleetSim(t)
	s.planned("freddo")
	s.probe("macchiato", macOld, lockPrefix+"ristretto")
	start := s.switchStarts("freddo", nil)
	err := s.a.Apply(context.Background(), "freddo", revA, s.targets["freddo"])
	if !errors.Is(err, errBusy) || !strings.Contains(err.Error(), "macchiato from ristretto") {
		t.Fatalf("got %v, want busy with macchiato from ristretto", err)
	}
	if s.f.ran(start) {
		t.Fatal("switched freddo while macchiato was being updated")
	}
	if !s.f.ran(sshCmd("deploy-freddo", releaseCommand(lockDescription("forte", token))...)) {
		t.Fatal("kept freddo's lock after backing off")
	}
}

func TestClusterRollsBackANodeThatDoesNotRejoin(t *testing.T) {
	s := newFleetSim(t)
	s.planned("espresso-0", "espresso-1")
	etcd := sshCmd("deploy-espresso-0", sudo, "-n", "k3s", "kubectl", "get", "--raw", "/readyz/etcd")
	s.switchStarts("espresso-0", func() {
		s.guard("espresso-0", "confirming")
		s.f.set(etcd, reply{out: "etcd failed\n", do: func() {
			s.f.set(shCmd("deploy-espresso-0", guardRead), reply{out: "state=" + token + " rolled-back\nreason=no answer within 300 s\n"})
		}})
	})
	confirm0 := s.confirms("espresso-0", nil)
	start1 := s.switchStarts("espresso-1", nil)
	err := s.a.Apply(context.Background(), "espresso", revA, s.targets["espresso-0"]+","+s.targets["espresso-1"])
	checkErr(t, err, "etcd on espresso-0 is not healthy")
	if s.f.ran(confirm0) || s.f.ran(start1) {
		t.Fatal("confirmed espresso-0 or went on while its etcd was unhealthy")
	}
}

func TestClusterWaitsForTheKubeletToCheckIn(t *testing.T) {
	s := newFleetSim(t)
	s.planned("espresso-0", "espresso-1")
	s.switchStarts("espresso-0", func() { s.guard("espresso-0", "confirming") })
	for _, peer := range []string{"espresso-0", "espresso-1"} {
		s.f.set(sshCmd("deploy-"+peer, sudo, "-n", "k3s", "kubectl", "get", "lease", "-n", "kube-node-lease", "espresso-0", "-o", "jsonpath={.spec.renewTime}"), reply{
			out: "2026-12-01T00:00:00.000000Z",
			do: func() {
				s.f.set(shCmd("deploy-espresso-0", guardRead), reply{out: "state=" + token + " rolled-back\nreason=no answer within 300 s\n"})
			},
		})
	}
	confirm := s.confirms("espresso-0", nil)
	err := s.a.Apply(context.Background(), "espresso", revA, s.targets["espresso-0"]+","+s.targets["espresso-1"])
	checkErr(t, err, "kubelet has not checked in since the switch")
	if s.f.ran(confirm) {
		t.Fatal("confirmed espresso-0 on a stale lease")
	}
}

func TestLostRepliesDoNotStrandALockOrASwitch(t *testing.T) {
	s := newFleetSim(t)
	s.planned("freddo")
	description := lockDescription("forte", token)
	s.f.set(sshCmd("deploy-freddo", lockCommand(description)...), reply{err: &ExitError{Command: "ssh", Code: 255}, do: func() {
		s.probe("freddo", "/nix/store/old-nixos-system-freddo", description)
	}})
	start := s.switchStarts("freddo", nil)
	s.f.set(start, reply{err: &ExitError{Command: "ssh", Code: 255}, do: func() { s.guard("freddo", "confirming") }})
	s.confirms("freddo", func() {
		s.guard("freddo", "done")
		s.probe("freddo", s.targets["freddo"], "")
	})
	if err := s.a.Apply(context.Background(), "freddo", revA, s.targets["freddo"]); err != nil {
		t.Fatal(err)
	}
	if !s.f.ran(sshCmd("deploy-freddo", releaseCommand(description)...)) {
		t.Fatal("did not release the lock it took without a reply")
	}
}

func TestApplyWaitsForASwitchStillFinishing(t *testing.T) {
	s := newFleetSim(t)
	s.planned("freddo")
	s.f.set(shCmd("deploy-freddo", probeScript), reply{out: strings.Replace(probeOut("/nix/store/old-nixos-system-freddo", ""), "busy=inactive", "busy=active", 1)})
	start := s.switchStarts("freddo", nil)
	err := s.a.Apply(context.Background(), "freddo", revA, s.targets["freddo"])
	if !errors.Is(err, errBusy) || s.f.ran(start) {
		t.Fatalf("got %v, started %v", err, s.f.ran(start))
	}
}

func TestRollingRestartChecksHealthBeforeEachNode(t *testing.T) {
	s := newFleetSim(t)
	stale := func(name, boot string) {
		out := strings.Replace(probeOut("/nix/store/old-nixos-system-"+name, ""), "booted="+kernelOne, "booted=/nix/store/linux-old/bzImage", 1)
		s.f.set(shCmd("deploy-"+name, probeScript), reply{out: strings.Replace(out, "boot=boot-1", "boot="+boot, 1)})
	}
	stale("espresso-0", "boot-1")
	stale("espresso-1", "boot-1")
	refreshed(t, s.a)
	etcd1 := sshCmd("deploy-espresso-1", sudo, "-n", "k3s", "kubectl", "get", "--raw", "/readyz/etcd")
	s.f.set(rebootCmd("espresso-0"), reply{do: func() {
		s.probe("espresso-0", "/nix/store/old-nixos-system-espresso-0", "")
		s.f.set(shCmd("deploy-espresso-0", probeScript), reply{out: strings.Replace(probeOut("/nix/store/old-nixos-system-espresso-0", ""), "boot=boot-1", "boot=boot-2", 1)})
		s.f.set(etcd1, reply{out: "ok\n", do: func() { s.f.set(etcd1, reply{out: "etcd failed\n"}) }})
	}})
	s.f.set(rebootCmd("espresso-1"), reply{})
	err := s.a.Restart(context.Background(), "espresso")
	if s.f.ran(rebootCmd("espresso-1")) {
		t.Fatalf("restarted espresso-1 while etcd on it was unhealthy (err %v)", err)
	}
	checkErr(t, err, "etcd on espresso-1 is not healthy")
}

func TestLaptopRebootWaitsForASwitch(t *testing.T) {
	a, f := newTestApp(t)
	busy := "systemctl is-active " + busyUnits
	f.set(busy, reply{out: "active\ninactive\ninactive\ninactive\n"})
	checkErr(t, a.Reboot(context.Background()), "a switch is running here")
	if f.ran("systemctl reboot") {
		t.Fatal("rebooted during a switch")
	}
	f.set(busy, reply{out: "inactive\ninactive\ninactive\ninactive\n", err: &ExitError{Command: "systemctl", Code: 3}})
	f.set("systemctl reboot", reply{})
	if err := a.Reboot(context.Background()); err != nil || !f.ran("systemctl reboot") {
		t.Fatalf("did not reboot: %v", err)
	}
}

func TestRollbackThatFailsAsksForAHand(t *testing.T) {
	s := newFleetSim(t)
	s.planned("freddo")
	s.switchStarts("freddo", func() {
		s.f.set(shCmd("deploy-freddo", guardRead), reply{out: "state=" + token + " rollback-failed\nreason=the switch failed, and switching back failed too\n"})
	})
	err := s.a.Apply(context.Background(), "freddo", revA, s.targets["freddo"])
	checkErr(t, err, "switching back failed too; it needs fixing by hand")
	if h := load(t, s.a).host("freddo"); h.Attention == "" {
		t.Fatalf("freddo = %+v", h)
	}
	checkErr(t, canPlan(*load(t, s.a), "freddo"), "freddo needs a hand first")
}

func TestLocalFailedRollbackBlocksTheLaptop(t *testing.T) {
	a, _ := newTestApp(t)
	write := func(name, body string) {
		if err := os.WriteFile(filepath.Join(a.GuardDir, name), []byte(body), 0o644); err != nil {
			t.Fatal(err)
		}
	}
	write("state", token+" rollback-failed\n")
	write("reason", "the switch failed, and switching back failed too\n")
	st := refreshed(t, a)
	if st.host("forte").Attention == "" {
		t.Fatalf("forte = %+v", st.host("forte"))
	}
	checkErr(t, canPlan(*st, "forte"), "forte needs a hand first")
}

func TestRouterWaitsWhenAHostBehindItCannotBeRead(t *testing.T) {
	s := newFleetSim(t)
	s.planned("macchiato")
	start := s.switchStarts("macchiato", nil)
	s.f.set(shCmd("deploy-espresso-1", probeScript), reply{err: &ExitError{Command: "ssh", Code: 255}})
	err := s.a.Apply(context.Background(), "macchiato", revA, macNew)
	checkErr(t, err, "cannot tell whether espresso-1 is being updated")
	if s.f.ran(start) {
		t.Fatal("switched macchiato without knowing what espresso-1 is doing")
	}
}

func TestClusterAppliesOneNodeAtATime(t *testing.T) {
	s := newFleetSim(t)
	s.planned("espresso-0", "espresso-1")
	start0, confirm0 := s.healthySwitch("espresso-0")
	start1, confirm1 := s.healthySwitch("espresso-1")
	targets := s.targets["espresso-0"] + "," + s.targets["espresso-1"]
	if err := s.a.Apply(context.Background(), "espresso", revA, targets); err != nil {
		t.Fatal(err)
	}
	if !slices.IsSorted([]int{s.index(start0), s.index(confirm0), s.index(start1), s.index(confirm1)}) {
		t.Fatalf("switches overlapped: %d %d %d %d", s.index(start0), s.index(confirm0), s.index(start1), s.index(confirm1))
	}
	st := load(t, s.a)
	for _, name := range []string{"espresso-0", "espresso-1"} {
		if h := st.host(name); h.State != stateCurrent || h.Run.Step != stepDone {
			t.Fatalf("%s = %+v run %+v", name, h, h.Run)
		}
	}
	if st.Running != "" {
		t.Fatalf("still running %q", st.Running)
	}
}

func TestClusterStopsAtTheFirstFailedNode(t *testing.T) {
	s := newFleetSim(t)
	s.planned("espresso-0", "espresso-1")
	s.switchStarts("espresso-0", func() {
		s.f.set(shCmd("deploy-espresso-0", guardRead), reply{out: "state=" + token + " rolled-back\nreason=the switch failed\n"})
	})
	start1 := s.switchStarts("espresso-1", nil)
	err := s.a.Apply(context.Background(), "espresso", revA, s.targets["espresso-0"]+","+s.targets["espresso-1"])
	checkErr(t, err, "espresso-0: rolled back: the switch failed")
	if s.f.ran(start1) {
		t.Fatal("went on to espresso-1 after espresso-0 rolled back")
	}
	if run := load(t, s.a).host("espresso-1").Run; run.Step != stepFailed || !strings.Contains(run.Message, "espresso-0 failed") {
		t.Fatalf("espresso-1 run = %+v", run)
	}
}

func TestClusterDoesNotStartUnhealthy(t *testing.T) {
	s := newFleetSim(t)
	s.planned("espresso-0", "espresso-1")
	start0 := s.switchStarts("espresso-0", nil)
	s.f.set(sshCmd("deploy-espresso-1", sudo, "-n", "k3s", "kubectl", "get", "--raw", "/readyz/etcd"), reply{out: "etcd failed\n"})
	err := s.a.Apply(context.Background(), "espresso", revA, s.targets["espresso-0"]+","+s.targets["espresso-1"])
	checkErr(t, err, "not starting: etcd on espresso-1 is not healthy")
	if s.f.ran(start0) {
		t.Fatal("switched a node of an unhealthy cluster")
	}
}

func TestParseDiffClosures(t *testing.T) {
	out := "netbird: 0.62.1 → 0.63.0, +1.2 MiB\n" +
		"htop: ∅ → 3.4.1, +412.0 KiB\n" +
		"oldtool: 1.0 → ∅, -88.1 KiB\n" +
		"glibc: 2.42, 2.42-bin → 2.42, 2.42-bin, +0.1 KiB\n" +
		"linux: 6.18.57 → 6.18.64\n" +
		"nixos-system-macchiato: -12.0 KiB\n" +
		"aws-c-auth: 0.9.1 → 1.0.0, \x1b[31;1m46.6 KiB\x1b[0m\n" +
		"aws-c-io: 0.27.2 → 1.0.0\n"
	p := parseDiffClosures(out)
	if p.Packages != 4 || p.Changes[0].Name != "netbird" || p.Changes[1].To != "6.18.64" || p.Changes[2] != (Change{Name: "aws-c-auth", From: "0.9.1", To: "1.0.0"}) {
		t.Fatalf("changes = %+v", p.Changes)
	}
	if !slices.Equal(p.AddedNames, []string{"htop"}) || !slices.Equal(p.RemovedNames, []string{"oldtool"}) {
		t.Fatalf("added %v removed %v", p.AddedNames, p.RemovedNames)
	}
}

func TestProbeParsing(t *testing.T) {
	p := parseProbe("current=/nix/store/a\nbooted=/k1\nkernel=/k2\nlock=active\nholder=fleet: ristretto\nboot=b\n")
	if p.Current != "/nix/store/a" || !p.rebootNeeded() || p.lockedBy() != "ristretto" {
		t.Fatalf("probe = %+v", p)
	}
	stuck := parseProbe("current=/nix/store/a\nguard=" + token + " rollback-failed\nwhy=the switch failed, and switching back failed too\n")
	if stuck.attention() != "the switch failed, and switching back failed too" {
		t.Fatalf("attention = %q", stuck.attention())
	}
	mac := parseProbe("current=/nix/store/d\nbooted=\nkernel=\nlock=\nholder=\nboot=\n")
	if mac.rebootNeeded() || mac.lockedBy() != "" {
		t.Fatalf("darwin probe = %+v", mac)
	}
}

func TestGuardScriptSurvivesQuoting(t *testing.T) {
	if strings.Contains(guardScript, "'") || strings.Contains(probeScript, "'") || strings.Contains(guardRead, "'") {
		t.Fatal("a script contains a single quote")
	}
	if got := shellQuote("it's"); got != `'it'\''s'` {
		t.Fatalf("got %s", got)
	}
	if got := remoteCommand("sudo", "-n", "/run/x", "a b"); got != "sudo -n /run/x 'a b'" {
		t.Fatalf("got %s", got)
	}
}

func TestServerPlanCopiesPathsBuiltHere(t *testing.T) {
	s := newFleetSim(t)
	refreshed(t, s.a)
	target := s.targets["freddo"]
	ref := flakeRef(repo, revA)
	s.f.set("nix build "+ref+"#nixosConfigurations.freddo.config.system.build.toplevel --out-link "+s.a.Store.Root("freddo")+" --print-out-paths", reply{out: target + "\n"})
	copyKey := "nix copy --no-check-sigs --to ssh-ng://deploy-freddo " + target
	s.f.set(copyKey, reply{})
	s.f.set(sshCmd("deploy-freddo", "sh", "-c", realiseScript, "fleet-plan", target), reply{out: target + "\n"})
	s.f.set(sshCmd("deploy-freddo", "nix", "--extra-experimental-features", "nix-command", "store", "diff-closures", currentSystem, target), reply{})
	s.f.set(sshCmd("deploy-freddo", "readlink", "-f", currentSystem+"/kernel", target+"/kernel"), reply{out: kernelOne + "\n" + kernelOne + "\n"})
	if err := s.a.Plan(context.Background(), "freddo"); err != nil {
		t.Fatal(err)
	}
	if !s.f.ran(copyKey) {
		t.Fatalf("the system was not copied without signature checks: %v", s.f.calls)
	}
}

func TestServerRestartRefusedOnTheHostFailsAtOnce(t *testing.T) {
	s := newFleetSim(t)
	out := strings.Replace(probeOut("/nix/store/old-nixos-system-freddo", ""), "booted="+kernelOne, "booted=/nix/store/linux-old/bzImage", 1)
	s.f.set(shCmd("deploy-freddo", probeScript), reply{out: out})
	refreshed(t, s.a)
	reboot := sshCmd("deploy-freddo", sudo, "-n", systemBin+"/systemd-run", "--unit="+rebootUnit, "--collect", "--quiet", "--on-active=3", systemBin+"/systemctl", "reboot")
	s.f.set(reboot, reply{err: &ExitError{Command: "ssh", Code: 1, Detail: "sudo: a password is required"}})
	start := s.a.Now()
	err := s.a.Restart(context.Background(), "freddo")
	checkErr(t, err, "a password is required")
	if waited := s.a.Now().Sub(start); waited > time.Minute {
		t.Fatalf("waited %s for a restart the host refused", waited)
	}
}

func TestSwitchThatNeverStartsFailsSoon(t *testing.T) {
	s := newFleetSim(t)
	s.planned("freddo")
	s.switchStarts("freddo", nil)
	start := s.a.Now()
	err := s.a.Apply(context.Background(), "freddo", revA, s.targets["freddo"])
	checkErr(t, err, "never started")
	if waited := s.a.Now().Sub(start); waited > startDeadline+time.Minute {
		t.Fatalf("waited %s for a switch that never started", waited)
	}
}

func TestSlowFirstStateWhileSwitchingKeepsWaiting(t *testing.T) {
	s := newFleetSim(t)
	s.planned("freddo")
	busy := strings.Replace(probeOut("/nix/store/old-nixos-system-freddo", ""), "busy=inactive", "busy=active", 1)
	reads := 0
	var slow func()
	slow = func() {
		reads++
		if reads < 80 {
			s.f.set(shCmd("deploy-freddo", guardRead), reply{out: "state=\nreason=\n", do: slow})
			return
		}
		s.guard("freddo", "confirming")
	}
	s.switchStarts("freddo", func() {
		s.f.set(shCmd("deploy-freddo", probeScript), reply{out: busy})
		s.f.set(shCmd("deploy-freddo", guardRead), reply{out: "state=\nreason=\n", do: slow})
	})
	s.confirms("freddo", func() {
		s.guard("freddo", "done")
		s.probe("freddo", s.targets["freddo"], "")
	})
	if err := s.a.Apply(context.Background(), "freddo", revA, s.targets["freddo"]); err != nil {
		t.Fatalf("gave up on a switch that was running: %v", err)
	}
}

func TestClusterDoesNotStartWhileStorageRebuilds(t *testing.T) {
	s := newFleetSim(t)
	s.planned("espresso-0", "espresso-1")
	start0 := s.switchStarts("espresso-0", nil)
	s.storage("deploy-espresso-0", 3)
	err := s.a.Apply(context.Background(), "espresso", revA, s.targets["espresso-0"]+","+s.targets["espresso-1"])
	checkErr(t, err, "not starting: storage is rebuilding: 3 of 4 volumes are degraded")
	if s.f.ran(start0) {
		t.Fatal("switched a node while the storage was rebuilding")
	}
}

func TestClusterWaitsForStorageBetweenNodes(t *testing.T) {
	s := newFleetSim(t)
	s.planned("espresso-0", "espresso-1")
	storage := sshCmd("deploy-espresso-0", sudo, "-n", "k3s", "kubectl", "get", "--raw", volumesPath)
	settled := false
	reads := 0
	var rebuilding func()
	rebuilding = func() {
		if reads++; reads >= 4 {
			s.storage("deploy-espresso-0", 0)
			settled = true
			return
		}
		s.f.set(storage, reply{out: `{"entries":[{"state":{"status":"Degraded"}}]}`, do: rebuilding})
	}
	s.switchStarts("espresso-0", func() { s.guard("espresso-0", "confirming") })
	s.confirms("espresso-0", func() {
		s.guard("espresso-0", "done")
		s.probe("espresso-0", s.targets["espresso-0"], "")
		s.f.set(storage, reply{out: `{"entries":[{"state":{"status":"Degraded"}}]}`, do: rebuilding})
	})
	s.switchStarts("espresso-1", func() {
		if !settled {
			t.Error("switched espresso-1 while the storage was still rebuilding")
		}
		s.guard("espresso-1", "confirming")
	})
	s.confirms("espresso-1", func() {
		s.guard("espresso-1", "done")
		s.probe("espresso-1", s.targets["espresso-1"], "")
	})
	if err := s.a.Apply(context.Background(), "espresso", revA, s.targets["espresso-0"]+","+s.targets["espresso-1"]); err != nil {
		t.Fatal(err)
	}
	if !settled {
		t.Fatal("never waited for the storage")
	}
}

func TestRouterCarryingTheClusterWaitsForStorage(t *testing.T) {
	s := newFleetSim(t)
	out := strings.Replace(probeOut(macOld, ""), "booted="+kernelOne, "booted=/nix/store/linux-old/bzImage", 1)
	s.f.set(shCmd("deploy-macchiato", probeScript), reply{out: out})
	refreshed(t, s.a)
	s.storage("deploy-espresso-0", 2)
	err := s.a.Restart(context.Background(), "macchiato")
	checkErr(t, err, "not restarting: storage is rebuilding")
	if s.f.called(sshCmd("deploy-macchiato", sudo, "-n", systemBin+"/systemd-run")) {
		t.Fatal("restarted the router the cluster depends on while its storage was rebuilding")
	}
}

func TestStorageWithoutMayastorCountsAsHealthy(t *testing.T) {
	s := newFleetSim(t)
	s.f.set(sshCmd("deploy-espresso-0", sudo, "-n", "k3s", "kubectl", "get", "--raw", volumesPath), reply{err: &ExitError{Command: "ssh", Code: 1, Detail: `Error from server (NotFound): services "openebs-api-rest" not found`}})
	refreshed(t, s.a)
	inv, err := s.a.Store.Inventory()
	if err != nil {
		t.Fatal(err)
	}
	if err := s.a.storageHealthy(context.Background(), io.Discard, []string{"espresso-0", "espresso-1"}, inv); err != nil {
		t.Fatal(err)
	}
}
