package main

import (
	"errors"
	"fmt"
	"os"
	"os/exec"
	"strings"
	"syscall"
)

const githubLogin = "git@github.com"

var deployKeys = map[string]string{
	"michaelbrusegard/infra.git":         "FLEET_DEPLOY_KEY_INFRA",
	"michaelbrusegard/infra-secrets.git": "FLEET_DEPLOY_KEY_SECRETS",
}

func gitSSHArgs(args []string, getenv func(string) string) ([]string, error) {
	if len(args) < 2 {
		return nil, errors.New("git-ssh: expected a destination and a command")
	}
	dest, command := args[len(args)-2], args[len(args)-1]
	if dest != githubLogin {
		return nil, fmt.Errorf("git-ssh: refusing to connect to %q", dest)
	}
	quoted, ok := strings.CutPrefix(command, "git-upload-pack '")
	repo, closed := strings.CutSuffix(quoted, "'")
	env, known := deployKeys[strings.TrimPrefix(repo, "/")]
	if !ok || !closed || !known {
		return nil, fmt.Errorf("git-ssh: refusing to run %q", command)
	}
	key, knownHosts := getenv(env), getenv("FLEET_KNOWN_HOSTS")
	if key == "" || knownHosts == "" {
		return nil, fmt.Errorf("git-ssh: %s and FLEET_KNOWN_HOSTS must be set", env)
	}
	return []string{
		"-F", "none",
		"-i", key,
		"-o", "IdentitiesOnly=yes",
		"-o", "IdentityAgent=none",
		"-o", "BatchMode=yes",
		"-o", "StrictHostKeyChecking=yes",
		"-o", "UserKnownHostsFile=" + knownHosts,
		"-o", "GlobalKnownHostsFile=/dev/null",
		"--", githubLogin, command,
	}, nil
}

func runGitSSH(args []string) error {
	sshArgs, err := gitSSHArgs(args, os.Getenv)
	if err != nil {
		return err
	}
	ssh, err := exec.LookPath("ssh")
	if err != nil {
		return err
	}
	return syscall.Exec(ssh, append([]string{"ssh"}, sshArgs...), os.Environ())
}
