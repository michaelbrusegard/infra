import json
import re
import subprocess
import sys
import uuid
from datetime import UTC, date, datetime, timedelta
from pathlib import Path
from zoneinfo import ZoneInfo

import recurring_ical_events
from icalendar import Alarm, Calendar, Todo, vText

ROOT = Path(sys.argv[1]).expanduser()
CONTACTS = Path(sys.argv[2]).expanduser()
with open("/etc/localtime", "rb") as zone:
    LOCAL = ZoneInfo.from_file(zone)


def collections():
    return sorted(p for p in ROOT.glob("*/*") if p.is_dir())


def display_name(collection):
    name = collection / "displayname"
    return name.read_text().strip() if name.exists() else collection.name


def calendars(collection):
    for item in sorted(collection.glob("*.ics")):
        try:
            yield item, Calendar.from_ical(item.read_bytes())
        except ValueError:
            continue


def moment(value):
    if isinstance(value, datetime):
        if value.tzinfo is None:
            value = value.replace(tzinfo=LOCAL)
        return value.astimezone(LOCAL)
    return datetime(value.year, value.month, value.day, tzinfo=LOCAL)


def events(start, end):
    found = []
    for collection in collections():
        name = display_name(collection)
        for _, calendar in calendars(collection):
            for event in recurring_ical_events.of(calendar).between(start, end):
                begin = event.get("DTSTART")
                if begin is None:
                    continue
                finish = event.get("DTEND")
                all_day = not isinstance(begin.dt, datetime)
                found.append(
                    {
                        "title": str(event.get("SUMMARY", "")),
                        "calendar": name,
                        "allDay": all_day,
                        "start": moment(begin.dt).isoformat(),
                        "end": moment(finish.dt if finish else begin.dt).isoformat(),
                    }
                )
    found += birthdays(start, end)
    return sorted(found, key=lambda e: (e["start"], not e["allDay"]))


def contact_birthdays():
    for card in sorted(CONTACTS.glob("*/*/*.vcf")):
        text = re.sub(r"\r?\n[ \t]", "", card.read_text(errors="replace"))
        name = re.search(r"^FN[^:]*:(.+)$", text, re.MULTILINE)
        born = re.search(r"^BDAY([^:]*):(.+)$", text, re.MULTILINE)
        if not name or not born:
            continue
        parts = re.fullmatch(r"(\d{4}|--)-?(\d{2})-?(\d{2})", born.group(2).strip())
        if not parts:
            continue
        year = (
            None if parts[1] == "--" or "OMIT-YEAR" in born.group(1) else int(parts[1])
        )
        yield name.group(1).strip(), year, int(parts[2]), int(parts[3])


def birthdays(start, end):
    found = []
    for name, year, month, day in contact_birthdays():
        for this in range(start.year, end.year + 1):
            if month == 2 and day == 29:
                day_this = (
                    29 if this % 4 == 0 and (this % 100 or this % 400 == 0) else 28
                )
            else:
                day_this = day
            begin = datetime(this, month, day_this, tzinfo=LOCAL)
            if not start - timedelta(days=1) < begin < end:
                continue
            found.append(
                {
                    "title": f"{name} turns {this - year}"
                    if year
                    else f"{name}'s birthday",
                    "calendar": "Birthdays",
                    "allDay": True,
                    "start": begin.isoformat(),
                    "end": (begin + timedelta(days=1)).isoformat(),
                }
            )
    return found


def tasks():
    found = []
    for collection in collections():
        for path, calendar in calendars(collection):
            for todo in calendar.walk("VTODO"):
                if str(todo.get("STATUS", "")).upper() in ("COMPLETED", "CANCELLED"):
                    continue
                due = todo.get("DUE")
                if due is None:
                    continue
                found.append(
                    {
                        "uid": str(todo.get("UID", path.stem)),
                        "title": str(todo.get("SUMMARY", "")),
                        "due": moment(due.dt).isoformat(),
                    }
                )
    return sorted(found, key=lambda t: t["due"])


def task_collection():
    for collection in collections():
        if collection.name == "default":
            return collection
    sys.exit("the Personal calendar has not synced yet")


def parse_when(text):
    text = text.strip()
    relative = re.fullmatch(
        r"(?:in\s+)?(\d+)\s*(m|min|mins|minutes?|h|hours?)", text, re.IGNORECASE
    )
    if relative:
        amount, unit = relative.groups()
        text = (
            f"now + {amount} {'hours' if unit.lower().startswith('h') else 'minutes'}"
        )
    result = subprocess.run(
        ["date", "-d", text, "+%s"], capture_output=True, text=True, check=False
    )
    if result.returncode != 0:
        sys.exit(f"could not read the time: {text}")
    when = datetime.fromtimestamp(int(result.stdout), tz=LOCAL)
    if when < datetime.now(tz=LOCAL) and re.fullmatch(r"\d{1,2}(:\d{2})?", text):
        when += timedelta(days=1)
    return when


def remind(when_text, title):
    when = parse_when(when_text)
    todo = Todo()
    uid = str(uuid.uuid4())
    todo.add("UID", uid)
    todo.add("DTSTAMP", datetime.now(tz=UTC))
    todo.add("CREATED", datetime.now(tz=UTC))
    todo.add("SUMMARY", title)
    todo.add("DUE", when.astimezone(UTC))
    todo.add("STATUS", "NEEDS-ACTION")
    alarm = Alarm()
    alarm.add("ACTION", "DISPLAY")
    alarm.add("DESCRIPTION", vText(title))
    alarm.add("TRIGGER", timedelta(0), parameters={"RELATED": "END"})
    todo.add_component(alarm)
    calendar = Calendar()
    calendar.add("VERSION", "2.0")
    calendar.add("PRODID", "-//desktop-shell//agenda//EN")
    calendar.add_component(todo)
    (task_collection() / f"{uid}.ics").write_bytes(calendar.to_ical())
    print(when.strftime("%a %d %b %H:%M"))


def complete(uid):
    for collection in collections():
        for path, calendar in calendars(collection):
            for todo in calendar.walk("VTODO"):
                if str(todo.get("UID", path.stem)) != uid:
                    continue
                for key in ("STATUS", "COMPLETED", "PERCENT-COMPLETE", "LAST-MODIFIED"):
                    todo.pop(key, None)
                now = datetime.now(tz=UTC)
                todo.add("STATUS", "COMPLETED")
                todo.add("COMPLETED", now)
                todo.add("PERCENT-COMPLETE", 100)
                todo.add("LAST-MODIFIED", now)
                path.write_bytes(calendar.to_ical())
                return
    sys.exit(f"no task {uid}")


def main():
    command = sys.argv[3] if len(sys.argv) > 3 else ""
    args = sys.argv[4:]
    if command == "upcoming":
        now = datetime.now(tz=LOCAL)
        print(
            json.dumps(
                {"events": events(now, now + timedelta(days=1)), "tasks": tasks()}
            )
        )
    elif command == "events":
        start = moment(date.fromisoformat(args[0]))
        end = moment(date.fromisoformat(args[1]))
        print(json.dumps(events(start, end)))
    elif command == "remind" and len(args) >= 2:
        remind(args[0], " ".join(args[1:]))
    elif command == "done" and args:
        complete(args[0])
    else:
        sys.exit(
            "usage: agenda CALENDARS CONTACTS upcoming | events FROM TO | remind WHEN TEXT | done UID"
        )


main()
