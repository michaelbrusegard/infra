package main

import (
	"slices"
	"testing"
)

func TestGitSSHArgs(t *testing.T) {
	env := map[string]string{
		"FLEET_DEPLOY_KEY_INFRA":   "/etc/fleet/infra",
		"FLEET_DEPLOY_KEY_SECRETS": "/etc/fleet/secrets",
		"FLEET_KNOWN_HOSTS":        "/nix/store/known-hosts",
	}
	getenv := func(k string) string { return env[k] }
	tests := []struct {
		name string
		args []string
		key  string
		want string
	}{
		{name: "infra, scp style", args: []string{"git@github.com", "git-upload-pack 'michaelbrusegard/infra.git'"}, key: "/etc/fleet/infra"},
		{name: "secrets, url style", args: []string{"-o", "SendEnv=GIT_PROTOCOL", "git@github.com", "git-upload-pack '/michaelbrusegard/infra-secrets.git'"}, key: "/etc/fleet/secrets"},
		{name: "other host", args: []string{"git@evil.example", "git-upload-pack 'michaelbrusegard/infra.git'"}, want: "refusing to connect"},
		{name: "other user", args: []string{"root@github.com", "git-upload-pack 'michaelbrusegard/infra.git'"}, want: "refusing to connect"},
		{name: "host as an option", args: []string{"-oProxyCommand=sh", "git-upload-pack 'michaelbrusegard/infra.git'"}, want: "refusing to connect"},
		{name: "other repo", args: []string{"git@github.com", "git-upload-pack 'michaelbrusegard/other.git'"}, want: "refusing to run"},
		{name: "push", args: []string{"git@github.com", "git-receive-pack 'michaelbrusegard/infra.git'"}, want: "refusing to run"},
		{name: "trailing command", args: []string{"git@github.com", "git-upload-pack 'michaelbrusegard/infra.git'; sh"}, want: "refusing to run"},
		{name: "no command", args: []string{"git@github.com"}, want: "expected a destination"},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			args, err := gitSSHArgs(tt.args, getenv)
			checkErr(t, err, tt.want)
			if tt.want != "" {
				return
			}
			n := len(args)
			if args[n-2] != "git@github.com" || args[n-1] != tt.args[len(tt.args)-1] || args[n-3] != "--" || !slices.Contains(args, tt.key) {
				t.Fatalf("args = %q", args)
			}
			if slices.Contains(args, "SendEnv=GIT_PROTOCOL") {
				t.Fatalf("passed git's options through: %q", args)
			}
		})
	}
	if _, err := gitSSHArgs([]string{"git@github.com", "git-upload-pack 'michaelbrusegard/infra.git'"}, func(string) string { return "" }); err == nil {
		t.Fatal("connected without a deploy key")
	}
}
