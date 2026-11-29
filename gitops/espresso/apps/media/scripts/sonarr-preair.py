#!/usr/bin/env python3
"""Reject Sonarr grabs of episodes that have not aired yet.

Sonarr has no equivalent of Radarr's minimum availability: it grabs any
release whose title parses as a monitored missing episode, so a mislabelled
or fake release published a week early gets downloaded. This job removes
and blocklists queued or pending releases for episodes that air more than
MARGIN from now. The margin absorbs wrong air times in the metadata and
broadcasts that precede the streaming release.

This is best-effort cleanup, not a grab-time check. The torrent delay
profile holds a release pending for two hours after it was published, so a
fake that Sonarr first sees later than that goes straight to the client and
can be imported before the next run.

Sonarr removes a pending release together with every pending release of the
same series that parsed to the same season and episode numbers, which for
absolute-numbered anime can include releases of episodes that have aired,
among them fallback releases Sonarr hides from the queue. A pending release
is therefore left alone while its series has a queue item or a monitored
episode without a file that airs within MARGIN; once grabbed, it is removed
as a download.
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


def early(aired: str | None, now: datetime) -> datetime | None:
    if not aired:
        return None
    airs = datetime.fromisoformat(aired)
    return airs if airs - now > MARGIN else None


def due(series_id: int, now: datetime) -> bool:
    episodes = request("GET", "episode", {"seriesId": series_id})
    return any(
        e["monitored"]
        and not e["hasFile"]
        and e.get("airDateUtc")
        and early(e["airDateUtc"], now) is None
        for e in episodes
    )


def main() -> int:
    now = datetime.now(UTC)
    queue = request(
        "GET",
        "queue",
        {"pageSize": 1000, "includeEpisode": "true", "includeSeries": "true"},
    )
    records = queue["records"]
    airs = {
        r["id"]: early((r.get("episode") or {}).get("airDateUtc"), now) for r in records
    }
    guarded = {r["seriesId"]: True for r in records if airs[r["id"]] is None}
    removed = set()
    count = 0
    for record in records:
        if airs[record["id"]] is None:
            continue
        download = record.get("downloadId")
        if download in removed:
            continue
        series_id = record["seriesId"]
        if not download:
            if series_id not in guarded:
                guarded[series_id] = due(series_id, now)
            if guarded[series_id]:
                print(
                    f"skipped pending {record['title']}: series has episodes due or queued"
                )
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
            continue
        if download:
            removed.add(download)
        count += 1
        series = (record.get("series") or {}).get("title", record.get("seriesId"))
        episode = record["episode"]
        print(
            f"removed {record['title']} ({record['status']}): {series} "
            f"S{episode['seasonNumber']:02d}E{episode['episodeNumber']:02d} "
            f"airs {airs[record['id']].isoformat()}"
        )
    print(f"checked {len(records)} queue items, removed {count}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
