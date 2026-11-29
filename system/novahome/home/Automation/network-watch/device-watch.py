#!/usr/bin/env python3
"""device-watch core: decide which Wi-Fi clients are strangers and alert via Gotify.

Reads the client table (router-clients.sh output: MAC BAND RATE RSSI IP, tab
separated) from stdin. Identity is the fixed IP in devices.txt, with MAC
allowlisting as a second trust path. See NOTES.md.

Env overrides (testing): STATE_DIR, SELF_MAC, DRY_RUN=1, DRY_RUN_STATE=1, NOW.
"""
import json
import os
import socket
import subprocess
import sys
import time
import urllib.request
from concurrent.futures import ThreadPoolExecutor

DIR = os.path.dirname(os.path.abspath(__file__))
STATE_DIR = os.environ.get("STATE_DIR", DIR)
DRY = os.environ.get("DRY_RUN") == "1"
DRY_STATE = os.environ.get("DRY_RUN_STATE") == "1"
NOW = int(os.environ.get("NOW", time.time()))

STATE_FILE = os.path.join(STATE_DIR, "state.json")
PRESENT_FILE = os.path.join(STATE_DIR, "present-unknown.txt")
LOG_FILE = os.path.join(STATE_DIR, "device-watch.log")
OUI = "/usr/share/hwdata/oui.txt"

POOL = (33, 254)            # router DHCP pool, last octet
ABSENT_POLLS = 3            # polls a stranger may vanish before it counts as gone (~15 min)
UNRESOLVED_POLLS = 2        # polls an IP-less client must persist before alerting (~10 min)
COOLDOWN = 24 * 3600        # no repeat alert for the same MAC inside this window
GHOST_RATE, GHOST_RSSI = 6, -88
PORTS = [22, 80, 443, 445, 5555, 8008, 8009, 8060, 62078, 5353]


def log(msg):
    line = "[%s] %s" % (time.strftime("%F %T", time.localtime(NOW)), msg)
    if DRY and not DRY_STATE:
        print("LOG:", line, file=sys.stderr)
        return
    try:
        with open(LOG_FILE, "a") as f:
            f.write(line + "\n")
    except OSError:
        pass


def load_env():
    env = {}
    try:
        for ln in open(os.path.join(DIR, ".env")):
            ln = ln.strip()
            if ln and not ln.startswith("#") and "=" in ln:
                k, v = ln.split("=", 1)
                env[k.strip()] = v.strip().strip("'\"")
    except OSError:
        pass
    return env


def read_lines(path):
    try:
        out = []
        for ln in open(path):
            ln = ln.split("#", 1)[0].strip()
            if ln:
                out.append(ln)
        return out
    except OSError:
        return []


def load_registry():
    by_ip, by_mac = {}, {}
    for ln in read_lines(os.path.join(DIR, "devices.txt")):
        p = ln.split(None, 2)
        if len(p) < 3:
            continue
        ip, mac, name = p[0], p[1].lower(), p[2].strip()
        by_ip[ip] = (mac, name)
        if mac != "-":
            by_mac[mac] = (ip, name)
    return by_ip, by_mac


def load_allow():
    return {ln.split()[0].lower() for ln in read_lines(os.path.join(DIR, "allowlist.txt"))}


def load_state():
    try:
        s = json.load(open(STATE_FILE))
    except (OSError, ValueError):
        s = {}
    for k, d in (("present", {}), ("pending", {}), ("mac_changed", []), ("seen", {}), ("last", [])):
        s.setdefault(k, d)
    return s


def save_state(s):
    if DRY and not DRY_STATE:
        return
    tmp = STATE_FILE + ".tmp"
    with open(tmp, "w") as f:
        json.dump(s, f, indent=1, sort_keys=True)
    os.replace(tmp, STATE_FILE)
    with open(PRESENT_FILE, "w") as f:
        f.write("".join(m + "\n" for m in sorted(s["present"])))


def is_random(mac):
    return mac[1:2].lower() in "26ae"


def vendor(mac):
    if is_random(mac):
        return "randomized MAC"
    pre = mac.replace(":", "")[:6].upper()
    try:
        with open(OUI, errors="replace") as f:
            for ln in f:
                if ln.startswith(pre) and "(base 16)" in ln:
                    return ln.split("(base 16)", 1)[1].strip() or "unknown vendor"
    except OSError:
        pass
    return "unknown vendor"


