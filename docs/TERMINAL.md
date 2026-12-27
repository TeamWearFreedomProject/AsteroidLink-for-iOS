# RC2 terminal — W100 / dory

Requires managed native r8, RC2 IPA, /dev/ptmx and ceres uid/gid 1000. The service checks these IDs, opens a PTY, closes inherited descriptors and launches /bin/sh as ceres with no supplementary groups and no_new_privs. No root shell is offered. TERM=dumb with a line-oriented transcript: ANSI full-screen applications (htop, editors) are not supported.

After updating both client and native service, locally opt in over USB:
    sh /tmp/AsteroidLink-W100-native-v1.0-rc2/install-auto.sh --enable-terminal

The root-owned 0600 terminal-enabled flag under /opt/asteroidlink-auto is checked at runtime. No restart needed to toggle. In the app, reconnect, open Terminal, tap Connect and run id; expected uid=1000(ceres), gid=1000(ceres), no root groups. Test pwd, uname -a, echo, sleep 30 followed by Ctrl+C. Switch tabs to close. Stop/reconnect, turn off Bluetooth, force-quit and confirm a stale shell closes within ~20 seconds. The root service logs lifecycle only; the display is bounded to 64 KiB; no command content in diagnostic logs.

Local disable:
    sh /tmp/AsteroidLink-W100-native-v1.0-rc2/install-auto.sh --disable-terminal

GATT UUID ...0006 is encrypted read/write only; the BlueZ D-Bus unique owner and exact enrolled device path are required. Nonzero offsets are refused. Write message first byte: 0 close, 1 open, 2 terminal input. Read first byte: 0 off, 1 active, 2 disabled, 3 failed; remainder bounded PTY data. Read lease 20 seconds. One session. No output notifications or inbound network listener. Command execution is limited to the permissions of ceres and is not a sandbox; child process group cleanup is best effort. Do not enroll untrusted phones or expose root access.

No change to the NetBridge allowlist or routes.
