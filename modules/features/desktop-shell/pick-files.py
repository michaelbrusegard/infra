"""Asks which files to send, in the desktop's own Open dialog.

Prints {"paths": [...]}, or nothing when the dialog is cancelled.
"""

import asyncio
import json
from urllib.parse import unquote, urlsplit

from dbus_fast import BusType, Message, MessageType, Variant
from dbus_fast.aio import MessageBus

PORTAL = "org.freedesktop.portal.Desktop"
REQUEST = "org.freedesktop.portal.Request"


async def call(bus, message):
    reply = await bus.call(message)
    if reply.message_type is MessageType.ERROR:
        raise SystemExit(f"{reply.error_name}: {reply.body}")
    return reply.body


async def main():
    bus = await MessageBus(bus_type=BusType.SESSION).connect()
    token = "desktop_shell_share"
    sender = bus.unique_name[1:].replace(".", "_")
    path = f"/org/freedesktop/portal/desktop/request/{sender}/{token}"
    answer = asyncio.get_running_loop().create_future()

    def heard(message):
        if message.path == path and message.member == "Response" and not answer.done():
            answer.set_result(message.body)

    bus.add_message_handler(heard)
    await call(
        bus,
        Message(
            destination="org.freedesktop.DBus",
            path="/org/freedesktop/DBus",
            interface="org.freedesktop.DBus",
            member="AddMatch",
            signature="s",
            body=[f"type='signal',interface='{REQUEST}',path='{path}'"],
        ),
    )
    await call(
        bus,
        Message(
            destination=PORTAL,
            path="/org/freedesktop/portal/desktop",
            interface="org.freedesktop.portal.FileChooser",
            member="OpenFile",
            signature="ssa{sv}",
            body=[
                "",
                "Send to a nearby device",
                {
                    "handle_token": Variant("s", token),
                    "accept_label": Variant("s", "Send"),
                    "multiple": Variant("b", True),
                },
            ],
        ),
    )
    code, results = await answer
    if code == 0:
        uris = results["uris"].value
        print(json.dumps({"paths": [unquote(urlsplit(uri).path) for uri in uris]}))


asyncio.run(main())