def parse_clients(text):
    out = []
    for ln in text.splitlines():
        f = ln.rstrip("\n").split("\t")
        if len(f) < 4 or ":" not in f[0]:
            continue
        f += [""] * (5 - len(f))
        try:
            rate, rssi = int(f[2]), int(f[3])
        except ValueError:
            continue
        out.append({"mac": f[0].lower(), "band": f[1], "rate": rate, "rssi": rssi, "ip": f[4].strip()})
    return out


# ---------- alert enrichment (best effort, never raises) ----------

def probe_port(ip, port):
    try:
        with socket.create_connection((ip, port), timeout=1):
            return port
    except OSError:
        return None


def hostname(ip):
    for cmd in (["avahi-resolve-address", ip], ["getent", "hosts", ip]):
        try:
            r = subprocess.run(cmd, capture_output=True, text=True, timeout=3)
            p = r.stdout.split()
            if r.returncode == 0 and len(p) >= 2:
                return p[1]
        except (OSError, subprocess.SubprocessError):
            continue
    return None


def cast_name(ip):
    try:
        with urllib.request.urlopen("http://%s:8008/setup/eureka_info?params=name" % ip, timeout=2) as r:
            return json.load(r).get("name")
    except Exception:
        return None


def guess_type(ports, cast):
    g = []
    if cast or 8008 in ports or 8009 in ports or 5555 in ports:
        g.append("Android / Google TV / Chromecast")
    if 62078 in ports:
        g.append("Apple iOS device")
    if 445 in ports:
        g.append("Windows / SMB share")
    if 22 in ports:
        g.append("SSH host (Linux/Mac/IoT)")
    if 8060 in ports:
        g.append("Roku")
    if 80 in ports or 443 in ports:
        g.append("has a web interface")
    return ", ".join(g) or "no open ports (typical of a phone/tablet or firewalled device)"


def nearest_known(ip, mac, by_ip):
    v = vendor(mac)
    if ip:
        try:
            n = int(ip.rsplit(".", 1)[1])
            best = min(by_ip.items(), key=lambda kv: abs(int(kv[0].rsplit(".", 1)[1]) - n))
            return "%s (%s)" % (best[1][1], best[0])
        except (ValueError, IndexError):
            pass
    return None


def describe(c, state, by_ip, reason):
    mac, ip = c["mac"], c["ip"]
    seen = state["seen"].get(mac, {})
    ports, host, cast = [], None, None
    if ip:
        try:
            with ThreadPoolExecutor(max_workers=len(PORTS) + 2) as ex:
                pf = [ex.submit(probe_port, ip, p) for p in PORTS]
                hf = ex.submit(hostname, ip)
                ports = sorted(x for x in (f.result(timeout=5) for f in pf) if x)
                host = hf.result(timeout=5)
            if 8008 in ports:
                cast = cast_name(ip)
        except Exception:
            pass
    in_pool = "unknown"
    if ip:
        try:
            last = int(ip.rsplit(".", 1)[1])
            in_pool = "yes" if POOL[0] <= last <= POOL[1] else "no"
        except (ValueError, IndexError):
            pass
    fmt = lambda t: time.strftime("%F %H:%M", time.localtime(t)) if t else "now"
    near = nearest_known(ip, mac, by_ip)
    rows = [
        ("MAC", "`%s` — %s" % (mac, vendor(mac))),
        ("IP", "%s (DHCP pool: %s, in registry: no)" % (ip or "unresolved", in_pool)),
        ("Why", reason),
        ("Wi-Fi", "%s, %d dBm, link %d Mbit/s" % (c["band"], c["rssi"], c["rate"])),
    ]
    if host:
        rows.append(("Hostname", host))
    if cast:
        rows.append(("Cast name", cast))
    rows.append(("Open ports", ", ".join(map(str, ports)) if ports else "none found"))
    rows.append(("Looks like", guess_type(ports, cast)))
    rows.append(("First seen", fmt(seen.get("first"))))
    rows.append(("Last seen", fmt(seen.get("last"))))
    rows.append(("Times seen", str(seen.get("count", 0) + (0 if seen else 1))))
    if near:
        rows.append(("Nearest known", near))
    rows.append(("Time", time.strftime("%a %F %T", time.localtime(NOW))))
    return "\n".join("**%s:** %s  " % r for r in rows)


