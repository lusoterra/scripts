#!/usr/bin/env bash
# Copy the main screen's panel(s), exactly, onto every other screen (KDE Plasma 6).
# WARNING: panels already on the other screens are REPLACED.
# Usage: ./sync-panels.sh [main_screen_number]   (default 0 = primary display)
set -euo pipefail

main=${1:-0}
[[ $main =~ ^[0-9]+$ ]] || { echo "usage: $0 [screen_number]" >&2; exit 1; }

qdbus=$(command -v qdbus6 || command -v qdbus-qt6) || { echo "qdbus6 not found (install qt6-tools)" >&2; exit 1; }
screens=$("$qdbus" org.kde.plasmashell /PlasmaShell org.kde.PlasmaShell.evaluateScript 'print(screenCount)' | tr -dc '0-9')

cfg=${XDG_CONFIG_HOME:-$HOME/.config}
backup=${XDG_STATE_HOME:-$HOME/.local/state}/sync-panels/$(date +%Y%m%d-%H%M%S)

# Plasma must be stopped, or it overwrites our changes with what it has in memory
trap 'systemctl --user start plasma-plasmashell.service' EXIT
systemctl --user stop plasma-plasmashell.service

mkdir -p "$backup"
cp "$cfg/plasma-org.kde.plasma.desktop-appletsrc" "$cfg/plasmashellrc" "$backup/"
echo "Backup: $backup"

python3 -I - "$cfg" "$main" "$screens" <<'PY'
import os, re, sys

cfg, main, screens = sys.argv[1], int(sys.argv[2]), int(sys.argv[3])
rc_path = os.path.join(cfg, "plasma-org.kde.plasma.desktop-appletsrc")
shell_path = os.path.join(cfg, "plasmashellrc")

def load(path):
    """KConfig file -> {group path tuple: [raw lines]}; values are never reinterpreted."""
    groups, cur = {(): []}, ()
    with open(path, encoding="utf-8") as f:
        for line in f.read().splitlines():
            if line.startswith("["):
                cur = tuple(re.findall(r"\[([^\]]*)\]", line))
                groups.setdefault(cur, [])
            elif line.strip():
                groups[cur].append(line)
    return groups

def save(path, groups):
    out = []
    for g, lines in groups.items():
        if g:
            out.append("".join(f"[{p}]" for p in g))
        if g or lines:
            out += lines + [""]
    with open(path + ".new", "w", encoding="utf-8") as f:
        f.write("\n".join(out))
    os.replace(path + ".new", path)

def get(groups, g, key):
    for line in groups.get(g, []):
        k, _, v = line.partition("=")
        if k == key:
            return v

def put(lines, key, value):
    return [f"{key}={value}" if l.partition("=")[0] == key else l for l in lines]

rc, shell = load(rc_path), load(shell_path)

def panels():
    return [g[1] for g in rc if len(g) == 2 and g[0] == "Containments"
            and get(rc, g, "plugin") == "org.kde.panel"]

def screen_of(cid):
    return int(get(rc, ("Containments", cid), "lastScreen") or -1)

def trays(cid):
    """Separate system tray containments belonging to a panel (older layouts)."""
    found = []
    for g, lines in rc.items():
        if g[:2] == ("Containments", cid):
            for l in lines:
                k, _, v = l.partition("=")
                if k == "SystrayContainmentId":
                    found.append(v)
    return found

sources = [p for p in panels() if screen_of(p) == main]
if not sources:
    sys.exit(f"No panel found on screen {main}, nothing changed.")
targets = [s for s in range(screens) if s != main]
if not targets:
    sys.exit("Only one screen, nothing to do.")

# Every containment and applet id in use
used = [int(x) for g in rc for i, x in enumerate(g)
        if i and g[i - 1] in ("Containments", "Applets") and x.isdigit()]
next_id = max(used) + 1

# Remove the old panels on the target screens
for p in [p for p in panels() if screen_of(p) in targets]:
    for cid in [p] + trays(p):
        for g in [g for g in rc if g[:2] == ("Containments", cid)]:
            del rc[g]
    for g in [g for g in shell if g[:2] == ("PlasmaViews", f"Panel {p}")]:
        del shell[g]

for screen in targets:
    for src in sources:
        cids = [src] + trays(src)
        mine = [g for g in rc if len(g) > 1 and g[0] == "Containments" and g[1] in cids]
        ids = {}
        for g in mine:
            for i, x in enumerate(g):
                if i and g[i - 1] in ("Containments", "Applets") and x not in ids:
                    ids[x] = str(next_id)
                    next_id += 1

        for g in mine:
            if g[-1] == "Shortcuts":  # global shortcuts can only belong to one widget
                continue
            new = tuple(ids[x] if i and g[i - 1] in ("Containments", "Applets") else x
                        for i, x in enumerate(g))
            lines = put(rc[g], "lastScreen", screen)
            for key in ("AppletOrder", "SystrayContainmentId"):
                old = get(rc, g, key)
                if old is not None:
                    lines = put(lines, key, ";".join(ids.get(x, x) for x in old.split(";")))
            rc[new] = lines

        # Panel size/floating/alignment, plus per-widget popup sizes
        for g in list(shell):
            if g[:2] == ("PlasmaViews", f"Panel {src}"):
                shell[("PlasmaViews", f"Panel {ids[src]}") + g[2:]] = list(shell[g])
            elif len(g) > 1 and g[0] == "Applets" and g[1] in ids:
                shell[("Applets", ids[g[1]]) + g[2:]] = list(shell[g])
        print(f"Copied panel {src} to screen {screen}")

save(rc_path, rc)
save(shell_path, shell)
PY
