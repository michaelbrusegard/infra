package main

import (
	"slices"
	"strconv"
	"strings"
	"time"
)

const factsScript = `echo "running=$(ls /run/booted-system/kernel-modules/lib/modules 2>/dev/null | head -n 1)"
echo "installed=$(ls /run/current-system/kernel-modules/lib/modules 2>/dev/null | head -n 1)"
echo "uptime=$(cut -d " " -f 1 /proc/uptime 2>/dev/null)"
echo "boottime=$(sysctl -n kern.boottime 2>/dev/null | cut -d " " -f 4 | tr -d ,)"
echo "updated=$(stat -c %Y /nix/var/nix/profiles/system 2>/dev/null || stat -f %m /nix/var/nix/profiles/system 2>/dev/null)"
echo "disk=$(df -P /nix 2>/dev/null | tail -n 1 | tr -s " " | cut -d " " -f 5 | tr -d %)"
echo "failed=$(systemctl list-units --failed --plain --no-legend 2>/dev/null | cut -d " " -f 1 | tr "\n" " ")"`

type Facts struct {
	Kernel     string   `json:"kernel"`
	NextKernel string   `json:"nextKernel"`
	UpSince    NullTime `json:"upSince"`
	UpdatedAt  NullTime `json:"updatedAt"`
	Disk       int      `json:"disk"`
	Failed     []string `json:"failed"`
}

func epoch(value string) NullTime {
	seconds, err := strconv.ParseInt(value, 10, 64)
	if err != nil || seconds <= 0 {
		return NullTime{}
	}
	return at(time.Unix(seconds, 0))
}

func parseFacts(out string, now time.Time) *Facts {
	f := Facts{Failed: []string{}}
	var installed string
	for line := range strings.Lines(out) {
		key, value, ok := strings.Cut(strings.TrimRight(line, "\r\n"), "=")
		if !ok {
			continue
		}
		switch key {
		case "running":
			f.Kernel = value
		case "installed":
			installed = value
		case "uptime":
			if up, err := strconv.ParseFloat(value, 64); err == nil && up > 0 {
				f.UpSince = at(now.Add(-time.Duration(up * float64(time.Second))))
			}
		case "boottime":
			if f.UpSince.IsZero() {
				f.UpSince = epoch(value)
			}
		case "updated":
			f.UpdatedAt = epoch(value)
		case "disk":
			f.Disk, _ = strconv.Atoi(value)
		case "failed":
			f.Failed = append(f.Failed, strings.Fields(value)...)
			slices.Sort(f.Failed)
		}
	}
	if installed != f.Kernel {
		f.NextKernel = installed
	}
	return &f
}
