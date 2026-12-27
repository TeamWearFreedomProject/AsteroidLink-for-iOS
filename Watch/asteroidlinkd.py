#!/usr/bin/env python3
"""AsteroidLink NetBridge v1: experimental BlueZ GATT server + local SOCKS5.

REQUIRES: python3, dbus-python, PyGObject/GLib, BlueZ GattManager1.
DOES NOT modify the default route. Start it manually for testing.
Use only with a trusted, paired phone. Not a general-purpose secure proxy.
"""
import argparse
import socket
import struct
import threading
import time
from collections import deque

SERVICE_UUID = "6DAF51E0-BE17-4A9F-A02D-117718290001"
NOTIFY_UUID  = "6DAF51E0-BE17-4A9F-A02D-117718290002"
WRITE_UUID   = "6DAF51E0-BE17-4A9F-A02D-117718290003"

GATT_SERVICE = "org.bluez.GattService1"
GATT_CHAR = "org.bluez.GattCharacteristic1"
GATT_MANAGER = "org.bluez.GattManager1"
PROPERTIES = "org.freedesktop.DBus.Properties"
OBJECT_MANAGER = "org.freedesktop.DBus.ObjectManager"

OPEN, OPEN_OK, DATA, CLOSE, OPEN_FAIL, PING, PONG = range(1, 8)


def frame(kind, sid, payload=b""):
    if len(payload) > 512:
        raise ValueError("frame payload too large")
    return struct.pack("!HBH", len(payload) + 3, kind, sid) + payload


class FrameDecoder:
    def __init__(self):
        self.buffer = bytearray()

    def feed(self, chunk):
        if len(self.buffer) + len(chunk) > 32768:
            self.buffer.clear()
            return []
        self.buffer.extend(chunk)
        result = []
        while len(self.buffer) >= 2:
            size = struct.unpack_from("!H", self.buffer)[0]
            if not 3 <= size <= 515:
                self.buffer.clear()
                break
            if len(self.buffer) < 2 + size:
                break
            segment = bytes(self.buffer[2:2 + size])
            del self.buffer[:2 + size]
            kind, sid = struct.unpack_from("!BH", segment)
            result.append((kind, sid, segment[3:]))
        return result


def read_exact(sock, n):
    data = bytearray()
    while len(data) < n:
        chunk = sock.recv(n - len(data))
        if not chunk:
            raise EOFError("socket closed")
        data.extend(chunk)
    return bytes(data)


class Session:
    def __init__(self, sock):
        self.sock = sock
        self.ready = threading.Event()
        self.approved = False


class NetBridge:
    def __init__(self):
        self.sessions = {}
        self.lock = threading.Lock()
        self.next_sid = 1
        self.tx = deque()
        self.decoder = FrameDecoder()
        self.notify_char = None

    def enqueue(self, packet):
        """Called on GLib main context by GLib.idle_add."""
        if sum(map(len, self.tx)) + len(packet) > 32768:
            print("BLE queue limit exceeded: dropping packet")
            return False
        self.tx.extend(packet[i:i + 20] for i in range(0, len(packet), 20))
        return False

    def send(self, kind, sid, payload=b""):
        from gi.repository import GLib
        GLib.idle_add(self.enqueue, frame(kind, sid, payload))

    def flush(self):
        # Always runs in the GLib event loop, never from a socket worker.
        if self.notify_char and self.notify_char.notifying and self.tx:
            self.notify_char.notify(self.tx.popleft())
        return True

    def receive_gatt_chunk(self, chunk):
        for kind, sid, payload in self.decoder.feed(chunk):
            if kind == PING:
                self.send(PONG, sid)
                continue
            with self.lock:
                session = self.sessions.get(sid)
            if not session:
                continue
            if kind in (OPEN_OK, OPEN_FAIL):
                session.approved = kind == OPEN_OK
                session.ready.set()
            elif kind == DATA:
                try:
                    session.sock.sendall(payload)
                except OSError:
                    self.finish(sid)
            elif kind == CLOSE:
                self.finish(sid)

    def finish(self, sid):
        with self.lock:
            session = self.sessions.pop(sid, None)
        if session:
            try:
                session.sock.shutdown(socket.SHUT_RDWR)
            except OSError:
                pass
            session.sock.close()
            session.ready.set()

    def accept_socks(self, sock):
        sid = None
        sock.settimeout(20)
        try:
            header = read_exact(sock, 2)
            if header[0] != 5:
                return
            methods = read_exact(sock, header[1])
            if 0 not in methods:
                sock.sendall(b"\x05\xff")
                return
            sock.sendall(b"\x05\x00")
            version, command, reserved, atyp = read_exact(sock, 4)
            if version != 5 or command != 1 or reserved != 0:
                sock.sendall(b"\x05\x07\x00\x01" + b"\x00" * 6)
                return
            if atyp == 3:
                host = read_exact(sock, read_exact(sock, 1)[0]).decode("ascii")
            elif atyp == 1:
                host = socket.inet_ntoa(read_exact(sock, 4))
            else:
                sock.sendall(b"\x05\x08\x00\x01" + b"\x00" * 6)
                return
            port = struct.unpack("!H", read_exact(sock, 2))[0]
            if port not in (80, 443) or len(host.encode()) > 250:
                sock.sendall(b"\x05\x02\x00\x01" + b"\x00" * 6)
                return

            session = Session(sock)
            with self.lock:
                for _ in range(65535):
                    sid = self.next_sid
                    self.next_sid = (sid % 65535) + 1
                    if sid not in self.sessions:
                        self.sessions[sid] = session
                        break
                else:
                    raise RuntimeError("no stream IDs available")
            self.send(OPEN, sid, struct.pack("!H", port) + host.encode("ascii"))
            if not session.ready.wait(20) or not session.approved:
                sock.sendall(b"\x05\x05\x00\x01" + b"\x00" * 6)
                return
            sock.sendall(b"\x05\x00\x00\x01" + b"\x00" * 6)
            sock.settimeout(120)
            while True:
                incoming = sock.recv(384)
                if not incoming:
                    break
                self.send(DATA, sid, incoming)
        except (EOFError, OSError, UnicodeError, RuntimeError) as exc:
            print("SOCKS session ended:", exc)
        finally:
            if sid is not None:
                self.send(CLOSE, sid)
                self.finish(sid)
            else:
                sock.close()

    def socks_server(self, port):
        with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as listener:
            listener.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
            listener.bind(("127.0.0.1", port))
            listener.listen(4)
            print("SOCKS5 listening on 127.0.0.1:%d (TCP 80/443 only)" % port)
            while True:
                client, _ = listener.accept()
                threading.Thread(target=self.accept_socks, args=(client,), daemon=True).start()


