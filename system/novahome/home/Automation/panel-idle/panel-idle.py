#!/usr/bin/env python3
"""Turn the laptop panel backlight off after 5 idle minutes on the console.

Idle = no event from a real (non-virtual) keyboard/mouse/touchpad.
Never blanks while a local console session (tty/seat0 login) exists.
Any input turns the panel back on. Runs as root (panel-idle.service).
"""
import glob, json, os, select, subprocess, time

BL = "/sys/class/backlight/intel_backlight/bl_power"
IDLE_SECS = 300
RESCAN_SECS = 30  # pick up hotplugged devices and logins/logouts


def set_panel(on):
    with open(BL, "w") as f:
        f.write("0" if on else "4")


def real_input_devices():
    # Skip virtual devices (ydotoold, Sunshine) so remote tools don't wake the panel.
    return [f"/dev/input/{os.path.basename(p)}"
            for p in glob.glob("/sys/class/input/event*")
            if "/virtual/" not in os.path.realpath(p)]


def local_login(sessions):
    return any((s.get("tty") or "").startswith("tty") or s.get("seat") == "seat0"
               for s in sessions)


def sessions():
    out = subprocess.run(["loginctl", "list-sessions", "--json=short"],
                         capture_output=True, text=True, check=True).stdout
    return json.loads(out)


def main():
    set_panel(True)
    panel_on, last_input, fds = True, time.monotonic(), {}
    while True:
        for path in real_input_devices():
            if path not in fds:
                try:
                    fds[path] = os.open(path, os.O_RDONLY | os.O_NONBLOCK)
                except OSError:
                    pass
        ready, _, _ = select.select(list(fds.values()), [], [], RESCAN_SECS)
        for fd in ready:
            try:
                os.read(fd, 4096)
            except OSError:  # unplugged device
                os.close(fd)
                fds = {p: f for p, f in fds.items() if f != fd}
        now = time.monotonic()
        if ready:
            last_input = now
        want_on = bool(ready) or now - last_input < IDLE_SECS or local_login(sessions())
        if want_on != panel_on:
            set_panel(want_on)
            panel_on = want_on
            print("panel", "on" if want_on else "off", flush=True)


if __name__ == "__main__":
    assert local_login([{"tty": "tty1", "seat": "seat0"}])
    assert not local_login([{"tty": "pts/0", "seat": None}, {"tty": None, "seat": None}])
    main()
