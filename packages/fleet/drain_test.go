package main

import (
	"context"
	"slices"
	"strings"
	"testing"
	"time"
)

func kubectlCmd(node string, args ...string) string {
	return sshCmd("deploy-"+node, append([]string{sudo, "-n", "k3s", "kubectl"}, args...)...)
}

func drainCmd(node string) string {
	return sshCmd("deploy-"+node, sudo, "-n", systemBin+"/timeout", "930s", "k3s", "kubectl", "drain", node, "--ignore-daemonsets", "--delete-emptydir-data", "--timeout=15m0s")
}

func cordonCmd(via, node string) string {
	return kubectlCmd(via, "patch", "node", node, "--type=merge", "-p")
}

func releaseCmd(via, node string) string {
	return kubectlCmd(via, "patch", "node", node, "--type=json", "-p")
}

func (s *fleetSim) indexPrefix(prefix string) int {
	s.f.mu.Lock()
	defer s.f.mu.Unlock()
	return slices.IndexFunc(s.f.calls, func(c string) bool { return strings.HasPrefix(c, prefix) })
}

func stranded(mark string) string {
	return strings.Replace(nodesReady, `"name":"espresso-1","resourceVersion":"7"},"status"`, `"name":"espresso-1","resourceVersion":"7","annotations":{"fleet/cordoned-by":"`+mark+`"}},"spec":{"unschedulable":true},"status"`, 1)
}

func rebootCmd(node string) string {
	return sshCmd("deploy-"+node, sudo, "-n", systemBin+"/systemd-run", "--unit="+rebootUnit, "--collect", "--quiet", "--on-active=3", systemBin+"/systemctl", "reboot")
}

func setNodes(s *fleetSim, out string) {
	s.f.set(kubectlCmd("espresso-0", "get", "nodes", "-o", "json"), reply{out: out})
}

func clusterNeedsRestart(t *testing.T) *fleetSim {
	t.Helper()
	s := newFleetSim(t)
	for _, name := range []string{"espresso-0", "espresso-1"} {
		probe := shCmd("deploy-"+name, probeScript)
		stale := strings.Replace(probeOut("/nix/store/old-nixos-system-"+name, ""), "booted="+kernelOne, "booted=/nix/store/linux-old/bzImage", 1)
		s.f.set(probe, reply{out: stale})
		s.f.set(rebootCmd(name), reply{do: func() {
			s.f.set(probe, reply{out: strings.Replace(probeOut("/nix/store/old-nixos-system-"+name, ""), "boot=boot-1", "boot=boot-2", 1)})
		}})
	}
	refreshed(t, s.a)
	return s
}

func TestClusterRestartDrainsEachNodeAndUncordonsIt(t *testing.T) {
	s := clusterNeedsRestart(t)
	if err := s.a.Restart(context.Background(), "espresso"); err != nil {
		t.Fatal(err)
	}
	last := -1
	for _, name := range []string{"espresso-0", "espresso-1"} {
		for _, key := range []string{cordonCmd("espresso-0", name), drainCmd(name), rebootCmd(name), releaseCmd("espresso-0", name)} {
			i := s.indexPrefix(key)
			if i <= last {
				t.Fatalf("%s ran at %d, after %d", key, i, last)
			}
			last = i
		}
	}
}

func TestClusterRestartLeavesACordonedNodeAlone(t *testing.T) {
	s := clusterNeedsRestart(t)
	setNodes(s, strings.Replace(nodesReady, `"resourceVersion":"7"},"status"`, `"resourceVersion":"7"},"spec":{"unschedulable":true},"status"`, 1))
	err := s.a.Restart(context.Background(), "espresso")
	checkErr(t, err, "espresso-0 is cordoned")
	if s.f.called(sshCmd("deploy-espresso-0", sudo, "-n", "k3s", "kubectl", "patch")) || s.f.ran(drainCmd("espresso-0")) || s.f.ran(rebootCmd("espresso-0")) {
		t.Fatal("touched a node someone else cordoned")
	}
}

func TestFailedDrainUncordonsWithoutRestarting(t *testing.T) {
	s := clusterNeedsRestart(t)
	s.f.set(drainCmd("espresso-0"), reply{err: &ExitError{Command: "ssh", Code: 1, Detail: "Cannot evict pod as it would violate the pod's disruption budget."}})
	err := s.a.Restart(context.Background(), "espresso")
	checkErr(t, err, "not restarting: drain espresso-0")
	if s.f.ran(rebootCmd("espresso-0")) || s.f.ran(drainCmd("espresso-1")) {
		t.Fatal("restarted after a failed drain")
	}
	if !s.f.called(releaseCmd("espresso-0", "espresso-0")) {
		t.Fatal("left espresso-0 cordoned")
	}
}

