#!/usr/bin/env python3
"""Reject Sonarr grabs of episodes that have not aired yet.

Sonarr has no equivalent of Radarr's minimum availability: it grabs any
release whose title parses as a monitored missing episode, so a mislabelled
or fake release published a week early gets downloaded. This job removes
and blocklists queued or pending releases for episodes that air more than
MARGIN from now. The margin absorbs wrong air times in the metadata and
broadcasts that precede the streaming release.
"""

import json
import os
import urllib.error
import urllib.parse
import urllib.request
from datetime import UTC, datetime, timedelta

BASE = "http://sonarr-internal.media.svc.cluster.local:8989"
KEY = os.environ["SONARR_API_KEY"]
MARGIN = timedelta(hours=24)


def request(method: str, path: str, params: dict | None = None):
    url = f"{BASE}/api/v3/{path}"
    if params:
        url += "?" + urllib.parse.urlencode(params)
    req = urllib.request.Request(url, headers={"X-Api-Key": KEY}, method=method)
    with urllib.request.urlopen(req, timeout=30) as res:
        payload = res.read().decode()
        return json.loads(payload) if payload else {}


def early(record: dict, now: datetime) -> datetime | None:
    aired = (record.get("episode") or {}).get("airDateUtc")
    if not aired:
        return None
    airs = datetime.fromisoformat(aired)
    return airs if airs - now > MARGIN else None


def main() -> int:
    now = datetime.now(UTC)
    queue = request(
        "GET",
        "queue",
        {"pageSize": 1000, "includeEpisode": "true", "includeSeries": "true"},
    )
    removed = set()
    for record in queue["records"]:
        airs = early(record, now)
        if airs is None:
            continue
        download = record.get("downloadId") or record["title"]
        if download in removed:
            continue
        try:
            request(
                "DELETE",
                f"queue/{record['id']}",
                {
                    "removeFromClient": "true",
                    "blocklist": "true",
                    "skipRedownload": "true",
                },
            )
        except urllib.error.HTTPError as error:
            if error.code != 404:
                raise
        removed.add(download)
        series = (record.get("series") or {}).get("title", record.get("seriesId"))
        episode = record["episode"]
        print(
            f"removed {record['title']} ({record['status']}): {series} "
            f"S{episode['seasonNumber']:02d}E{episode['episodeNumber']:02d} "
            f"airs {airs.isoformat()}"
        )
    print(f"checked {len(queue['records'])} queue items, removed {len(removed)}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