def notify(env, title, body, priority):
    if DRY:
        print("=== NOTIFY priority=%d title=%r\n%s\n=== END" % (priority, title, body))
        return True
    tok, url = env.get("GOTIFY_APP_TOKEN"), env.get("GOTIFY_URL")
    if not tok or not url:
        log("no GOTIFY_URL/GOTIFY_APP_TOKEN, skip notify")
        return False
    payload = json.dumps({
        "title": title, "message": body, "priority": priority,
        "extras": {"client::display": {"contentType": "text/markdown"}},
    }).encode()
    req = urllib.request.Request("%s/message?token=%s" % (url.rstrip("/"), tok), data=payload,
                                 headers={"Content-Type": "application/json"})
    try:
        urllib.request.urlopen(req, timeout=15).read()
        return True
    except Exception as e:
        log("gotify post failed: %s" % type(e).__name__)
        return False


def main():
    env = load_env()
    self_mac = (os.environ.get("SELF_MAC") or open("/sys/class/net/wlan0/address").read()).strip().lower()
    clients = parse_clients(sys.stdin.read())

    # Sanity gate: this server is always associated. If it is missing the poll failed.
    if not any(c["mac"] == self_mac for c in clients):
        log("poll failed or returned no clients, skipping run")
        return 0

    by_ip, by_mac = load_registry()
    allow = load_allow()
    state = load_state()

    clients = [c for c in clients if c["mac"] != self_mac]
    ghosts = [c for c in clients if c["rate"] <= GHOST_RATE and c["rssi"] <= GHOST_RSSI]
    for g in ghosts:
        log("ignoring ghost entry %s rate=%d rssi=%d" % (g["mac"], g["rate"], g["rssi"]))
    clients = [c for c in clients if c not in ghosts]

    candidates, pending, notes = [], {}, []
    for c in clients:
        mac, ip = c["mac"], c["ip"]
        if mac in allow or mac in by_mac:
            continue
        if ip and ip in by_ip:
            if mac not in state["mac_changed"]:
                old_mac, name = by_ip[ip]
                notes.append((c, name, old_mac))
                state["mac_changed"].append(mac)
            continue
        if ip:
            candidates.append((c, "IP %s is not in the device registry" % ip))
        else:
            n = state["pending"].get(mac, 0) + 1
            if n >= UNRESOLVED_POLLS:
                candidates.append((c, "no IP resolved after %d polls (not in ARP, no lease seen)" % n))
            else:
                pending[mac] = n
                log("client %s has no IP yet, waiting one more poll" % mac)
    state["pending"] = pending

    # Seen bookkeeping (count = number of separate appearances).
    prev_last = set(state["last"])
    for c in clients:
        s = state["seen"].setdefault(c["mac"], {"first": NOW, "count": 0})
        if c["mac"] not in prev_last:
            s["count"] += 1
        s["last"] = NOW
    cand_macs = {c["mac"] for c, _ in candidates}

    for c, name, old in notes:
        log("known device %s (%s) changed MAC %s -> %s" % (name, c["ip"], old, c["mac"]))
        body = ("**%s** (%s) is using a new Wi-Fi MAC.  \n**Old:** `%s`  \n**New:** `%s`  \n"
                "**Signal:** %s, %d dBm" % (name, c["ip"], old, c["mac"], c["band"], c["rssi"]))
        notify(env, "Known device changed MAC", body, 2)

    for c, reason in candidates:
        mac = c["mac"]
        if mac in state["present"]:
            state["present"][mac]["absent"] = 0
            continue
        s = state["seen"].setdefault(mac, {"first": NOW, "count": 1, "last": NOW})
        if NOW - s.get("last_alert", 0) < COOLDOWN:
            log("suppressed repeat alert for %s (cooldown)" % mac)
            state["present"][mac] = {"absent": 0}
            continue
        log("NEW unknown device %s ip=%s rssi=%d rate=%d" % (mac, c["ip"], c["rssi"], c["rate"]))
        body = describe(c, state, by_ip, reason)
        notify(env, "Unknown device on Deathstar", body, 8)
        s["last_alert"] = NOW
        state["present"][mac] = {"absent": 0}

    for mac in list(state["present"]):
        if mac not in cand_macs:
            state["present"][mac]["absent"] += 1
            if state["present"][mac]["absent"] >= ABSENT_POLLS:
                del state["present"][mac]

    state["last"] = [c["mac"] for c in clients]
    save_state(state)
    return 0


if __name__ == "__main__":
    sys.exit(main())
