package main

import (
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
	"text/tabwriter"
	"time"
)

const (
	exitUsage = 2
	exitBusy  = 75
)

const usage = `usage: fleet [--repo URL] <command>

  status [--refresh] [--json]       show the hosts, refreshing them from main first
  plan <host>                       build main for a host and list what changes
  apply <host>                      switch a host to its plan
  start <plan|apply|refresh> [host] run one of those detached, as a systemd user unit
  cancel <host>                     drop a host's plan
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

func newApp(repo string) *App {
	hostname, _ := os.Hostname()
	self, _ := os.Executable()
	a := &App{
		Repo:     repo,
		Hostname: hostname,
		Shell:    lookup("FLEET_SH", "sh"),
		NixEnv:   lookup("FLEET_NIX_ENV", "nix-env"),
		Self:     self,
		Store:    Store{Dir: stateDir()},
		Runner:   execRunner{},
		Now:      time.Now,
	}
	a.Env = map[string]string{"FLEET_REPO": a.Repo, "FLEET_SH": a.Shell, "FLEET_NIX_ENV": a.NixEnv}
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

func runDarwin(ctx context.Context, args []string) error {
	if len(args) != 1 || (args[0] != actionPlan && args[0] != actionApply) {
		return usageError("usage: fleet darwin <plan|apply>")
	}
	dir := os.Getenv("FLEET_DARWIN_STATE")
	if dir == "" {
		dir = "/var/lib/fleet-darwin"
	}
	d := &Darwin{
		Repo:      os.Getenv("FLEET_REPO"),
		Attribute: os.Getenv("FLEET_ATTRIBUTE"),
		NixEnv:    lookup("FLEET_NIX_ENV", "nix-env"),
		StateDir:  dir,
		SudoUser:  os.Getenv("SUDO_USER"),
		Runner:    execRunner{},
		Log:       os.Stderr,
		Out:       os.Stdout,
	}
	if d.Repo == "" || d.Attribute == "" {
		return errors.New("FLEET_REPO and FLEET_ATTRIBUTE must be set")
	}
	if args[0] == actionPlan {
		return d.Plan(ctx)
	}
	return d.Apply(ctx)
}

func dispatch(ctx context.Context, args []string) error {
	global := flag.NewFlagSet("fleet", flag.ContinueOnError)
	global.SetOutput(io.Discard)
	repo := global.String("repo", os.Getenv("FLEET_REPO"), "")
	if err := global.Parse(args); err != nil {
		return usageError(err.Error())
	}
	args = global.Args()
	if len(args) == 0 {
		return usageError("no command")
	}
	command, args := args[0], args[1:]
	switch command {
	case "darwin":
		return runDarwin(ctx, args)
	case "git-ssh":
		return runGitSSH(args)
	}
	a := newApp(*repo)
	needsRepo := command == "status" || command == actionPlan || command == actionApply
	if needsRepo && a.Repo == "" {
		return errors.New("set the repository with --repo or FLEET_REPO")
	}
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
	case actionPlan, actionApply:
		name, err := host(args)
		if err != nil {
			return err
		}
		return a.Locked(func() error {
			if command == actionPlan {
				return a.Plan(ctx, name)
			}
			return a.Apply(ctx, name)
		})
	case "start":
		if len(args) < 1 || len(args) > 2 {
			return usageError("usage: fleet start <plan|apply|refresh> [host]")
		}
		name := ""
		if len(args) == 2 {
			name = args[1]
		}
		return a.Start(ctx, args[0], name)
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
