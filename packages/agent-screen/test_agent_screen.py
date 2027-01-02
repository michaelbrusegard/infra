import os
import socket
import struct
import sys
import tempfile
import threading
import unittest
from pathlib import Path
from types import SimpleNamespace
from unittest import mock

import agent_screen


class KeyTests(unittest.TestCase):
    def test_modifiers_are_held_around_the_key(self):
        self.assertEqual(
            agent_screen.key_arguments("ctrl+shift+l Return"),
            [
                "-M",
                "ctrl",
                "-M",
                "shift",
                "-k",
                "l",
                "-m",
                "shift",
                "-m",
                "ctrl",
                "-k",
                "Return",
            ],
        )

    def test_plus_can_be_the_key(self):
        self.assertEqual(
            agent_screen.key_arguments("ctrl++"),
            ["-M", "ctrl", "-k", "+", "-m", "ctrl"],
        )

    def test_unknown_modifier_is_refused(self):
        with self.assertRaisesRegex(ValueError, "hyper"):
            agent_screen.key_arguments("hyper+l")


class WindowTests(unittest.TestCase):
    def test_lists_tiled_floating_and_x11_windows_but_no_containers(self):
        rect = {"x": 0, "y": 0, "width": 10, "height": 20}
        tree = {
            "type": "root",
            "nodes": [
                {"type": "con", "rect": rect, "name": None},
                {
                    "type": "con",
                    "pid": 1,
                    "rect": rect,
                    "app_id": "foot",
                    "name": "shell",
                    "focused": True,
                },
            ],
            "floating_nodes": [
                {
                    "type": "floating_con",
                    "pid": 2,
                    "rect": rect,
                    "app_id": None,
                    "window_properties": {"class": "XTerm"},
                    "name": "old",
                },
                {"type": "floating_con", "pid": 3, "rect": rect, "name": "cube"},
            ],
        }
        self.assertEqual(
            agent_screen.windows_in(tree),
            [
                "XTerm: 'old' at 0,0 size 10x20",
                "foot: 'shell' at 0,0 size 10x20 (focused)",
                "unnamed app: 'cube' at 0,0 size 10x20",
            ],
        )


class MouseTests(unittest.TestCase):
    def test_sends_positions_and_notices_a_closed_screen(self):
        with (
            tempfile.TemporaryDirectory() as directory,
            socket.socket(socket.AF_UNIX) as listener,
        ):
            path = Path(directory) / "vnc"
            listener.bind(str(path))
            listener.listen()
            received = []

            def answer():
                connection, _ = listener.accept()
                with connection:
                    connection.sendall(b"RFB 003.008\n")
                    connection.recv(12)
                    connection.sendall(b"\x01\x01")
                    connection.recv(1)
                    connection.sendall(bytes(4))
                    connection.recv(1)
                    connection.sendall(bytes(20) + struct.pack(">I", 2) + b"hi")
                    received.append(connection.recv(6))

            server = threading.Thread(target=answer)
            server.start()
            mouse = agent_screen.Mouse(path)
            self.assertTrue(mouse.is_open())
            with self.assertRaisesRegex(ValueError, "outside"):
                mouse.point(agent_screen.WIDTH, 0)
            mouse.point(300, 200, 1)
            server.join()
            self.assertEqual(received, [struct.pack(">BBHH", 5, 1, 300, 200)])
            self.assertFalse(mouse.is_open())
            mouse.close()


class ScreenTests(unittest.TestCase):
    def test_a_session_always_gets_the_same_screen(self):
        first = agent_screen.Screen("thread-1")
        self.assertEqual(first.unit, agent_screen.Screen("thread-1").unit)
        self.assertNotEqual(first.unit, agent_screen.Screen("thread-2").unit)

    def test_a_named_session_wins_over_the_one_that_started_the_server(self):
        def call(**meta):
            request = SimpleNamespace(meta=SimpleNamespace(model_extra=meta))
            return SimpleNamespace(request_context=request)

        with mock.patch.dict(os.environ, {"CLAUDE_CODE_SESSION_ID": "claude"}):
            screens = agent_screen.Screens()
        for meta, session in (
            ({}, "claude"),
            ({"threadId": "codex"}, "codex"),
            ({"ai.opencode/sessionID": "opencode"}, "opencode"),
        ):
            with self.subTest(session):
                expected = agent_screen.Screen(session).unit
                self.assertEqual(screens.of(call(**meta)).unit, expected)


class ServerTests(unittest.IsolatedAsyncioTestCase):
    async def test_lists_its_tools_without_starting_a_screen(self):
        from mcp import ClientSession, StdioServerParameters
        from mcp.client.stdio import stdio_client

        server = StdioServerParameters(
            command=sys.executable,
            args=[str(Path(agent_screen.__file__))],
            env={"PATH": os.environ["PATH"]},
        )
        async with (
            stdio_client(server) as streams,
            ClientSession(*streams) as session,
        ):
            await session.initialize()
            tools = {tool.name: tool for tool in (await session.list_tools()).tools}
            self.assertEqual(
                set(tools),
                {
                    "click",
                    "drag",
                    "key",
                    "launch",
                    "move",
                    "screen_info",
                    "screenshot",
                    "scroll",
                    "type_text",
                    "watch",
                    "windows",
                },
            )
            self.assertNotIn("ctx", tools["click"].inputSchema["properties"])


if __name__ == "__main__":
    unittest.main()
