"""Answers BlueZ's pairing questions through the desktop shell.

Writes one JSON object per line: a request to show, or an empty object once it
is over. Reads one line per answer, "yes" or "no".
"""

import asyncio
import json
import secrets
import sys

from dbus_fast import BusType, DBusError, Message, MessageType
from dbus_fast.aio import MessageBus
from dbus_fast.annotations import DBusObjectPath, DBusStr, DBusUInt16, DBusUInt32
from dbus_fast.service import ServiceInterface, method

AGENT_PATH = "/desktop_shell/agent"
REJECTED = "org.bluez.Error.Rejected"
CANCELED = "org.bluez.Error.Canceled"


async def call(bus, path, interface, member, signature="", body=()):
    destination = (
        "org.freedesktop.DBus" if path == "/org/freedesktop/DBus" else "org.bluez"
    )
    reply = await bus.call(
        Message(
            destination=destination,
            path=path,
            interface=interface,
            member=member,
            signature=signature,
            body=list(body),
        )
    )
    if reply.message_type is MessageType.ERROR:
        raise DBusError(reply.error_name, str(reply.body))
    return reply.body


class Agent(ServiceInterface):
    def __init__(self, bus):
        super().__init__("org.bluez.Agent1")
        self.bus = bus
        self.device = None
        self.shown = None
        self.answer = None

    async def device_property(self, device, name):
        try:
            body = await call(
                self.bus,
                device,
                "org.freedesktop.DBus.Properties",
                "Get",
                "ss",
                ["org.bluez.Device1", name],
            )
        except DBusError:
            return ""
        return body[0].value

    async def show(self, device, kind, code=""):
        name = await self.device_property(device, "Alias")
        self.device = device
        self.emit({"kind": kind, "device": name or "A device", "code": code})

    def emit(self, request):
        if request != self.shown:
            self.shown = request
            print(json.dumps(request), flush=True)

    def finish(self):
        self.device = None
        self.emit({})

    async def ask(self, device, kind, code=""):
        self.answer = asyncio.get_running_loop().create_future()
        await self.show(device, kind, code)
        try:
            accepted = await self.answer
        finally:
            self.answer = None
            self.finish()
        if not accepted:
            raise DBusError(REJECTED, "Refused")

    async def reply(self, accepted):
        if self.answer and not self.answer.done():
            self.answer.set_result(accepted)
        elif self.device and not accepted:
            device = self.device
            self.finish()
            try:
                await call(self.bus, device, "org.bluez.Device1", "CancelPairing")
            except DBusError as error:
                print(error, file=sys.stderr)

    def device_changed(self, device, changed):
        if device != self.device or self.answer:
            return
        paired = changed.get("Paired")
        connected = changed.get("Connected")
        if (paired and paired.value) or (connected and not connected.value):
            self.finish()

    @method("Release")
    def release(self):
        self.finish()

    @method("Cancel")
    def cancel(self):
        if self.answer and not self.answer.done():
            self.answer.set_exception(DBusError(CANCELED, "Canceled"))
        self.finish()

    @method("RequestPinCode")
    async def request_pin_code(self, device: DBusObjectPath) -> DBusStr:
        if await self.device_property(device, "Icon") != "input-keyboard":
            return "0000"
        code = f"{secrets.randbelow(10**6):06}"
        await self.show(device, "type", code)
        return code

    @method("DisplayPinCode")
    async def display_pin_code(self, device: DBusObjectPath, code: DBusStr):
        await self.show(device, "type", code)

    @method("DisplayPasskey")
    async def display_passkey(
        self, device: DBusObjectPath, passkey: DBusUInt32, entered: DBusUInt16
    ):
        await self.show(device, "type", f"{passkey:06}")

    @method("RequestConfirmation")
    async def request_confirmation(self, device: DBusObjectPath, passkey: DBusUInt32):
        await self.ask(device, "compare", f"{passkey:06}")

    @method("RequestAuthorization")
    async def request_authorization(self, device: DBusObjectPath):
        await self.ask(device, "allow")

    @method("RequestPasskey")
    def request_passkey(self, device: DBusObjectPath) -> DBusUInt32:
        raise DBusError(REJECTED, "Codes are shown here, not typed")

    @method("AuthorizeService")
    def authorize_service(self, device: DBusObjectPath, uuid: DBusStr):
        pass


async def main():
    bus = await MessageBus(bus_type=BusType.SYSTEM).connect()
    agent = Agent(bus)
    bus.export(AGENT_PATH, agent)
    bluez_gone = asyncio.Event()

    def on_signal(message):
        if message.message_type is not MessageType.SIGNAL:
            return
        if (
            message.member == "PropertiesChanged"
            and message.body[0] == "org.bluez.Device1"
        ):
            agent.device_changed(message.path, message.body[1])
        elif message.member == "NameOwnerChanged" and message.body[0] == "org.bluez":
            bluez_gone.set()

    bus.add_message_handler(on_signal)
    for rule in (
        "type='signal',sender='org.bluez',interface='org.freedesktop.DBus.Properties',arg0='org.bluez.Device1'",
        "type='signal',sender='org.freedesktop.DBus',member='NameOwnerChanged',arg0='org.bluez'",
    ):
        await call(
            bus,
            "/org/freedesktop/DBus",
            "org.freedesktop.DBus",
            "AddMatch",
            "s",
            [rule],
        )
    await call(
        bus,
        "/org/bluez",
        "org.bluez.AgentManager1",
        "RegisterAgent",
        "os",
        [AGENT_PATH, "DisplayYesNo"],
    )
    await call(
        bus,
        "/org/bluez",
        "org.bluez.AgentManager1",
        "RequestDefaultAgent",
        "o",
        [AGENT_PATH],
    )

    answers = asyncio.StreamReader()
    await asyncio.get_running_loop().connect_read_pipe(
        lambda: asyncio.StreamReaderProtocol(answers), sys.stdin
    )

    async def read_answers():
        while line := await answers.readline():
            await agent.reply(line.strip() == b"yes")

    await asyncio.wait(
        [asyncio.create_task(read_answers()), asyncio.create_task(bluez_gone.wait())],
        return_when=asyncio.FIRST_COMPLETED,
    )


asyncio.run(main())