def run(adapter, port):
    try:
        import dbus
        import dbus.service
        from dbus.mainloop.glib import DBusGMainLoop
        from gi.repository import GLib
    except ImportError as exc:
        raise SystemExit("Missing watch dependency: %s. Check python3/dbus/gi." % exc)

    DBusGMainLoop(set_as_default=True)
    bus = dbus.SystemBus()
    engine = NetBridge()

    class GattObject(dbus.service.Object):
        def __init__(self, path):
            super().__init__(bus, path)
            self.path = path

        @dbus.service.method(PROPERTIES, in_signature="s", out_signature="a{sv}")
        def GetAll(self, interface):
            return self.properties(interface)

    class Application(dbus.service.Object):
        def __init__(self):
            super().__init__(bus, "/org/asteroidlink")
            self.path = "/org/asteroidlink"

        @dbus.service.method(OBJECT_MANAGER, out_signature="a{oa{sa{sv}}}")
        def GetManagedObjects(self):
            return {
                service.path: {GATT_SERVICE: service.properties(GATT_SERVICE)},
                notifier.path: {GATT_CHAR: notifier.properties(GATT_CHAR)},
                writer.path: {GATT_CHAR: writer.properties(GATT_CHAR)}
            }

    class Service(GattObject):
        def properties(self, interface):
            if interface != GATT_SERVICE:
                raise ValueError("Unknown interface")
            return {
                "UUID": dbus.String(SERVICE_UUID),
                "Primary": dbus.Boolean(True),
                "Characteristics": dbus.Array([notifier.path, writer.path], signature="o")
            }

    class Characteristic(GattObject):
        def __init__(self, path, uuid, flags):
            super().__init__(path)
            self.uuid, self.flags = uuid, flags
            self.notifying = False

        def properties(self, interface):
            if interface != GATT_CHAR:
                raise ValueError("Unknown interface")
            return {
                "UUID": dbus.String(self.uuid),
                "Service": dbus.ObjectPath(service.path),
                "Flags": dbus.Array(self.flags, signature="s"),
                "Notifying": dbus.Boolean(self.notifying)
            }

        @dbus.service.signal(PROPERTIES, signature="sa{sv}as")
        def PropertiesChanged(self, interface, changed, invalidated):
            pass

    class Notifier(Characteristic):
        @dbus.service.method(GATT_CHAR, in_signature="", out_signature="")
        def StartNotify(self):
            self.notifying = True
            self.PropertiesChanged(GATT_CHAR, {"Notifying": dbus.Boolean(True)}, [])

        @dbus.service.method(GATT_CHAR, in_signature="", out_signature="")
        def StopNotify(self):
            self.notifying = False
            self.PropertiesChanged(GATT_CHAR, {"Notifying": dbus.Boolean(False)}, [])

        def notify(self, bytes_out):
            value = dbus.Array([dbus.Byte(c) for c in bytes_out], signature="y")
            self.PropertiesChanged(GATT_CHAR, {"Value": value}, [])

    class Writer(Characteristic):
        @dbus.service.method(GATT_CHAR, in_signature="aya{sv}", out_signature="")
        def WriteValue(self, value, options):
            engine.receive_gatt_chunk(bytes(value))

    service = Service("/org/asteroidlink/service0")
    notifier = Notifier("/org/asteroidlink/service0/char0", NOTIFY_UUID, ["notify"])
    writer = Writer("/org/asteroidlink/service0/char1", WRITE_UUID, ["write"])
    app = Application()
    engine.notify_char = notifier

    adapter_path = "/org/bluez/" + adapter
    adapter_proxy = bus.get_object("org.bluez", adapter_path)
    manager = dbus.Interface(adapter_proxy, GATT_MANAGER)

    manager.RegisterApplication(
        app.path, {},
        reply_handler=lambda: print("NetBridge BLE GATT server registered on", adapter),
        error_handler=lambda error: print("GATT registration FAILED:", error)
    )
    GLib.timeout_add(15, engine.flush)
    threading.Thread(target=engine.socks_server, args=(port,), daemon=True).start()
    print("Local proxy needs iPhone AsteroidLink NetBridge ON; only trusted devices.")
    GLib.MainLoop().run()


def main():
    parser = argparse.ArgumentParser(description="AsteroidLink watch NetBridge test daemon")
    parser.add_argument("--adapter", default="hci0")
    parser.add_argument("--port", default=1080, type=int)
    args = parser.parse_args()
    run(args.adapter, args.port)


if __name__ == "__main__":
    main()
