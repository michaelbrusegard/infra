package main

import (
	"os"
	"slices"
	"testing"
)

func TestParseLsRemote(t *testing.T) {
	rev := "40c1d3ab2f0e3c5b9a7d6e8f1a2b3c4d5e6f7a8b"
	tests := []struct {
		name    string
		out     string
		want    string
		wantErr bool
	}{
		{name: "single ref", out: rev + "\trefs/heads/main\n", want: rev},
		{name: "among other refs", out: "1111111111111111111111111111111111111111\trefs/heads/mainline\n" + rev + "\trefs/heads/main\n", want: rev},
		{name: "no trailing newline", out: rev + "\trefs/heads/main", want: rev},
		{name: "empty", out: "", wantErr: true},
		{name: "other branch only", out: rev + "\trefs/heads/dev\n", wantErr: true},
		{name: "short hash", out: "40c1d3a\trefs/heads/main\n", wantErr: true},
		{name: "uppercase hash", out: "40C1D3AB2F0E3C5B9A7D6E8F1A2B3C4D5E6F7A8B\trefs/heads/main\n", wantErr: true},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			got, err := parseLsRemote(tt.out)
			if (err != nil) != tt.wantErr {
				t.Fatalf("err = %v, wantErr %v", err, tt.wantErr)
			}
			if got != tt.want {
				t.Fatalf("got %q, want %q", got, tt.want)
			}
		})
	}
}

func TestFlakeRef(t *testing.T) {
	tests := []struct {
		repo string
		want string
	}{
		{"git@github.com:michaelbrusegard/infra.git", "git+ssh://git@github.com/michaelbrusegard/infra.git?ref=main&rev=abc"},
		{"ssh://git@github.com/michaelbrusegard/infra.git", "git+ssh://git@github.com/michaelbrusegard/infra.git?ref=main&rev=abc"},
		{"git+ssh://git@github.com/michaelbrusegard/infra.git", "git+ssh://git@github.com/michaelbrusegard/infra.git?ref=main&rev=abc"},
		{"https://github.com/michaelbrusegard/infra.git", "git+https://github.com/michaelbrusegard/infra.git?ref=main&rev=abc"},
	}
	for _, tt := range tests {
		if got := flakeRef(tt.repo, "abc"); got != tt.want {
			t.Errorf("flakeRef(%q) = %q, want %q", tt.repo, got, tt.want)
		}
	}
}

func TestVersions(t *testing.T) {
	tests := []struct {
		in   string
		want []string
	}{
		{"0.8.0 x2", []string{"0.8.0"}},
		{"<none>, 0.170.0", []string{"0.170.0"}},
		{"<none>", nil},
		{"6.18.57, 6.18.57-modules x2", []string{"6.18.57"}},
		{"1.2.0-lib x6, 1.2.1-lib", []string{"1.2.0-lib", "1.2.1-lib"}},
		{"43.7.11, 44.9.3", []string{"43.7.11", "44.9.3"}},
	}
	for _, tt := range tests {
		if got := versions(tt.in); !slices.Equal(got, tt.want) {
			t.Errorf("versions(%q) = %q, want %q", tt.in, got, tt.want)
		}
	}
}

func TestParseNvdSmall(t *testing.T) {
	tests := []struct {
		name string
		out  string
		want Plan
	}{
		{
			name: "only an added package",
			out: "<<< /nix/var/nix/profiles/system-189-link\n>>> /nix/var/nix/profiles/system-191-link\n" +
				"Added packages:\n[A.]  #1  vdirsyncer-discover  <none>\n" +
				"Closure size: 3213 -> 3214 (23 paths added, 22 paths removed, delta +1, disk usage +336B).\n",
			want: Plan{Added: 1, AddedNames: []string{"vdirsyncer-discover"}, Changes: []Change{}},
		},
		{
			name: "multiplicity alone is not a change",
			out:  "Version changes:\n[C.]  #001  a52dec  0.8.0 x2 -> 0.8.0\n[U*]  #002  netbird  0.62.1 -> 0.63.0\n",
			want: Plan{Packages: 1, Changes: []Change{{Name: "netbird", From: "0.62.1", To: "0.63.0"}}},
		},
		{
			name: "removed and downgraded",
			out:  "Version changes:\n[D.]  #1  breeze-icons  6.31.0 -> 6.26.0\nRemoved packages:\n[R-]  #1  foo  1.0\n[R.]  #2  bar  2.0 x2\n",
			want: Plan{Packages: 1, Removed: 2, RemovedNames: []string{"foo", "bar"}, Changes: []Change{{Name: "breeze-icons", From: "6.31.0", To: "6.26.0"}}},
		},
		{
			name: "no changes",
			out:  "<<< /a\n>>> /b\nNo version or selection state changes.\nClosure size: 1 -> 1 (0 paths added, 0 paths removed, delta +0, disk usage +0B).\n",
			want: Plan{Changes: []Change{}},
		},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			got := parseNvd(tt.out)
			if got.Packages != tt.want.Packages || got.Added != tt.want.Added || got.Removed != tt.want.Removed || !slices.Equal(got.Changes, tt.want.Changes) ||
				len(got.AddedNames) != got.Added || len(got.RemovedNames) != got.Removed ||
				tt.want.AddedNames != nil && !slices.Equal(got.AddedNames, tt.want.AddedNames) ||
				tt.want.RemovedNames != nil && !slices.Equal(got.RemovedNames, tt.want.RemovedNames) {
				t.Fatalf("got %+v, want %+v", got, tt.want)
			}
		})
	}
}

func TestParseNvdForte(t *testing.T) {
	data, err := os.ReadFile("testdata/nvd-forte.txt")
	if err != nil {
		t.Fatal(err)
	}
	plan := parseNvd(string(data))
	if plan.Added != 35 || plan.Removed != 39 || plan.Packages != len(plan.Changes) || plan.Packages != 64 {
		t.Fatalf("got %d changes, %d added, %d removed", plan.Packages, plan.Added, plan.Removed)
	}
	want := map[string]Change{
		"linux":          {Name: "linux", From: "6.18.57", To: "6.18.64"},
		"netbird-client": {Name: "netbird-client", From: "0.81.2", To: "0.82.0"},
		"electron":       {Name: "electron", From: "43.7.11, 44.9.3", To: "43.8.11, 45.3.4"},
		"codex":          {Name: "codex", From: "0.170.0", To: "0.172.0"},
		"claude-code":    {Name: "claude-code", From: "2.1.330", To: "2.1.332"},
		"breeze-icons":   {Name: "breeze-icons", From: "6.31.0", To: "6.26.0"},
	}
	for _, c := range plan.Changes {
		if c.Name == "a52dec" {
			t.Errorf("a52dec only changed multiplicity but was listed: %+v", c)
		}
		if w, ok := want[c.Name]; ok {
			if c != w {
				t.Errorf("got %+v, want %+v", c, w)
			}
			delete(want, c.Name)
		}
	}
	for name := range want {
		t.Errorf("%s is missing from the changes", name)
	}
}
