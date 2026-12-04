#!/bin/bash
# Installs the finished package on a clean Linux machine (used on GitHub), tries it, and takes pictures of the window.
set -euxo pipefail
sudo apt-get update -q && sudo apt-get install -yq ./releases/linux/*.deb xvfb xauth imagemagick adwaita-icon-theme dbus-x11
mkdir -p ~/Work ~/Cloud && echo hello >~/Work/a.txt
echo "test password" | cryptsync-local add ~/Work ~/Cloud
(cryptsync-local run &)
sleep 5
check() { if ! eval "$1"; then echo "FAILED: $1"; cryptsync-local list; ls -laR ~/Work ~/Cloud; exit 1; fi; }
check '[ $(ls ~/Cloud | wc -l) = 1 ]'
check '! grep -rq hello ~/Cloud'
echo second >~/Work/b.txt; sleep 20
check '[ $(ls ~/Cloud | wc -l) = 2 ]'
rm ~/Work/b.txt; sleep 20
check '[ $(ls ~/Cloud | wc -l) = 1 ]'
check '[ $(ls ~/.local/share/Trash/files | wc -l) = 1 ]'
check '[ $(stat -c %a ~/.config/cryptsync-local/settings.json) = 600 ]'

# A second computer with its own settings: the wrong password is refused, the right one gives the file back.
mkdir -p ~/Work2
other() { XDG_CONFIG_HOME=/tmp/c2 XDG_DATA_HOME=/tmp/d2 cryptsync-local "$@"; }
check '! echo wrong | other add ~/Work2 ~/Cloud'
echo "test password" | other add ~/Work2 ~/Cloud
other sync
check 'cmp ~/Work/a.txt ~/Work2/a.txt'
cryptsync-local list
mkdir -p pictures
cat >/tmp/pictures.sh <<'END'
cryptsync-local-window & sleep 6
import -window root pictures/window.png
python3 - <<'PY'
from gi.repository import GLib
source = open("/usr/bin/cryptsync-local-window").read().replace("\nApp().run()", "")
exec(compile(source, "window", "exec"), globals())
import json
new = json.loads(program("overview").stdout)["new"]
editor = Editor(None, new, True)
assert not editor.save() and editor.problem.get_text(), "an empty form must be refused"
GLib.timeout_add_seconds(3, lambda: (subprocess.run(["import", "-window", "root", "pictures/editor.png"]), editor.response(0)))
editor.run()
PY
END
xvfb-run -a -s "-screen 0 900x640x24" dbus-run-session bash /tmp/pictures.sh
