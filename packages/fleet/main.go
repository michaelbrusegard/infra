package main

import (
	"bufio"
	"context"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"io"
	"maps"
	"os"
	"os/exec"
	"path/filepath"
	"slices"
	"strings"
	"text/tabwriter"
	"time"
)

const (
	exitUsage = 2
	exitBusy  = 75
)

const usage = `usage: fleet <command>

  status [--refresh] [--json]   show the hosts, refreshing them from main first
  plan <name>                   build main for a host or cluster and list what changes
  apply <name> <rev> <targets>  switch to the plan reviewed as rev and targets
                                (a cluster's planned targets, comma-joined in node order)
  restart <name>                restart a server, router, or a cluster one node at a time
  start refresh                 run a refresh detached, as a systemd user unit
  wake <name>                   wake a machine that sleeps until something connects
  start plan|apply|restart ...  likewise for plan, apply, restart and wake
  cancel <name>                 drop the plans of a host or cluster
  reboot                        restart this machine unless a switch is running here
`

type usageError string

func (e usageError) Error() string { return string(e) }

func sortedKeys(m map[string]string) []string { return slices.Sorted(maps.Keys(m)) }

func stateDir() string {
	if dir := os.Getenv("XDG_STATE_HOME"); dir != "" {
		return filepath.Join(dir, "fleet")
	}
	home, _ := os.UserHomeDir()
	return filepath.Join(home, ".local", "state", "fleet")
}

func lookup(env, program string) string {
	if v := os.Getenv(env); v != "" {
		return v
	}
	path, _ := exec.LookPath(program)
	return path
}

func newApp() *App {
	hostname, _ := os.Hostname()
	self, _ := os.Executable()
	a := &App{
		Repo:     mainRepo,
		Hostname: hostname,
		Shell:    lookup("FLEET_SH", "sh"),
		NixEnv:   lookup("FLEET_NIX_ENV", "nix-env"),
		Self:     self,
		Store:    Store{Dir: stateDir()},
		Runner:   execRunner{},
		Now:      time.Now,
	}
	a.Env = map[string]string{"FLEET_SH": a.Shell, "FLEET_NIX_ENV": a.NixEnv}
	for _, k := range []string{"PATH", "XDG_STATE_HOME", "SSH_AUTH_SOCK"} {
		if v, ok := os.LookupEnv(k); ok {
			a.Env[k] = v
		}
	}
	return a
}

func printStatus(w io.Writer, st Status, asJSON bool) error {
	if asJSON {
		enc := json.NewEncoder(w)
		enc.SetIndent("", "  ")
		return enc.Encode(st)
	}
	checked := "never"
	if !st.CheckedAt.IsZero() {
		checked = st.CheckedAt.Local().Format(time.DateTime)
	}
	rev := string(st.Rev)
	if len(rev) > 12 {
		rev = rev[:12]
	}
	logf(w, "main %s, checked %s\n", rev, checked)
	if st.Error != "" {
		logf(w, "error: %s\n", st.Error)
	}
	tw := tabwriter.NewWriter(w, 0, 0, 2, ' ', 0)
	for _, h := range st.Hosts {
		detail := string(h.Error)
		if h.Plan != nil {
			detail = fmt.Sprintf("plan: %d changed, %d added, %d removed", h.Plan.Packages, h.Plan.Added, h.Plan.Removed)
		}
		if h.Run.active() {
			detail = fmt.Sprintf("%s: %s", h.Run.Action, h.Run.Step)
		} else if h.Run != nil && h.Run.OK != nil && !*h.Run.OK {
			detail = fmt.Sprintf("%s failed: %s", h.Run.Action, h.Run.Message)
		}
		if h.RebootNeeded {
			detail += " (reboot needed)"
		}
		logf(tw, "%s\t%s\t%s\t%s\n", h.Name, h.Role, h.State, detail)
	}
	return tw.Flush()
}

func host(args []string) (string, error) {
	if len(args) != 1 {
		return "", usageError("expected exactly one host")
	}
	return args[0], nil
}

func stdinFields(r io.Reader, want ...int) ([]string, error) {
	line, err := bufio.NewReader(io.LimitReader(r, 4096)).ReadString('\n')
	if err != nil && !errors.Is(err, io.EOF) {
		return nil, err
	}
	fields := strings.Fields(line)
	if !slices.Contains(want, len(fields)) {
		return nil, usageError("fleet host reads its arguments on stdin")
	}
	return fields, nil
}

