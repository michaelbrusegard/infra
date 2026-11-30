package main

import (
	"errors"
	"fmt"
	"regexp"
	"slices"
	"strings"
)

const mainRef = "refs/heads/main"

var (
	revPattern   = regexp.MustCompile(`^[0-9a-f]{40}$`)
	nvdEntry     = regexp.MustCompile(`^\[([A-Z])(.)\]\s+#\d+\s+(\S+)\s*(.*)$`)
	multiplicity = regexp.MustCompile(` x\d+$`)
)

func parseLsRemote(out string) (string, error) {
	for line := range strings.Lines(out) {
		fields := strings.Fields(line)
		if len(fields) != 2 || fields[1] != mainRef {
			continue
		}
		if !revPattern.MatchString(fields[0]) {
			return "", fmt.Errorf("git ls-remote returned %q for %s, which is not a commit", fields[0], mainRef)
		}
		return fields[0], nil
	}
	return "", errors.New("git ls-remote did not list " + mainRef)
}

func flakeRef(repo, rev string) string {
	url := repo
	if !strings.Contains(repo, "://") {
		if host, path, ok := strings.Cut(repo, ":"); ok {
			url = "ssh://" + host + "/" + strings.TrimPrefix(path, "/")
		}
	}
	if !strings.HasPrefix(url, "git+") {
		url = "git+" + url
	}
	return url + "?ref=main&rev=" + rev
}

func versions(list string) []string {
	var out []string
	for v := range strings.SplitSeq(list, ", ") {
		v = multiplicity.ReplaceAllString(strings.TrimSpace(v), "")
		if v == "" || v == "<none>" || slices.Contains(out, v) {
			continue
		}
		out = append(out, v)
	}
	return slices.DeleteFunc(slices.Clone(out), func(v string) bool {
		return slices.ContainsFunc(out, func(base string) bool { return strings.HasPrefix(v, base+"-") })
	})
}

func parseNvd(out string) Plan {
	plan := Plan{Changes: []Change{}, AddedNames: []string{}, RemovedNames: []string{}}
	section := ""
	for line := range strings.Lines(out) {
		line = strings.TrimRight(line, "\r\n")
		m := nvdEntry.FindStringSubmatch(line)
		if m == nil {
			section = strings.TrimSuffix(line, ":")
			continue
		}
		switch section {
		case "Version changes":
			from, to, ok := strings.Cut(m[4], " -> ")
			if !ok {
				continue
			}
			before, after := versions(from), versions(to)
			if slices.Equal(before, after) {
				continue
			}
			plan.Changes = append(plan.Changes, Change{
				Name: m[3],
				From: strings.Join(before, ", "),
				To:   strings.Join(after, ", "),
			})
		case "Added packages":
			plan.AddedNames = append(plan.AddedNames, m[3])
		case "Removed packages":
			plan.RemovedNames = append(plan.RemovedNames, m[3])
		}
	}
	plan.Packages = len(plan.Changes)
	plan.Added, plan.Removed = len(plan.AddedNames), len(plan.RemovedNames)
	return plan
}
