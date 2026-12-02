package main

import (
	"slices"
	"testing"
	"time"
)

func TestParseFacts(t *testing.T) {
	linux := parseFacts("running=6.18.33\ninstalled=6.18.64\nuptime=86400.00\nboottime=\nupdated=1796193762\ndisk=4\nfailed=fancontrol.service \n", now)
	if linux.Kernel != "6.18.33" || linux.NextKernel != "6.18.64" || linux.Disk != 4 || !slices.Equal(linux.Failed, []string{"fancontrol.service"}) {
		t.Fatalf("linux = %+v", linux)
	}
	if !linux.UpSince.Equal(now.Add(-24*time.Hour).Truncate(time.Second)) || !linux.UpdatedAt.Equal(time.Unix(1796193762, 0)) {
		t.Fatalf("linux times = %v %v", linux.UpSince, linux.UpdatedAt)
	}
	mac := parseFacts("running=\ninstalled=\nuptime=\nboottime=1795910474\nupdated=1796187257\ndisk=19\nfailed=\n", now)
	if mac.Kernel != "" || mac.NextKernel != "" || !mac.UpSince.Equal(time.Unix(1795910474, 0)) || len(mac.Failed) != 0 || mac.Failed == nil {
		t.Fatalf("mac = %+v", mac)
	}
	current := parseFacts("running=6.18.64\ninstalled=6.18.64\n", now)
	if current.NextKernel != "" {
		t.Fatalf("current = %+v", current)
	}
}