func TestPeerFailingDuringTheDrainStopsTheRestart(t *testing.T) {
	s := clusterNeedsRestart(t)
	s.f.set(drainCmd("espresso-0"), reply{do: func() {
		setNodes(s, strings.Replace(nodesReady, `"status":"True"}]}}]}`, `"status":"False"}]}}]}`, 1))
	}})
	err := s.a.Restart(context.Background(), "espresso")
	checkErr(t, err, "espresso-1 is not Ready")
	if s.f.ran(rebootCmd("espresso-0")) {
		t.Fatal("restarted espresso-0 while espresso-1 was down")
	}
	if !s.f.called(releaseCmd("espresso-0", "espresso-0")) {
		t.Fatal("left espresso-0 cordoned")
	}
}

func TestFailedRestartLeavesTheCordonForTheNextRun(t *testing.T) {
	s := clusterNeedsRestart(t)
	s.f.set(rebootCmd("espresso-0"), reply{err: &ExitError{Command: "ssh", Code: 1, Detail: "sudo: a password is required"}})
	err := s.a.Restart(context.Background(), "espresso")
	checkErr(t, err, "espresso-0 stays cordoned until the next cluster update or restart, or kubectl uncordon espresso-0")
	if s.f.called(sshCmd("deploy-espresso-0", sudo, "-n", "k3s", "kubectl", "patch", "node", "espresso-0", "--type=json")) {
		t.Fatal("lifted the cordon of a node whose restart may still be pending")
	}
}

func TestLostDrainSessionKeepsTheCordon(t *testing.T) {
	s := clusterNeedsRestart(t)
	s.f.set(drainCmd("espresso-0"), reply{err: &ExitError{Command: "ssh", Code: sshFailed, Detail: "Connection reset by peer"}})
	err := s.a.Restart(context.Background(), "espresso")
	checkErr(t, err, "the drain may still be running there")
	if s.f.ran(rebootCmd("espresso-0")) || s.f.called(sshCmd("deploy-espresso-0", sudo, "-n", "k3s", "kubectl", "patch", "node", "espresso-0", "--type=json")) {
		t.Fatal("acted on espresso-0 while its drain may still be running")
	}
}

func TestStorageDegradedDuringTheDrainStopsTheRestart(t *testing.T) {
	s := clusterNeedsRestart(t)
	s.f.set(drainCmd("espresso-0"), reply{do: func() { s.storage("deploy-espresso-0", 2) }})
	err := s.a.Restart(context.Background(), "espresso")
	checkErr(t, err, "storage is rebuilding")
	if s.f.ran(rebootCmd("espresso-0")) {
		t.Fatal("restarted espresso-0 while a volume was degraded")
	}
	if !s.f.called(releaseCmd("espresso-0", "espresso-0")) {
		t.Fatal("left espresso-0 cordoned")
	}
}

func TestReleaseWhoseReplyWasLostStillCounts(t *testing.T) {
	s := clusterNeedsRestart(t)
	for _, via := range []string{"espresso-0", "espresso-1"} {
		for _, node := range []string{"espresso-0", "espresso-1"} {
			s.f.set(releaseCmd(via, node)+"*", reply{err: &ExitError{Command: "ssh", Code: sshFailed}})
		}
	}
	if err := s.a.Restart(context.Background(), "espresso"); err != nil {
		t.Fatalf("a release that landed was reported as failed: %v", err)
	}
}

func TestLocksOutliveTheLongestClusterWalk(t *testing.T) {
	lifetime, err := time.ParseDuration(lockLifetime)
	if err != nil {
		t.Fatal(err)
	}
	if longest := 3 * (evalTimeout + switchDeadline + storageDeadline); lifetime < longest {
		t.Fatalf("locks last %s, but a 3-node walk can take %s", lifetime, longest)
	}
}

func TestClusterRunLiftsACordonAnEarlierRunLeftBehind(t *testing.T) {
	s := clusterNeedsRestart(t)
	mark := newMark("ristretto", now.Add(-time.Hour))
	setNodes(s, stranded(mark))
	lift := kubectlCmd("espresso-0", "patch", "node", "espresso-1", "--type=json", "-p", releasePatch(mark))
	s.f.set(lift, reply{do: func() { setNodes(s, nodesReady) }})
	if err := s.a.Restart(context.Background(), "espresso"); err != nil {
		t.Fatal(err)
	}
	if lifted, drained := s.index(lift), s.index(drainCmd("espresso-0")); lifted < 0 || lifted > drained {
		t.Fatalf("lifted the stranded cordon at %d, drained at %d", lifted, drained)
	}
}

func TestClusterRunWaitsOutAnEarlierDrainThatMayStillRun(t *testing.T) {
	s := clusterNeedsRestart(t)
	setNodes(s, stranded(newMark("ristretto", now.Add(-5*time.Minute))))
	err := s.a.Restart(context.Background(), "espresso")
	checkErr(t, err, "its drain may still be running")
	if s.f.called(releaseCmd("espresso-0", "espresso-1")) || s.f.called(cordonCmd("espresso-0", "espresso-0")) {
		t.Fatal("acted while an earlier drain may still be running")
	}
}