func runHost(ctx context.Context, args []string) error {
	if len(args) != 1 || !slices.Contains([]string{actionPlan, actionApply, "confirm", actionRestart}, args[0]) {
		return usageError("usage: fleet host <plan|apply|confirm|restart>")
	}
	dir := os.Getenv("FLEET_HOST_STATE")
	if dir == "" {
		dir = "/var/lib/fleet-host"
	}
	d := &HostSide{
		Repo:      mainRepo,
		Attribute: os.Getenv("FLEET_ATTRIBUTE"),
		Platform:  os.Getenv("FLEET_PLATFORM"),
		NixEnv:    lookup("FLEET_NIX_ENV", "nix-env"),
		StateDir:  dir,
		SudoUser:  os.Getenv("SUDO_USER"),
		Runner:    execRunner{},
		Log:       os.Stderr,
		Out:       os.Stdout,
	}
	if d.Attribute == "" {
		return errors.New("FLEET_ATTRIBUTE must be set")
	}
	switch args[0] {
	case actionPlan:
		return d.Plan(ctx)
	case actionRestart:
		return d.Restart(ctx)
	case "confirm":
		fields, err := stdinFields(os.Stdin, 1)
		if err != nil {
			return err
		}
		return d.Confirm(fields[0])
	}
	fields, err := stdinFields(os.Stdin, 2, 3)
	if err != nil {
		return err
	}
	return d.Apply(ctx, fields[0], fields[1], strings.Join(fields[2:], ""))
}

func dispatch(ctx context.Context, args []string) error {
	if len(args) == 0 {
		return usageError("no command")
	}
	command, args := args[0], args[1:]
	switch command {
	case "host":
		return runHost(ctx, args)
	case "git-ssh":
		return runGitSSH(args)
	}
	a := newApp()
	switch command {
	case "status":
		flags := flag.NewFlagSet("status", flag.ContinueOnError)
		flags.SetOutput(io.Discard)
		refresh := flags.Bool("refresh", false, "")
		asJSON := flags.Bool("json", false, "")
		if err := flags.Parse(args); err != nil || flags.NArg() != 0 {
			return usageError("usage: fleet status [--refresh] [--json]")
		}
		var err error
		if *refresh {
			err = a.Locked(func() error { return a.Refresh(ctx) })
			if errors.Is(err, errBusy) {
				return err
			}
		} else if err = a.Settle(); err != nil {
			return err
		}
		st, loadErr := a.Store.Load()
		if loadErr != nil {
			return loadErr
		}
		return errors.Join(printStatus(os.Stdout, st, *asJSON), err)
	case actionPlan:
		name, err := host(args)
		if err != nil {
			return err
		}
		return a.Locked(func() error { return a.Plan(ctx, name) })
	case actionApply:
		if len(args) != 3 {
			return usageError("usage: fleet apply <host> <rev> <target>")
		}
		return a.Locked(func() error { return a.Apply(ctx, args[0], args[1], args[2]) })
	case actionRestart:
		name, err := host(args)
		if err != nil {
			return err
		}
		return a.Locked(func() error { return a.Restart(ctx, name) })
	case actionWake:
		name, err := host(args)
		if err != nil {
			return err
		}
		return a.Locked(func() error { return a.Wake(ctx, name) })
	case "start":
		if len(args) == 0 {
			return usageError("usage: fleet start <plan|apply|restart|wake|refresh> [host [rev target]]")
		}
		return a.Start(ctx, args[0], args[1:])
	case "reboot":
		if len(args) != 0 {
			return usageError("usage: fleet reboot")
		}
		return a.Reboot(ctx)
	case "cancel":
		name, err := host(args)
		if err != nil {
			return err
		}
		return a.Cancel(name)
	}
	return usageError("unknown command " + command)
}

func main() {
	err := dispatch(context.Background(), os.Args[1:])
	if err == nil {
		return
	}
	fmt.Fprintln(os.Stderr, "fleet:", err)
	if _, ok := errors.AsType[usageError](err); ok {
		fmt.Fprint(os.Stderr, usage)
		os.Exit(exitUsage)
	}
	if errors.Is(err, errBusy) {
		os.Exit(exitBusy)
	}
	os.Exit(1)
}
