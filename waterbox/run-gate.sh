#!/bin/bash
# The core's tests. Each line says what was compared. The script ends with a
# count of tests that passed, failed and were skipped, and with an error if
# any failed. A skipped test is not a pass.
#
#   waterbox/run-gate.sh
#
# CHIMERA_ROOT=<a Chimera checkout> adds the tests that need Chimera: the
# key names its bindings may use, and the package played in Chimera's own
# headless runner (waterbox/build-package.sh -r <it> first).
#
# Needs the builds docs/BUILDING.md lists: build/guest/core.wbx and
# build/bin/run-wbx (build-guest.sh), build/bin/run-native
# (build-native.sh), and the test MIDlets (tests/midlet/build.sh).
#
# WHAT RUNS WITH NO FILES OF YOURS: everything but the game: tests. The test
# MIDlet (tests/midlet) is this repository's own: a square moved by the
# keys, a timer, text, a record store, a touch mark, a MIDI tune, a tone and
# a beep, bars that measure the text font, squares that say it was sent to
# the background and back, and a 3D (M3G) scene from the moment 3 is
# pressed. The text MIDlet (tests/midlet/src/TextMIDlet.java) shows Chinese
# text got the ways a game gets it. The game: tests run five commercial games where tests/games-local
# (or GAMES_DIR) has them, named and checked by SHA-1, and SKIP elsewhere.
#
# Written against the ways a test passes on a broken thing (Chimera's
# docs/gates.md): a machine that did nothing agrees with itself, so a run is
# first checked to have got somewhere; the end of a run hides a run that went
# another way and came back, so runs are compared as a stream of digests;
# and a comparison that cannot fail proves nothing, so each "the same" has a
# run beside it that must come out different.
#
# What is NOT compared: the native runner against the sandbox. A Java
# program's threads run on the host's clock natively and on the machine's
# clock in the sandbox, so the two draw different frames; the native runner
# is only checked to run.
set -u
here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/.." && pwd)"
native="$root/build/bin/run-native"
runwbx="$root/build/bin/run-wbx"
core="$root/build/guest/core.wbx"
midlet="$root/build/tests/midlet/test-midlet.jar"
chimera_root="${CHIMERA_ROOT:-}"

work="$(mktemp -d)"
# GATE_KEEP=1 keeps the work folder (the runs' output) and says where
if [ -n "${GATE_KEEP:-}" ]; then trap 'echo "work folder kept: $work"' EXIT; else trap 'rm -rf "$work"' EXIT; fi
ok=0; failed=0; skipped=0
report() { # <test> <PASS|FAIL|SKIP> <what>
	printf '%-22s %-6s %s\n' "$1" "$2" "$3"
	case "$2" in PASS) ok=$((ok + 1)) ;; FAIL) failed=$((failed + 1)) ;; *) skipped=$((skipped + 1)) ;; esac
}
# cond '<shell condition>': a condition of several parts, run in this shell
# (where the functions below are)
cond() { eval "$1"; }
check() { # <test> <what> <condition...>
	ck_test="$1"; ck_what="$2"; shift 2
	if "$@"; then report "$ck_test" PASS "$ck_what"; else report "$ck_test" FAIL "$ck_what"; fi
}
stream() { grep '^frame' "$1"; }
# two runs' digests (the report lines and the state at the end) are the same
same() { [ -s "$1" ] && [ -s "$2" ] && [ "$(grep '^frame\|^state' "$1")" = "$(grep '^frame\|^state' "$2")" ]; }
# the report lines of two runs: the same up to frame <n> and different after
same_until() { # <a> <b> <n>
	[ "$(stream "$1" | awk -v n="$3" '$2 <= n' | md5sum)" = "$(stream "$2" | awk -v n="$3" '$2 <= n' | md5sum)" ] &&
	[ "$(stream "$1" | awk -v n="$3" '$2 > n' | md5sum)" != "$(stream "$2" | awk -v n="$3" '$2 > n' | md5sum)" ]
}
# what a run showed and played: the report lines without the memory digest
# (the Java heap holds a few addresses of the core's own memory, which move
# with the length of the project's settings file)
seen() { stream "$1" | awk '{print $2, $6, $7, $9, $10, $12}'; }
same_seen() { [ -s "$1" ] && [ -s "$2" ] && [ "$(seen "$1")" = "$(seen "$2")" ]; }
pictures() { stream "$1" | awk '{print $7}' | sort -u | wc -l; }
sounds() { stream "$1" | awk '{print $10}' | sort -u | wc -l; }
lines() { stream "$1" | wc -l; }
# folder <name> <settings json> [<game file>]: a work folder as the sandbox
# mounts a project - every file under its name
folder() {
	mkdir -p "$work/$1"
	if [ -n "${3:-}" ]; then
		cp "$3" "$work/$1/$(basename "$3")"
		printf '{"game":["%s"]}' "$(basename "$3")" > "$work/$1/slots"
	else
		printf '{"game":[]}' > "$work/$1/slots"
	fi
	printf '%s' "$2" > "$work/$1/settings"
}
nat() { nt_out="$1"; nt_dir="$2"; shift 2; "$native" "$work/$nt_dir" "$@" > "$work/$nt_out.out" 2> "$work/$nt_out.err"; }
box() { bx_out="$1"; bx_dir="$2"; shift 2; "$runwbx" "$core" "$work/$bx_dir" "$@" > "$work/$bx_out.out" 2> "$work/$bx_out.err"; }
index() { "$runwbx" "$core" "$work/$1" --frames 1 --list-panel 2> /dev/null | grep "'$2'" | head -1 | awk '{print $2}'; }
# repeats <file> <first> <second> <count> <step>: do the report lines from
# frame <second> on repeat those from frame <first> on (run-wbx --rewind)
repeats() {
	awk -v a="$2" -v b="$3" -v n="$4" -v step="$5" '
		/^frame/ { f = $2; $1 = ""; $2 = ""; sub(/ lag [0-9]+$/, ""); line[f] = $0 }
		END {
			for (i = step; i < n; i += step) {
				if (!((a + i) in line) || !((b + i) in line) || line[a + i] != line[b + i]) exit 1
				seen++
			}
			exit seen > 0 ? 0 : 1
		}' "$1"
}

if [ ! -x "$runwbx" ] || [ ! -f "$core" ] || [ ! -f "$midlet" ]; then
	echo "not built: this needs build/guest/core.wbx, build/bin/run-wbx and build/tests/midlet/test-midlet.jar (docs/BUILDING.md)" >&2
	exit 1
fi

# ------------------------------------------------- the source and the package
pins=1
for sub in jdk21u freej2me-plus libffi generaluser-gs; do
	[ "$(git -C "$root" rev-parse "HEAD:extern/$sub" 2>/dev/null)" = "$(git -C "$root/extern/$sub" rev-parse HEAD 2>/dev/null)" ] || pins=0
done
patches="$(ls "$root"/patches/*/*.patch 2> /dev/null | wc -l)"
check "source:patched" "the four submodules are at their pinned commits, with the $patches patches of patches/" \
	sh -c "sh '$here/apply-patches.sh' > '$work/patches.log' 2>&1 && [ $pins = 1 ]"

stale=""
for src in "$here"/core.c "$here"/driver.c "$here"/driver.h "$here"/guest-shims.c "$here"/memfs.c "$here"/memfs.h "$here"/heap.cpp "$here"/pack.S \
	"$root"/patches/*/*.patch $(find "$root/java" "$root/java-gs" -name '*.java'); do
	[ -e "$src" ] || continue
	[ "$core" -nt "$src" ] || stale="$stale $(basename "$src")"
done
check "package:fresh" "core.wbx is not older than its sources${stale:+ (older than:$stale)}" [ -z "$stale" ]

check "package:no-debug-info" "core.wbx carries no debugging information, which nothing in the sandbox reads ($(stat -c %s "$core") bytes)" \
	sh -c "! readelf -S '$core' | grep -q '\.debug_'"

folder t '{}' "$midlet"
"$runwbx" "$core" "$work/t" --frames 1 --list-panel > "$work/panel.out" 2> /dev/null
check "package:controls" "the package declares the core's own $(grep -c '^panel' "$work/panel.out") buttons, in the core's order (Send and MIDP FG/BG last, after Touch), and its 2 axes" \
	python3 - "$here/waterbox.config" "$work/panel.out" <<'PY'
import json, sys
cfg = json.load(open(sys.argv[1]))
lines = open(sys.argv[2]).read().splitlines()
buttons = [l[l.index("'") + 1:l.rindex("'")] for l in lines if l.startswith("panel ")]
axes = [l for l in lines if l.startswith("axis ")]
i = cfg["input"]
sys.exit(0 if i["buttons"] == buttons and len(buttons) == 23 and buttons[-2:] == ["Send", "MIDP FG/BG"] and [a["name"] for a in i["axes"]] == ["Touch X", "Touch Y"] and len(axes) == 2 else 1)
PY

# the files the core reads from the project's firmware are declared under
# the names it opens them by, each asked for only when its setting is on
# (Chimera mounts a firmware file under its id)
check "package:firmware" "the package declares the firmware the core reads under the names it opens: soundfont.sf2 with Use custom MIDI soundfont on, textfont.ttf with Use custom text font on" \
	python3 - "$here/waterbox.config" <<'PY'
import json, sys
fw = {f["id"]: f for f in json.load(open(sys.argv[1])).get("firmware", [])}
want = {"soundfont.sf2": "customSoundfont", "textfont.ttf": "customTextFont"}
sys.exit(0 if sorted(fw) == sorted(want) and all(fw[i].get("name") == i and fw[i].get("requiredWhen") == {"setting": s, "is": True} for i, s in want.items()) else 1)
PY

# the Screen Sizes are FreeJ2ME-Plus's own (chimera#685, chimera#721): the
# list of the version this core builds (supportedResolutions in its
# FJGUI.java), in its order
upsizes="$(python3 - "$here/waterbox.config" "$root/extern/freej2me-plus/src/org/recompile/freej2me/FJGUI.java" <<'PY'
import json, re, sys
ours = next(s for s in json.load(open(sys.argv[1]))["settings"] if s["name"] == "screenSize")["options"]
try:
    m = re.search(r"supportedResolutions\s*=\s*\{([^}]*)\}", open(sys.argv[2], encoding="utf-8", errors="replace").read())
except OSError:
    m = None
theirs = [x.strip().strip('"') for x in m.group(1).split(",")] if m else []
print(len(ours), len(theirs), "same" if ours == theirs else "different")
PY
)"
check "package:screen-sizes" "the package's Screen Sizes are FreeJ2ME-Plus's own, in its order: $(echo "$upsizes" | awk '{print $1}') declared, $(echo "$upsizes" | awk '{print $2}') in the FreeJ2ME-Plus this core builds, $(echo "$upsizes" | awk '{print $3}')" \
	[ "$upsizes" = "42 42 same" ]

if [ -n "$chimera_root" ] && [ -f "$chimera_root/source/ui/qt/key_codes.inc" ]; then
	check "package:key-names" "every host key the package's default bindings name is a key Chimera knows: $(python3 "$root/tests/check-key-names.py" "$chimera_root" "$here/default_keybinds.json" 2>&1)" \
		sh -c "python3 '$root/tests/check-key-names.py' '$chimera_root' '$here/default_keybinds.json' > /dev/null 2>&1"
else
	report "package:key-names" SKIP "needs CHIMERA_ROOT, whose source names the keys Chimera knows"
fi

# ------------------------------------------------- the machine runs the MIDlet
right="$(index t Right)"; fire="$(index t Fire)"; num5="$(index t 'Num 5')"; touch="$(index t Touch)"
box idle t --frames 300 --report 30
check "j2me:runs" "the test MIDlet runs: $(lines "$work/idle.out") reports in 300 frames, $(pictures "$work/idle.out") different pictures (its frame counter and timer are on screen)" \
	cond '[ "$(lines "$work/idle.out")" = 10 ] && [ "$(pictures "$work/idle.out")" -ge 9 ]'

box keys t --frames 300 --report 30 --press "$right":150:30
check "j2me:keys" "Right held from frame 150 moves the square: the reports are the idle run's before frame 150 and differ from it on" \
	same_until "$work/idle.out" "$work/keys.out" 149

box touch t --frames 300 --report 30 --press "$touch":150:20 --axis 0:16384:150:20 --axis 1:16384:150:20
check "j2me:touch" "a touch at frame 150 leaves the MIDlet's mark: the reports are the idle run's before frame 150 and differ from it on" \
	same_until "$work/idle.out" "$work/touch.out" 149

# the Send key (chimera#638): the phone's call key reaches keyPressed and
# keyReleased as -10 (a Nokia's code, the default), and nothing else is
# drawn: the MIDlet paints a green square for -10 pressed, a cyan one for
# -10 released, a red one if getGameAction(-10) was not 0 and a magenta one
# for 190 (an SKT phone's call key). square <picture> <y>: the colour of the
# 16x16 square at x 216, as bgr hex, or "none" if it is the background's
send="$(index t Send)"
square() { python3 - "$1" "$2" <<'PY'
import sys
d = open(sys.argv[1], "rb").read(); nl = d.index(b"\n"); w = int(d[:nl].split()[0]); px = d[nl + 1:]
o = (int(sys.argv[2]) + 8) * w * 4 + 224 * 4
b, g, r = px[o], px[o + 1], px[o + 2]
print({(0, 255, 0): "green", (255, 255, 0): "cyan", (0, 0, 255): "red", (255, 0, 255): "magenta"}.get((b, g, r), "none"))
PY
}
squares() { echo "$(square "$1" 130)/$(square "$1" 150)/$(square "$1" 170)/$(square "$1" 190)"; }
box nosend t --frames 300 --report 30 --press "$(index t Clear)":150:5 --vid-out "$work/nosend.raw"
box send t --frames 300 --report 30 --press "$send":150:5 --vid-out "$work/send.raw"
check "j2me:send" "Send held for 5 frames gives the MIDlet keyPressed(-10) and keyReleased(-10) and no game action (pressed/released/action/190 squares: $(squares "$work/send.raw")); Clear instead gives $(squares "$work/nosend.raw")" \
	cond '[ "$(squares "$work/send.raw")" = green/cyan/none/none ] && [ "$(squares "$work/nosend.raw")" = none/none/none/none ]'
folder skt '{"phone":"SKT"}' "$midlet"
folder a1000 '{"phone":"MotoA1000"}' "$midlet"
box skt skt --frames 300 --report 30 --press "$send":150:5 --vid-out "$work/skt.raw"
box a1000 a1000 --frames 300 --report 30 --press "$send":150:5 --vid-out "$work/a1000.raw"
check "j2me:send-phones" "Phone Keys says the code Send sends: SKT gives 190 (squares $(squares "$work/skt.raw")); MotoA1000, whose -10 is Left Soft, gives the game nothing ($(squares "$work/a1000.raw"))" \
	cond '[ "$(squares "$work/skt.raw")" = none/none/none/magenta ] && [ "$(squares "$work/a1000.raw")" = none/none/none/none ]'

folder q '{"sound":"off"}' "$midlet"
box quiet q --frames 300 --report 30
check "j2me:sound" "the MIDI tune plays: $(sounds "$work/idle.out") different sounds in 10 reports; with Sound off the same reports are $(sounds "$work/quiet.out") sound (silence)" \
	cond '[ "$(sounds "$work/idle.out")" -ge 8 ] && [ "$(sounds "$work/quiet.out")" = 1 ] && [ "$(lines "$work/quiet.out")" = 10 ]'

# the tune is heard within 10 frames of the MIDlet starting it (frame 3):
# with Java's jitter corrector it started at frame 27 (chimera#301)
box start t --frames 60 --report 60 --aud-out "$work/start.raw"
first="$(python3 - "$work/start.raw" <<'PY'
import struct, sys
d = open(sys.argv[1], "rb").read()
s = struct.unpack("<%dh" % (len(d) // 2), d)
print(next((f for f in range(len(s) // 1470) if any(s[f * 1470:(f + 1) * 1470])), -1))
PY
)"
check "j2me:sound-start" "the MIDI tune is heard from frame $first (within 10 frames: the synthesizer is paced by the frames alone)" \
	cond '[ "$first" -ge 0 ] && [ "$first" -le 10 ]'

# MIDI music in time (chimera#730). The tempo MIDlet plays a file whose
# tempo changes half way through - a note every 0.5 s, then every 0.3 s -
# while a thread of its own keeps the machine busy, as a game that draws as
# fast as it can does; Num 1 stops that thread. The sequencer keeps time by
# the machine's clock and a frame's sound is 1/60 s, so the notes come 0.5
# and 0.3 s apart in the sound only when a frame is 1/60 s of the clock.
# Each frame used to sleep a whole 1/60 s whatever the frame's own work had
# taken, and the music came out a tenth faster: notes 0.45 and 0.27 s
# apart, busy or idle, with four MIDI synthesizers (docs/PLAN.md).
tempo="$root/build/tests/midlet/test-tempo.jar"
folder tempo '{}' "$tempo"
box tempobusy tempo --frames 1200 --report 600 --aud-out "$work/tempobusy.raw"
box tempoidle tempo --frames 1200 --report 600 --press "$(index t 'Num 1')":0:5 --aud-out "$work/tempoidle.raw"
# and with Java's own sounds (Sound "on", chimera#735; the two above are
# GeneralUser GS's)
folder tempojava '{"sound":"on"}' "$tempo"
box tempojava tempojava --frames 1200 --report 600 --aud-out "$work/tempojava.raw"
tb="$(python3 "$root/tests/tempo.py" "$work/tempobusy.raw" 2 2> /dev/null | tail -1)"
ti="$(python3 "$root/tests/tempo.py" "$work/tempoidle.raw" 2 2> /dev/null | tail -1)"
tj="$(python3 "$root/tests/tempo.py" "$work/tempojava.raw" 2 2> /dev/null | tail -1)"
# "slow N GAP fast N GAP": at least 5 gaps of each, 0.5 and 0.3 s within 15 ms
in_time() { echo "$1" | awk '$1 == "slow" && $2 >= 5 && $5 >= 5 && $3 > 0.485 && $3 < 0.515 && $6 > 0.285 && $6 < 0.315 { ok = 1 } END { exit !ok }'; }
check "j2me:tempo" "a MIDI file with a tempo change plays in time: notes 0.5 and 0.3 s apart are, in the sound, busy: $tb; idle: $ti; busy with Java's own sounds: $tj (gaps in seconds)" \
	cond 'in_time "$tb" && in_time "$ti" && in_time "$tj"'

# Repaint on MIDP Display setCurrent (chimera#735): on for a new project.
# The tempo MIDlet never asks to be painted; FreeJ2ME paints it when it is
# brought forward with the setting on, and the MIDlet then draws a red
# square at (200, 280). red <picture>: is the square there
red() { python3 - "$1" <<'PY'
import sys
d = open(sys.argv[1], "rb").read(); nl = d.index(b"\n"); w = int(d[:nl].split()[0]); px = d[nl + 1:]
o = (288 * w + 208) * 4
print("yes" if (px[o + 2], px[o + 1], px[o]) == (255, 0, 0) else "no")
PY
}
folder rpoff '{"compatRepaintOnSetCurrent":false,"sound":"on"}' "$tempo"
box rpdef tempo --frames 60 --report 60 --vid-out "$work/rpdef.raw"
box rpoff rpoff --frames 60 --report 60 --vid-out "$work/rpoff.raw"
check "j2me:repaint" "Repaint on MIDP Display setCurrent is on when the settings leave it out (the MIDlet was painted: $(red "$work/rpdef.raw")) and off when they say false, as every project made before does ($(red "$work/rpoff.raw"))" \
	cond '[ "$(red "$work/rpdef.raw")" = yes ] && [ "$(red "$work/rpoff.raw")" = no ]'

box sfx t --frames 300 --report 30 --press "$num5":150:1 --press "$fire":180:1
check "j2me:effects" "a beep (a WAV clip) on Num 5 at frame 150 and a tone on Fire at 180: the sound is the idle run's before frame 150 and differs from it on" \
	same_until "$work/idle.out" "$work/sfx.out" 149

folder small '{"screenSize":"176x220"}' "$midlet"
box small small --frames 60 --report 30
check "j2me:screen-size" "Screen Size 176x220 gives a 176x220 picture: $(stream "$work/small.out" | awk '{print $6}' | sort -u | tr '\n' ' ')" \
	[ "$(stream "$work/small.out" | awk '{print $6}' | sort -u)" = 176x220 ]

# every Screen Size the package offers (chimera#685: the 42 FreeJ2ME-Plus
# offers) reaches FreeJ2ME: the picture is that size. The list is read from
# the package's own declaration, so a size added there is tested here.
sizes_bad=""; sizes_n=0
for sz in $(python3 -c 'import json, sys; print(" ".join(next(s for s in json.load(open(sys.argv[1]))["settings"] if s["name"] == "screenSize")["options"]))' "$here/waterbox.config"); do
	folder "sz$sz" "{\"screenSize\":\"$sz\"}" "$midlet"
	box "sz$sz" "sz$sz" --frames 2 --report 2
	got="$(stream "$work/sz$sz.out" | awk '{print $6}' | sort -u | tr '\n' ' ')"
	[ "$got" = "$sz " ] || sizes_bad="$sizes_bad $sz:${got:-nothing}"
	sizes_n=$((sizes_n + 1))
done
check "j2me:screen-sizes" "each of the $sizes_n Screen Sizes the package offers gives a picture of that size${sizes_bad:+ (wrong:$sizes_bad)}" \
	cond '[ "$sizes_n" = 42 ] && [ -z "$sizes_bad" ]'

# Screen Rotation (chimera#684): the picture is the phone's screen turned
# clockwise by 90, 180 or 270 degrees, and nothing else changes: the game's
# sound and its lag frames are the unturned run's, report for report. (The
# memory digest is not compared: the Java heap holds a few addresses of the
# core's own memory, which move with the length of the project's settings
# file, so "rotation":"90" and "rotation":"0" give other digests even for
# the same game.) A touch is a fraction of the picture as seen; the turned runs touch
# the place where the unturned run's touch point (60, 80) is seen, so the
# game is touched at the same point (the MIDlet draws its mark there) and
# every picture is the unturned one, turned, pixel for pixel.
box rot0 t --frames 300 --report 30 --press "$touch":150:20 --axis 0:16384:150:20 --axis 1:16384:150:20 --vid-out "$work/rot0-%ld.raw"
rot_bad=""
for r in 90 180 270; do
	folder "rot$r" "{\"rotation\":\"$r\"}" "$midlet"
	# where (60, 80) of the 240x320 screen is seen, as fractions of the turned picture
	txy="$(python3 -c 'import sys
r = int(sys.argv[1]); w, h, x, y = 240, 320, 60, 80
sx, sy, sw, sh = {90: (h - 1 - y, x, h, w), 180: (w - 1 - x, h - 1 - y, w, h), 270: (y, w - 1 - x, h, w)}[r]
print(-(-sx * 65536 // sw), -(-sy * 65536 // sh))' "$r")"
	box "rot$r" "rot$r" --frames 300 --report 30 --press "$touch":150:20 --axis 0:"${txy% *}":150:20 --axis 1:"${txy#* }":150:20 --vid-out "$work/rot$r-%ld.raw"
	python3 - "$work" "$r" <<'PY' || rot_bad="$rot_bad $r"
import sys
work, r = sys.argv[1], int(sys.argv[2])
def lines(name):
    return [l.split() for l in open("%s/%s.out" % (work, name)) if l.startswith("frame")]
a, b = lines("rot0"), lines("rot%d" % r)
if len(a) != 10 or len(a) != len(b):
    sys.exit(1)
for la, lb in zip(a, b):
    # frame N ram R vid WxH V aud n A lag L: the frame, the sound and the lag
    if [la[i] for i in (1, 8, 9, 11)] != [lb[i] for i in (1, 8, 9, 11)]:
        sys.exit(1)
    w, h = map(int, la[5].split("x"))
    if lb[5] != ("%dx%d" % ((w, h) if r == 180 else (h, w))):
        sys.exit(1)
    def raw(name):
        d = open("%s/%s-%s.raw" % (work, name, la[1]), "rb").read()
        nl = d.index(b"\n")
        return list(map(int, d[:nl].split())), d[nl + 1:]
    (aw, ah), pa = raw("rot0")
    (bw, bh), pb = raw("rot%d" % r)
    turned = bytearray(len(pa))
    for oy in range(bh):
        for ox in range(bw):
            x, y = {90: (oy, ah - 1 - ox), 180: (aw - 1 - ox, ah - 1 - oy), 270: (aw - 1 - oy, ox)}[r]
            o, i = (oy * bw + ox) * 4, (y * aw + x) * 4
            turned[o:o + 4] = pa[i:i + 4]
    if bytes(turned) != pb or pb == pa:
        sys.exit(1)
PY
done
check "j2me:rotation" "Screen Rotation 90, 180 and 270 turn the picture clockwise and nothing else: at each of 10 reports the picture is the unturned run's turned, pixel for pixel, its size turned, and the sound and lag are the same; a touch where the unturned run's touch is seen touches the same point${rot_bad:+ (wrong at:$rot_bad)}" \
	cond '[ -z "$rot_bad" ] && [ -s "$work/rot0.out" ]'

# the MIDlet's Japanese line, at frame 90: the pixels IPAex Gothic draws
# (the font is checked by SHA-256 at build time, so these do not move)
box jp t --frames 90 --report 90 --vid-out "$work/jp90.raw"
jp="$(python3 - "$work/jp90.raw" <<'PY' 2>/dev/null
import sys, hashlib
d = open(sys.argv[1], "rb").read(); nl = d.index(b"\n"); w = int(d[:nl].split()[0]); px = d[nl + 1:]
print(hashlib.sha1(b"".join(px[(y * w) * 4:(y * w + 110) * 4] for y in range(56, 76))).hexdigest())
PY
)"
check "j2me:japanese" "the MIDlet's Japanese line is drawn with the Japanese font: its pixels are the ones IPAex Gothic draws ($jp)" \
	[ "$jp" = 45e873e52c9738ffd85979366fa28a30ef088ea0 ]

# the MIDlet's Chinese line (chimera#326): four characters in GBK bytes,
# read with the machine's text encoding. With the default they are four
# pairs of Latin-1 letters. GBK and Big5 were removed (chimera#735): a
# project that recorded one is refused, and says so; started with another
# encoding, its movie would not be the one it recorded.
zh_pixels() { python3 - "$1" <<'PY' 2>/dev/null
import sys, hashlib
d = open(sys.argv[1], "rb").read(); nl = d.index(b"\n"); w = int(d[:nl].split()[0]); px = d[nl + 1:]
print(hashlib.sha1(b"".join(px[(y * w) * 4:(y * w + 110) * 4] for y in range(92, 112))).hexdigest())
PY
}
zh_default="$(zh_pixels "$work/jp90.raw")"
check "j2me:chinese" "the MIDlet's GBK bytes read with the default text encoding are Latin-1 letters ($zh_default)" \
	[ "$zh_default" = b1e4a7c210e8830510395e77978aeea26bfa456f ]
for enc in GBK Big5; do
	folder "rm$enc" "{\"textEncoding\":\"$enc\"}" "$midlet"
	box "rm$enc" "rm$enc" --frames 1
done
check "refused:gbk" "a project that recorded Text Encoding GBK (removed, chimera#735) is refused, and says so" \
	grep -q "Init failed.*error.text_encoding_removed.GBK" "$work/rmGBK.out" "$work/rmGBK.err"
check "refused:big5" "a project that recorded Text Encoding Big5 (removed, chimera#735) is refused, and says so" \
	grep -q "Init failed.*error.text_encoding_removed.Big5" "$work/rmBig5.out" "$work/rmBig5.err"
check "package:text-encodings" "Text Encoding offers auto, ISO_8859_1, Shift_JIS and EUC_KR and nothing else (GBK and Big5 removed, chimera#735); each of the 26 languages has the refusal's text, and a description of the setting that names neither" \
	python3 - "$here" <<'PY'
import json, os, sys
here = sys.argv[1]
cfg = json.load(open(os.path.join(here, "waterbox.config"), encoding="utf-8"))
enc = [s for s in cfg["settings"] if s["name"] == "textEncoding"]
ok = len(enc) == 1 and enc[0]["options"] == ["auto", "ISO_8859_1", "Shift_JIS", "EUC_KR"] and enc[0]["default"] == "auto"
langs = sorted(f for f in os.listdir(os.path.join(here, "languages")) if f.endswith(".json"))
ok = ok and len(langs) == 26
for f in langs:
    t = json.load(open(os.path.join(here, "languages", f), encoding="utf-8"))["texts"]
    removed = t.get("error.text_encoding_removed", "")
    about = t.get("setting.textencoding.about", "")
    if "%1" not in removed or "GBK" not in removed or "Big5" not in removed or "GBK" in about or "Big5" in about:
        print("wrong:", f)
        ok = False
sys.exit(0 if ok else 1)
PY

# Chinese text as games keep it (chimera#735): written in the classes, in a
# UTF-8 file, with writeUTF, read through a Reader. None of these depends
# on the text encoding, so with the default (ISO_8859_1) it is the text it
# should be, and every character must have a picture in the core's fonts:
# chimera#326's boxes were Simplified characters the Japanese font does not
# have. The text MIDlet checks each character against the box Java draws
# for a character no font has, and says it with a square at the top right:
# green when all is drawn, red when not.
textmidlet="$root/build/tests/midlet/test-text.jar"
text_square() { python3 - "$1" <<'PY' 2>/dev/null
import sys
d = open(sys.argv[1], "rb").read(); nl = d.index(b"\n"); w = int(d[:nl].split()[0]); px = d[nl + 1:]
o = (10 * w + w - 10) * 4
print("%02x%02x%02x" % (px[o + 2], px[o + 1], px[o]))
PY
}
folder text '{}' "$textmidlet"
box text text --frames 60 --report 60 --vid-out "$work/text60.raw"
text_sq="$(text_square "$work/text60.raw")"
check "j2me:chinese-unicode" "Chinese text kept as Unicode (in the classes, UTF-8, writeUTF, read through a Reader) is right with the default text encoding and every character has a picture in the core's fonts: the text MIDlet's square is $text_sq (00ff00 green, ff0000 red)" \
	[ "$text_sq" = 00ff00 ]

# Class.forName on com.sprintpcs.* (chimera#867, upstream freej2me-plus#336):
# some games probe Class.forName("com.sprintpcs.util.System") as an
# anti-emulator check and refuse to start a new game if it succeeds. The
# class-lookup MIDlet checks five squares down the right edge (and an overall
# square at top right): com.sprintpcs.util.System and com.sprintpcs.media.Clip
# via Class.forName throw ClassNotFoundException, while Class.forName on
# java.lang.String and the MIDlet itself, and a direct call to
# com.sprintpcs.util.System.getSystemState, still succeed.
classmidlet="$root/build/tests/midlet/test-classcheck.jar"
class_squares() { python3 - "$1" <<'PY' 2>/dev/null
import sys
d = open(sys.argv[1], "rb").read(); nl = d.index(b"\n"); w = int(d[:nl].split()[0]); px = d[nl + 1:]
names = {(0, 255, 0): "green", (0, 0, 255): "red"}
ys = (10, 30, 50, 70, 90, 110)
out = []
for y in ys:
    o = (y * w + w - 10) * 4
    out.append(names.get((px[o], px[o + 1], px[o + 2]), "%02x%02x%02x" % (px[o + 2], px[o + 1], px[o])))
print("/".join(out))
PY
}
folder classcheck '{}' "$classmidlet"
box classcheck classcheck --frames 60 --report 60 --vid-out "$work/classcheck60.raw"
cc_sq="$(class_squares "$work/classcheck60.raw")"
check "j2me:class-lookup" "Class.forName rejects com.sprintpcs.* with ClassNotFoundException while normal lookups and direct com.sprintpcs.* calls still work (overall/sprint-sys/sprint-clip/string/self/direct: $cc_sq)" \
	[ "$cc_sq" = green/green/green/green/green/green ]

# ------------------------------------------------- settings, lag and the soundfont (chimera#301)
# A frame is lag when the game gave the screen no new picture in it. The
# MIDlet draws, then sleeps 33 ms; since chimera#730 (frames are 1/60 s of
# the clock, and the synthesizer's work counts on it) that is about 15 to
# 20 pictures a second, which come in bursts: in each second, half the
# frames or more have none (measured; why was not traced). A lower frame
# limit gives fewer: at 15 there are 75 pictures in 300 frames and one at
# the start, so at least 224 lag frames. lag <file>: the lag frames at the
# last report.
lag() { stream "$1" | tail -1 | awk '{print $NF}'; }
folder f15 '{"fpsLimit":"15"}' "$midlet"
folder f2 '{"fpsLimit":"2"}' "$midlet"
box f15 f15 --frames 300 --report 30
box f2 f2 --frames 300 --report 30
check "j2me:lag" "a frame with no new picture is lag: in 300 frames, $(lag "$work/idle.out") at Frame Limit 60 (the MIDlet draws about 15 to 20 pictures a second), $(lag "$work/f15.out") at 15, $(lag "$work/f2.out") at 2" \
	cond '[ "$(lag "$work/idle.out")" -ge 100 ] && [ "$(lag "$work/idle.out")" -le 250 ] && [ "$(lag "$work/f15.out")" -ge 224 ] && [ "$(lag "$work/f15.out")" -le 250 ] && [ "$(lag "$work/f2.out")" -ge 280 ] && [ "$(lag "$work/f2.out")" -lt 300 ]'

# the settings FreeJ2ME writes into its own settings file (natively, where
# the files are the work folder's): the project's values, under FreeJ2ME's
# names
if [ -x "$native" ]; then
	folder nset '{"fpsLimit":"7","compatRepaintOnSetCurrent":false,"compatOverridePlatformChecks":false,"m3gPerspectiveCorrection":"on","m3gPerspectiveQuality":"low","dojaVersion":"35","backlightColor":"Violet","fontSizeOffset":"-2","m3gAntiAliasing":"on","m3gBilinearFiltering":"off","m3gDithering":"on","m3gMipmapping":"linear","customTextFont":true}' "$midlet"
	cp "$root/build/rt/lib/fonts/DejaVuSerif-Bold.ttf" "$work/nset/textfont.ttf" 2> /dev/null
	nat nset nset --frames 5
	conf="$(find "$work/nset" -name game.conf | head -1)"
	fjkeys='^(fps|compatrepaintonsetcurrent|compatoverrideplatchecks|m3gperspcorrmode|m3gperspcorrsubfactor|dojaversion|backlightcolor|fontoffset|m3gantialiasmode|m3gbilinearmode|m3gditheringmode|m3gmipmapmode):'
	fjsays() { { grep -E "$fjkeys" "$conf"; grep -E '^textfont:' "$work/nset/freej2me_system/freej2me.conf"; } 2> /dev/null | sort | tr '\n' ' '; }
	check "settings:freej2me" "the project's settings are FreeJ2ME's own: its settings files say $(fjsays)" \
		cond '[ -n "$conf" ] && [ "$(fjsays)" = "backlightcolor:Violet compatoverrideplatchecks:off compatrepaintonsetcurrent:off dojaversion:35 fontoffset:-2 fps:7 m3gantialiasmode:on m3gbilinearmode:off m3gditheringmode:on m3gmipmapmode:linear m3gperspcorrmode:on m3gperspcorrsubfactor:low textfont:Custom " ]'
	# Repaint on MIDP Display setCurrent is on for a new project
	# (chimera#735): the package's default and the core's own. A project
	# made before recorded it off, and the run above, given false, has it off.
	folder ndef '{}' "$midlet"
	nat ndef ndef --frames 5
	dconf="$(find "$work/ndef" -name game.conf | head -1)"
	declared="$(python3 -c 'import json, sys; print(next(s["default"] for s in json.load(open(sys.argv[1]))["settings"] if s["name"] == "compatRepaintOnSetCurrent"))' "$here/waterbox.config")"
	check "settings:repaint-default" "Repaint on MIDP Display setCurrent is on by default: the package says $declared, and with the setting left out FreeJ2ME's settings file says $(grep '^compatrepaintonsetcurrent:' "$dconf" 2> /dev/null)" \
		cond '[ "$declared" = True ] && grep -qx "compatrepaintonsetcurrent:on" "$dconf"'
else
	report "settings:freej2me" SKIP "build/bin/run-native is not built (waterbox/build-native.sh)"
	report "settings:repaint-default" SKIP "build/bin/run-native is not built (waterbox/build-native.sh)"
fi

# the frames with sound in them, and the silent ones after the first
gaps() { python3 - "$1" <<'PY'
import struct, sys
d = open(sys.argv[1], "rb").read()
s = struct.unpack("<%dh" % (len(d) // 2), d)
peaks = [max(abs(v) for v in s[f * 1470:(f + 1) * 1470]) for f in range(len(s) // 1470)]
first = next((i for i, v in enumerate(peaks) if v), len(peaks))
print(sum(1 for v in peaks if v), sum(1 for v in peaks[first:] if not v))
PY
}
# the soundfont: a copy of the sounds Java comes with here, at half the
# volume, so the tune is the same notes and another sound
sf2="$root/build/soundbank/soundbank-emg.sf2"
if [ -f "$sf2" ]; then
	folder sf '{"customSoundfont":true}' "$midlet"
	python3 - "$sf2" "$work/sf/soundfont.sf2" <<'PY'
import struct, sys
d = bytearray(open(sys.argv[1], "rb").read())
def walk(at, end):
    while at + 8 <= end:
        cid, size = d[at:at + 4], struct.unpack_from("<I", d, at + 4)[0]
        if cid == b"LIST":
            walk(at + 12, at + 8 + size)
        elif cid == b"smpl":
            for i in range(at + 8, at + 8 + size - 1, 2):
                struct.pack_into("<h", d, i, struct.unpack_from("<h", d, i)[0] // 2)
        at += 8 + size + (size & 1)
walk(12, len(d))
open(sys.argv[2], "wb").write(d)
PY
	box sf sf --frames 300 --report 30 --state-hash --aud-out "$work/sf.raw"
	box sfrr sf --frames 300 --report 30 --state-hash --rerecord
	folder java '{"sound":"on"}' "$midlet"
	box sfdef java --frames 300 --report 300 --aud-out "$work/sfdef.raw"
	sfg="$(gaps "$work/sf.raw")"; defg="$(gaps "$work/sfdef.raw")"
	check "j2me:soundfont" "with Use custom MIDI soundfont, the tune plays with the project's soundfont: another sound than Java's own, $(echo "$sfg" | awk '{print $1}') of 300 frames with sound and $(echo "$sfg" | awk '{print $2}') silent once it started (Java's own: $(echo "$defg" | awk '{print $1}') and $(echo "$defg" | awk '{print $2}')), and saved and loaded around every frame it is the straight run" \
		cond '[ "$(echo "$sfg" | awk "{print \$2}")" = 0 ] && [ "$(echo "$sfg" | awk "{print \$1}")" -ge 250 ] && ! cmp -s "$work/sf.raw" "$work/sfdef.raw" && same "$work/sf.out" "$work/sfrr.out"'
else
	report "j2me:soundfont" SKIP "build/soundbank/soundbank-emg.sf2 is not built (waterbox/build-java.sh)"
fi

# ------------------------------------------------- GeneralUser GS (chimera#735)
# Sound is "generaluser" for a new project: the MIDI music is played with
# GeneralUser GS, which the package carries. "on", Java's own sounds, is the
# value every project made before recorded, and stays one of the values.
check "package:sound" "Sound offers $(python3 -c 'import json, sys; d = next(s for s in json.load(open(sys.argv[1]))["settings"] if s["name"] == "sound"); print(", ".join(d["options"]), "- default", d["default"])' "$here/waterbox.config"), each with its label, and the runtime has GeneralUser GS 2.0.3" \
	python3 - "$here/waterbox.config" "$root/build/rt/lib/soundfonts/GeneralUser-GS.sf2" "$here/generaluser-gs.sha256" <<'PY'
import hashlib, json, sys
d = next(s for s in json.load(open(sys.argv[1]))["settings"] if s["name"] == "sound")
want = open(sys.argv[3]).read().split()[0]
have = hashlib.sha256(open(sys.argv[2], "rb").read()).hexdigest()
sys.exit(0 if d["options"] == ["generaluser", "on", "off"] and d["default"] == "generaluser"
         and sorted(d.get("optionLabels", {})) == sorted(d["options"]) and have == want else 1)
PY
# the default: the tune plays with GeneralUser GS, another sound than
# Java's own, with no silent frame once it starts, and the same saved and
# loaded around every frame
box gs t --frames 300 --report 30 --state-hash --aud-out "$work/gs.raw"
box gsrr t --frames 300 --report 30 --state-hash --rerecord
folder java '{"sound":"on"}' "$midlet"
box gsjava java --frames 300 --report 30 --aud-out "$work/gsjava.raw"
gsg="$(gaps "$work/gs.raw")"
check "j2me:generaluser" "Sound left at its default plays the tune with GeneralUser GS: another sound than Java's own (Sound \"on\"), $(echo "$gsg" | awk '{print $1}') of 300 frames with sound and $(echo "$gsg" | awk '{print $2}') silent once it started, and saved and loaded around every frame it is the straight run" \
	cond '[ "$(echo "$gsg" | awk "{print \$2}")" = 0 ] && [ "$(echo "$gsg" | awk "{print \$1}")" -ge 250 ] && ! cmp -s "$work/gs.raw" "$work/gsjava.raw" && same "$work/gs.out" "$work/gsrr.out"'

# ------------------------------------------------- MIDP FG/BG, the backlight, the text font and M3G (chimera#721)
# MIDP FG/BG is FreeJ2ME-Plus's "Move App to BG/FG": a press sends the game
# to the background (hideNotify, pauseApp; FreeJ2ME lays a pale veil over
# the screen) and the next brings it back (showNotify, startApp). The
# MIDlet stops drawing while it is in the background, as a game does, and
# then paints four squares at x 192: orange for hideNotify, blue for
# showNotify after it, white for pauseApp and grey for startApp again.
# fgsq <picture>: those squares' colours
fgbg="$(index t 'MIDP FG/BG')"
fgsq() { python3 - "$1" <<'PY'
import sys
d = open(sys.argv[1], "rb").read(); nl = d.index(b"\n"); w = int(d[:nl].split()[0]); px = d[nl + 1:]
names = {(0, 128, 255): "orange", (255, 128, 0): "blue", (255, 255, 255): "white", (128, 128, 128): "grey"}
out = []
for y in (130, 150, 170, 190):
    o = (y + 8) * w * 4 + 200 * 4
    out.append(names.get((px[o], px[o + 1], px[o + 2]), "none"))
print("/".join(out))
PY
}
# veiled <picture>: the background at (60, 160) is the MIDlet's 0x102040 under FreeJ2ME's pale veil
veiled() { python3 - "$1" <<'PY'
import sys
d = open(sys.argv[1], "rb").read(); nl = d.index(b"\n"); w = int(d[:nl].split()[0]); px = d[nl + 1:]
o = (160 * w + 60) * 4
b, g, r = px[o], px[o + 1], px[o + 2]
print("yes" if r > 0x10 + 64 and g > 0x20 + 64 and b > 0x40 + 64 else "no")
PY
}
# lagat <run> <frame>: the lag frames counted by that report, -1 if there is none
lagat() { la="$(stream "$1" | awk -v f="$2" '$2 == f {print $NF}')"; echo "${la:--1}"; }
# the second press at 211, after the 30 frames counted: the MIDlet may draw
# in the very frame it is brought back (it does since chimera#730)
box fgbg t --frames 300 --report 30 --press "$fgbg":150:1 --press "$fgbg":211:1 --vid-out "$work/fgbg-%ld.raw"
box fgidle t --frames 300 --report 30 --vid-out "$work/fgidle-%ld.raw"
box fgheld t --frames 300 --report 30 --press "$fgbg":150:120
fg_hidden=$(( $(lagat "$work/fgbg.out" 210) - $(lagat "$work/fgbg.out" 180) ))
fg_idle=$(( $(lagat "$work/fgidle.out" 210) - $(lagat "$work/fgidle.out" 180) ))
fg_held=$(( $(lagat "$work/fgheld.out" 300) - $(lagat "$work/fgheld.out" 180) ))
check "j2me:fg-bg" "MIDP FG/BG pressed at frame 150 sends the MIDlet to the background (the screen veiled at frame 180: $(veiled "$work/fgbg-180.raw"); $fg_hidden lag frames of 30 from 180 to 210, $fg_idle without it) and pressed at 211 brings it back (squares at 300: $(fgsq "$work/fgbg-300.raw"); none pressed: $(fgsq "$work/fgidle-300.raw")); held for 120 frames it acts once ($fg_held lag frames of 120 from 180 to 300)" \
	cond '[ "$(veiled "$work/fgbg-180.raw")" = yes ] && [ "$(veiled "$work/fgidle-180.raw")" = no ] && [ "$fg_hidden" = 30 ] && [ "$fg_idle" -lt 30 ] && [ "$(fgsq "$work/fgbg-300.raw")" = orange/blue/white/grey ] && [ "$(fgsq "$work/fgidle-300.raw")" = none/none/none/none ] && [ "$fg_held" = 120 ]'

# Backlight Color: FreeJ2ME-Plus ands every pixel of the picture with the
# light's colour (Mobile.lcdMaskColors), so no pixel has a bit the colour
# lacks; the untinted picture has such bits for every colour (its white text)
# tinted <picture> <rrggbb>: the pixels with a bit the colour lacks, and how many colours there are
tinted() { python3 - "$1" "$2" <<'PY'
import sys
d = open(sys.argv[1], "rb").read(); nl = d.index(b"\n"); px = d[nl + 1:]
m = int(sys.argv[2], 16)
mb, mg, mr = 255 & ~(m & 255), 255 & ~((m >> 8) & 255), 255 & ~((m >> 16) & 255)
bad = sum(1 for i in range(0, len(px), 4) if px[i] & mb or px[i + 1] & mg or px[i + 2] & mr)
print(bad, len(set(px[i:i + 3] for i in range(0, len(px), 4))))
PY
}
box bldef t --frames 60 --report 60 --vid-out "$work/bldef.raw"
bl_bad=""; bl_n=0
for c in Green:77EF5A Cyan:5676F6 Orange:EE9930 Violet:C47AFF Red:FF6262; do
	name="${c%%:*}"; mask="${c#*:}"
	folder "bl$name" "{\"backlightColor\":\"$name\"}" "$midlet"
	box "bl$name" "bl$name" --frames 60 --report 60 --vid-out "$work/bl$name.raw"
	got="$(tinted "$work/bl$name.raw" "$mask")"; plain="$(tinted "$work/bldef.raw" "$mask")"
	[ "${got%% *}" = 0 ] && [ "${got##* }" -ge 4 ] && [ "${plain%% *}" -gt 0 ] || bl_bad="$bl_bad $name:$got/$plain"
	bl_n=$((bl_n + 1))
done
folder bldis '{"backlightColor":"Disabled"}' "$midlet"
box bldis bldis --frames 60 --report 60
check "j2me:backlight" "each of the $bl_n backlight colours tints the whole picture: no pixel has a bit the colour lacks, which the untinted picture has; White/Disabled is the picture as it was${bl_bad:+ (wrong:$bl_bad)}" \
	cond '[ "$bl_n" = 5 ] && [ -z "$bl_bad" ] && same_seen "$work/bldef.out" "$work/bldis.out"'

# Font Size Offset and the text font: the MIDlet draws bars as wide as the
# default font is high (row 211) and as the word "Width" is wide (row 219)
# bars <picture>: the two widths
bars() { python3 - "$1" <<'PY'
import sys
d = open(sys.argv[1], "rb").read(); nl = d.index(b"\n"); w = int(d[:nl].split()[0]); px = d[nl + 1:]
def run(y):
    n = 0
    while n < w - 2 and px[(y * w + 2 + n) * 4:(y * w + 2 + n) * 4 + 3] == b"\xff\xff\xff":
        n += 1
    return n
print(run(211), run(219))
PY
}
for o in m4:-4 z:0 p4:4; do
	folder "fs${o%%:*}" "{\"fontSizeOffset\":\"${o#*:}\"}" "$midlet"
	box "fs${o%%:*}" "fs${o%%:*}" --frames 60 --report 60 --vid-out "$work/fs${o%%:*}.raw"
done
read -r fh_m4 fw_m4 <<< "$(bars "$work/fsm4.raw")"; read -r fh_0 fw_0 <<< "$(bars "$work/bldef.raw")"
read -r fh_z fw_z <<< "$(bars "$work/fsz.raw")"; read -r fh_p4 fw_p4 <<< "$(bars "$work/fsp4.raw")"
check "j2me:font-size" "Font Size Offset reaches the game's font: its height $fh_m4, $fh_0 and $fh_p4 pixels and the word 'Width' $fw_m4, $fw_0 and $fw_p4 wide at -4, 0 and +4 (0 given: $fh_z and $fw_z)" \
	cond '[ "$fh_m4" -gt 0 ] && [ "$fh_m4" -lt "$fh_0" ] && [ "$fh_0" -lt "$fh_p4" ] && [ "$fw_m4" -lt "$fw_0" ] && [ "$fw_0" -lt "$fw_p4" ] && [ "$fh_z $fw_z" = "$fh_0 $fw_0" ]'

# Use custom text font, with a font of the runtime's as the project's: DejaVu
# Serif Bold in place of the default DejaVu Sans
tfont="$root/build/rt/lib/fonts/DejaVuSerif-Bold.ttf"
folder tf '{"customTextFont":true}' "$midlet"
cp "$tfont" "$work/tf/textfont.ttf" 2> /dev/null
box tf tf --frames 120 --report 10 --state-hash --vid-out "$work/tf-%ld.raw"
box tfrr tf --frames 120 --report 10 --state-hash --rerecord
read -r th tw <<< "$(bars "$work/tf-60.raw" 2> /dev/null)"
check "j2me:text-font" "with Use custom text font the game's text is the project's font: the word 'Width' is ${tw:-?} pixels wide in DejaVu Serif Bold (${fw_0} in the default font), and saved and loaded around every frame the run is the straight run" \
	cond '[ -n "${tw:-}" ] && [ "$tw" -gt 0 ] && [ "$tw" != "$fw_0" ] && [ "$(lines "$work/tf.out")" = 12 ] && same "$work/tf.out" "$work/tfrr.out"'

# M3G: the MIDlet draws its scene from frame 30 (3 pressed): the left floor
# asks for nothing, the right one for anti-aliasing, dithering, bilinear
# filtering and linear mipmaps. Forcing a thing on changes the left floor;
# forcing it off changes the right one; the app's choice is the default.
# halves <a> <b>: whether the left and right floors differ between two pictures
num3="$(index t 'Num 3')"
halves() { python3 - "$1" "$2" <<'PY'
import sys
def part(p, x0, x1):
    d = open(p, "rb").read(); nl = d.index(b"\n"); w = int(d[:nl].split()[0]); px = d[nl + 1:]
    return b"".join(px[(y * w + x0) * 4:(y * w + x1) * 4] for y in range(232, 320))
a, b = sys.argv[1], sys.argv[2]
print(("same" if part(a, 0, 120) == part(b, 0, 120) else "differs") + "/" + ("same" if part(a, 120, 240) == part(b, 120, 240) else "differs"))
PY
}
# how many colours the floors have: they were drawn
floor_colours() { python3 - "$1" <<'PY'
import sys
d = open(sys.argv[1], "rb").read(); nl = d.index(b"\n"); w = int(d[:nl].split()[0]); px = d[nl + 1:]
print(len(set(px[(y * w + x) * 4:(y * w + x) * 4 + 3] for y in range(232, 320) for x in range(0, 240))))
PY
}
box m3gdef t --frames 120 --report 120 --press "$num3":30:1 --vid-out "$work/m3gdef.raw"
m3g_got=""
m3g_want="m3gAntiAliasing=off:same/differs m3gAntiAliasing=on:differs/same m3gBilinearFiltering=off:same/differs m3gBilinearFiltering=on:differs/same m3gDithering=off:same/differs m3gDithering=on:differs/same m3gMipmapping=off:same/differs m3gMipmapping=nearest:differs/differs m3gMipmapping=linear:differs/same"
for sv in $m3g_want; do
	kv="${sv%%:*}"; n="m3g-${kv%%=*}-${kv#*=}"
	folder "$n" "{\"${kv%%=*}\":\"${kv#*=}\"}" "$midlet"
	box "$n" "$n" --frames 120 --report 120 --press "$num3":30:1 --vid-out "$work/$n.raw"
	m3g_got="$m3g_got $kv:$(halves "$work/m3gdef.raw" "$work/$n.raw" 2> /dev/null)"
done
check "j2me:m3g" "the M3G settings reach FreeJ2ME's 3D renderer ($(floor_colours "$work/m3gdef.raw" 2> /dev/null) colours in the floors): left/right floor against the default at frame 120:$m3g_got" \
	cond '[ "${m3g_got# }" = "$m3g_want" ] && [ "$(floor_colours "$work/m3gdef.raw")" -ge 16 ]'

# The new settings through savestates. Each runs the same inputs three
# times: straight, saved and loaded around every frame ("every frame"), and
# saved at frame 150 and loaded into a new host ("new process"), and the
# test says which of the two left the straight run, at which report and in
# which part. One test a setting, so a failure names it (on aarch64 the
# all-settings test failed in CI while x86-64 passed, chimera#721), then
# all of them at once.
# why <straight> <other>: nothing if two runs' reports and end states are
# the same, else the first report that differs and its parts (picture,
# sound, lag, memory), or "the state at the end"
why() { python3 - "$1" "$2" <<'PY'
import sys
def rows(p):
    try:
        return [l.split() for l in open(p) if l.startswith(("frame", "state"))]
    except OSError:
        return []
a, b = rows(sys.argv[1]), rows(sys.argv[2])
if not a or not b:
    print("gave no reports")
    sys.exit()
for x, y in zip(a, b):
    if x == y:
        continue
    if x[0] == "frame" and y[0] == "frame" and len(x) == len(y) == 12:
        # frame N ram R vid WxH V aud n A lag L
        parts = [name for name, i in (("picture size", 5), ("picture", 6), ("sound", 9), ("lag", 11), ("memory", 3)) if x[i] != y[i]]
        print("differs from report %s (%s)" % (x[1], ", ".join(parts)))
    elif x[0] == "state" and y[0] == "state" and x[3:] != y[3:]:
        print("differs in the state at the end (%s bytes against %s)" % (x[3], y[3]))
    else:
        print("differs in the state at the end")
    sys.exit()
if len(a) != len(b):
    print("stopped early (%d lines of reports and state, not %d)" % (len(b), len(a)))
PY
}
# where_states <straight> <every frame> <new process>: for a run whose
# state at the end differs from the straight run's, where in the state
# (tests/state-diff.py: the memory, at which address and in what, or the
# threads, the floating-point words, the open files); the states go after
# where_states <straight> <every frame> <new process> <folder> <the runs'
# options>: and for memory that differs, which of the guest's mappings it
# is in (the straight run again with miniBox's trace of the guest's system
# calls: the mmap that made it, its size, and the thread created next)
where_states() {
	ws_a="$1"; ws_folder="$4"; ws_addrs=""
	for ws in "$2:saved and loaded around every frame" "$3:saved at frame 150 and loaded into a new host"; do
		ws_run="${ws%%:*}"
		if [ -n "$(why "$work/$ws_a.out" "$work/$ws_run.out")" ] && [ -f "$work/$ws_a.state" ] && [ -f "$work/$ws_run.state" ]; then
			echo "    ${ws#*:}, where its state at the end differs from the straight run's:"
			python3 "$root/tests/state-diff.py" "$work/$ws_a.state" "$work/$ws_run.state" "$core" "$here/waterbox.config" 2>&1 | sed 's/^/      /'
			ws_addrs="$ws_addrs $(python3 "$root/tests/state-diff.py" --addresses "$work/$ws_a.state" "$work/$ws_run.state" "$core" "$here/waterbox.config" 2> /dev/null | head -3 | tr '\n' ' ')"
		fi
	done
	rm -f "$work/$1.state" "$work/$2.state" "$work/$3.state"
	shift 4
	[ -n "${ws_addrs// /}" ] || return 0
	MINIBOX_TRACE_SYSCALLS=1 "$runwbx" "$core" "$work/$ws_folder" "$@" > /dev/null 2> "$work/$ws_a.trace"
	python3 - "$work/$ws_a.trace" $ws_addrs <<'PY' | sed 's/^/    /'
import re, sys
maps, line = [], 0
for l in open(sys.argv[1], errors="replace"):
    m = re.match(r"\[syscall\] (\d+) \((\w+), (\w+), (\w+)\) -> (\w+)", l)
    if not m:
        continue
    line += 1
    nr, a1, a2, a3, res = m.groups()
    if nr == "9" and not res.startswith("ERR"):
        maps.append([line, int(res, 16), int(a2, 16), int(a3, 16), int(a1, 16), None])
    elif nr == "2000" and not res.startswith("ERR"):
        # the waterbox clone: the thread it made has the tid it returns, and
        # its stack is the reservation made last before it
        last = [mp for mp in maps if mp[4] == 0]
        if last and last[-1][5] is None:
            last[-1][5] = int(res, 16)
print("the guest's mappings, from a straight run traced (%d system calls, %d mmaps):" % (line, len(maps)))
for a in dict.fromkeys(sys.argv[2:]):
    x = int(a, 16)
    hits = [mp for mp in maps if mp[1] <= x < mp[1] + mp[2]]
    if not hits:
        print("  %s: in no mapping the guest asked for" % a)
        continue
    own = [mp for mp in hits if mp[4] == 0] or hits
    mp = own[-1]
    same = [q for q in maps if q[2] == mp[2] and q[4] == 0]
    print("  %s: +%#x into the mmap of %#x bytes at %#x (system call %d, protection %d), number %d of the %d reservations of that size%s" % (
        a, x - mp[1], mp[2], mp[1], mp[0], mp[3], same.index(mp) + 1 if mp in same else 0, len(same),
        ", the one before the thread with tid %d was made" % mp[5] if mp[5] is not None else ""))
PY
}
st_play="--frames 300 --report 10 --press $right:60:30 --press $fire:70:1"
# states_leg <test> <what> <settings> <font|-> [more presses]
states_leg() {
	sl_name="$1"; sl_what="$2"; sl_set="$3"; sl_font="$4"; shift 4
	folder "st-$sl_name" "$sl_set" "$midlet"
	[ "$sl_font" = font ] && cp "$tfont" "$work/st-$sl_name/textfont.ttf" 2> /dev/null
	# shellcheck disable=SC2086
	box "st-$sl_name" "st-$sl_name" $st_play "$@" --state-out "$work/st-$sl_name.state"
	# shellcheck disable=SC2086
	box "st-$sl_name-rr" "st-$sl_name" $st_play "$@" --state-out "$work/st-$sl_name-rr.state" --rerecord
	# shellcheck disable=SC2086
	box "st-$sl_name-ss" "st-$sl_name" $st_play "$@" --state-out "$work/st-$sl_name-ss.state" --session
	sl_rr="$(why "$work/st-$sl_name.out" "$work/st-$sl_name-rr.out")"
	sl_ss="$(why "$work/st-$sl_name.out" "$work/st-$sl_name-ss.out")"
	sl_lines="$(lines "$work/st-$sl_name.out")"
	check "states:$sl_name" "$sl_what, the run is the straight run (every report and the state at the end, $(pictures "$work/st-$sl_name.out") pictures in $sl_lines reports) saved and loaded around every frame: ${sl_rr:-the same}; and saved at frame 150 and loaded into a new host: ${sl_ss:-the same}" \
		cond '[ "$sl_lines" = 30 ] && [ -z "$sl_rr" ] && [ -z "$sl_ss" ]'
	# shellcheck disable=SC2086
	where_states "st-$sl_name" "st-$sl_name-rr" "st-$sl_name-ss" "st-$sl_name" $st_play "$@"
}
states_leg backlight "With Backlight Color Orange" '{"backlightColor":"Orange"}' -
states_leg font-size "With Font Size Offset +3" '{"fontSizeOffset":"3"}' -
states_leg text-font "With Use custom text font (DejaVu Serif Bold)" '{"customTextFont":true}' font
states_leg m3g-scene "With the MIDlet's 3D scene on (3 at frame 30) and the M3G settings at their defaults" '{}' - --press "$num3":30:1
states_leg m3g-aa "With the 3D scene and M3G Anti-Aliasing Force-Enabled" '{"m3gAntiAliasing":"on"}' - --press "$num3":30:1
states_leg m3g-bilinear "With the 3D scene and M3G Bilinear Filtering Force-Enabled" '{"m3gBilinearFiltering":"on"}' - --press "$num3":30:1
states_leg m3g-dithering "With the 3D scene and M3G Dithering Force-Enabled" '{"m3gDithering":"on"}' - --press "$num3":30:1
states_leg m3g-mipmap "With the 3D scene and M3G Mipmapping Force-Nearest" '{"m3gMipmapping":"nearest"}' - --press "$num3":30:1
states_leg fg-bg "With MIDP FG/BG held from frame 140 to 159 (across the new host at 150) and pressed again at 200" '{}' - --press "$fgbg":140:20 --press "$fgbg":200:1

# An instrument of GeneralUser GS is made the first time a note asks for
# it (java-gs/, gs.jar), at a point the machine's clock decides, and lives
# in the Java heap, so a savestate carries it. The tempo MIDlet's second
# tune (Num 3 at frame 200) plays an organ and drums the first tune never
# used: saved at frame 150, before they were made, and loaded into a new
# host, and saved and loaded around every frame, the run is the straight
# run - its sound included.
folder gsst '{}' "$tempo"
gsst_play="--frames 300 --report 10 --press $(index t 'Num 3'):200:1"
# shellcheck disable=SC2086
box gsst gsst $gsst_play --state-hash --aud-out "$work/gsst.raw"
# shellcheck disable=SC2086
box gsst-rr gsst $gsst_play --state-hash --rerecord
# shellcheck disable=SC2086
box gsst-ss gsst $gsst_play --state-hash --session
# shellcheck disable=SC2086
box gsst-one gsst --frames 300 --report 10 --aud-out "$work/gsst-one.raw"
gs_rr="$(why "$work/gsst.out" "$work/gsst-rr.out")"; gs_ss="$(why "$work/gsst.out" "$work/gsst-ss.out")"
check "states:generaluser" "GeneralUser GS's instruments made on first use: the second tune from frame 200 (another sound than without it: $(cmp -s "$work/gsst.raw" "$work/gsst-one.raw" && echo no || echo yes)) is the straight run's saved at frame 150 and loaded into a new host: ${gs_ss:-the same}; saved and loaded around every frame: ${gs_rr:-the same}" \
	cond '[ "$(lines "$work/gsst.out")" = 30 ] && [ -z "$gs_rr" ] && [ -z "$gs_ss" ] && ! cmp -s "$work/gsst.raw" "$work/gsst-one.raw"'
# GeneralUser GS as a project's own soundfont: with Sound "generaluser" it
# is made an instrument at a time too, and fits. (With Sound "on" a
# soundfont is made whole, as before, in 64 MB: GeneralUser GS does not fit.)
folder gscust '{"customSoundfont":true}' "$midlet"
cp "$root/extern/generaluser-gs/GeneralUser-GS.sf2" "$work/gscust/soundfont.sf2" 2> /dev/null
box gscust gscust --frames 300 --report 30
check "j2me:large-soundfont" "GeneralUser GS given as the project's own soundfont starts and plays: $(lines "$work/gscust.out") reports, $(sounds "$work/gscust.out") different sounds in them" \
	cond '[ "$(lines "$work/gscust.out")" = 10 ] && [ "$(sounds "$work/gscust.out")" -ge 8 ]'

# all of them at once, with MIDP FG/BG held across frame 150 (where the
# session run moves to a new host): the same machine through savestates
folder all '{"backlightColor":"Orange","fontSizeOffset":"3","customTextFont":true,"m3gAntiAliasing":"on","m3gBilinearFiltering":"on","m3gDithering":"on","m3gMipmapping":"nearest"}' "$midlet"
cp "$tfont" "$work/all/textfont.ttf" 2> /dev/null
all="--frames 300 --report 10 --press $num3:30:1 --press $right:60:30 --press $fire:70:1 --press $fgbg:140:20 --press $fgbg:200:1"
# shellcheck disable=SC2086
box alla all $all --state-out "$work/alla.state"
# shellcheck disable=SC2086
box allrr all $all --state-out "$work/allrr.state" --rerecord
# shellcheck disable=SC2086
box allss all $all --state-out "$work/allss.state" --session
all_rr="$(why "$work/alla.out" "$work/allrr.out")"; all_ss="$(why "$work/alla.out" "$work/allss.out")"
check "settings:states" "with every new setting changed, the 3D scene on and MIDP FG/BG held across frame 150, the run is the straight run (every report and the state at the end, $(pictures "$work/alla.out") pictures in 30 reports) saved and loaded around every frame: ${all_rr:-the same}; and saved at frame 150 and loaded into a new host: ${all_ss:-the same}" \
	cond '[ "$(lines "$work/alla.out")" = 30 ] && [ "$(pictures "$work/alla.out")" -ge 10 ] && [ -z "$all_rr" ] && [ -z "$all_ss" ]'
# shellcheck disable=SC2086
where_states alla allrr allss all $all

# ------------------------------------------------- save data and memory
# the MIDlet saves its score in a record store every 30 of its frames, and
# shows at start the score a saved game left
mkdir -p "$work/saved" "$work/again"
box sd t --frames 120 --report 120 --savedata-out "$work/saved"
check "save:export" "Export Save Data gives the MIDlet's record store: $(cd "$work/saved" && find . -type f | sort | tr '\n' ' ')" \
	cond '[ "$(cd "$work/saved" && find rms/Test -name "*.rms" | wc -l)" = 1 ] && [ "$(cd "$work/saved" && find rms/Test -type f | wc -l)" -ge 2 ]'
zipup() { python3 - "$1" "$2" <<'PY'
import os, sys, zipfile
out, root = sys.argv[1], sys.argv[2]
with zipfile.ZipFile(out, "w") as z:
    for d, _, fs in sorted(os.walk(root)):
        for f in sorted(fs):
            p = os.path.join(d, f)
            z.write(p, os.path.relpath(p, root).replace(os.sep, "/"))
PY
}
zipup "$work/save.zip" "$work/saved"
folder ld '{}' "$midlet"
cp "$work/save.zip" "$work/ld/"
printf '{"game":["%s"],"savedata":["save.zip"]}' "$(basename "$midlet")" > "$work/ld/slots"
box ld ld --frames 20 --report 20 --savedata-out "$work/again"
box nold t --frames 20 --report 20
# 20 frames is before the MIDlet's first save: the store it exports then can
# only be the one the project brought
check "save:import" "a project started from that save data has the record store from frame 1 ($(cd "$work/again" && find . -type f | wc -l) files, the same as exported) and shows the score it saved (the picture differs from a start with none)" \
	cond '! same "$work/ld.out" "$work/nold.out" && [ "$(lines "$work/ld.out")" = 1 ] && [ "$(cd "$work/again" && find rms/Test -type f 2>/dev/null | wc -l)" -ge 2 ] && diff -r "$work/saved" "$work/again" > /dev/null'
mkdir -p "$work/other/rms/Another Game"
cp "$work/saved/rms/Test/"* "$work/other/rms/Another Game/"
zipup "$work/other.zip" "$work/other"
folder og '{}' "$midlet"
cp "$work/other.zip" "$work/og/"
printf '{"game":["%s"],"savedata":["other.zip"]}' "$(basename "$midlet")" > "$work/og/slots"
box og og --frames 1
check "save:refused" "save data of another game is refused, and says so" grep -q "Init failed.*error.save_other_game" "$work/og.out" "$work/og.err"
# FreeJ2ME-Plus 1.53 keeps a game's record stores under its suite name with
# \ / : * ? " < > | made _ (RecordStore.cleanDirName). The same MIDlet named
# "Test/Two?" saves under rms/Test_Two_; a project starts from that save
# data, and from save data an earlier core exported under the name as it was
named="$root/build/tests/midlet/test-midlet-named.jar"
folder nm '{}' "$named"
mkdir -p "$work/nmsaved" "$work/nmagain" "$work/nmagain2" "$work/nmold/rms/Test/Two?"
box nmsd nm --frames 120 --report 120 --savedata-out "$work/nmsaved"
zipup "$work/nm.zip" "$work/nmsaved"
cp "$work/nmsaved/rms/Test_Two_/"* "$work/nmold/rms/Test/Two?/" 2> /dev/null
zipup "$work/nmold.zip" "$work/nmold"
for z in nm nmold; do
	folder "ld$z" '{}' "$named"
	cp "$work/$z.zip" "$work/ld$z/"
	printf '{"game":["%s"],"savedata":["%s.zip"]}' "$(basename "$named")" "$z" > "$work/ld$z/slots"
done
box ldnm ldnm --frames 20 --report 20 --savedata-out "$work/nmagain"
box ldnmold ldnmold --frames 20 --report 20 --savedata-out "$work/nmagain2"
box nmno nm --frames 20 --report 20
check "save:clean-name" "a MIDlet named 'Test/Two?' keeps its record store under rms/Test_Two_ ($(cd "$work/nmsaved" && find . -type f | sort | tr '\n' ' ')), and a project starts from that save data and from save data under the name as it was (rms/Test/Two?/): the store is there from frame 1 and the picture shows the saved score" \
	cond '[ "$(cd "$work/nmsaved" && find rms/Test_Two_ -type f | wc -l)" -ge 2 ] && diff -r "$work/nmsaved" "$work/nmagain" > /dev/null && diff -r "$work/nmsaved" "$work/nmagain2" > /dev/null && ! same_seen "$work/ldnm.out" "$work/nmno.out" && same_seen "$work/ldnm.out" "$work/ldnmold.out"'

# RAM Search's way: the square's x is 100 before Right is held and the same
# number after it is let go; exactly one place in the heap is (128 MB with
# Sound "generaluser", the default since chimera#735; 64 MB with "on")
for n in 50 95 120; do
	box heap$n t --frames $n --report $n --press "$right":60:30 --dump-domain "Java Heap" "$work/heap$n.bin"
done
found="$(python3 - "$work/heap50.bin" "$work/heap95.bin" "$work/heap120.bin" <<'PY' 2>/dev/null
import struct, sys
a, b, c = (open(p, "rb").read() for p in sys.argv[1:4])
n = len(a) // 4
A, B, C = (struct.unpack("<%di" % n, x) for x in (a, b, c))
hits = [i for i in range(n) if A[i] == 100 and B[i] == C[i] and 100 < B[i] < 240 and (B[i] - 100) % 3 == 0]
print("%d %d %s" % (len(a), len(hits), B[hits[0]] if len(hits) == 1 else "-"))
PY
)"
check "memory:heap" "the Java Heap memory domain ($(echo "$found" | awk '{print $1}') bytes) holds the square's x: $(echo "$found" | awk '{print $2}') place(s) went from 100 to $(echo "$found" | awk '{print $3}') and stayed" \
	cond '[ "$(echo "$found" | awk "{print \$1}")" = 134217728 ] && [ "$(echo "$found" | awk "{print \$2}")" = 1 ]'
box look10 t --frames 300 --report 10
check "memory:looking" "reading the memory three times as often (every 10 frames, not 30) leaves the machine as it was: the reports at frames 30, 60 ... are the same" \
	cond '[ "$(stream "$work/look10.out" | awk "\$2 % 30 == 0")" = "$(stream "$work/idle.out")" ]'

# ------------------------------------------------- the same machine every time
play="--frames 300 --report 10 --press $right:60:30 --press $fire:70:1 --press $num5:100:1 --press $touch:120:5 --axis 0:16384:120:5 --axis 1:16384:120:5"
# shellcheck disable=SC2086
box a t $play --state-hash
# shellcheck disable=SC2086
box b t $play --state-hash
check "box:again" "two runs with keys, a touch and sound end in the same machine: the same 30 reports and the same state ($(awk '/^state/{print $4}' "$work/a.out") bytes)" \
	cond 'same "$work/a.out" "$work/b.out" && grep -q "^state" "$work/a.out" && [ "$(lines "$work/a.out")" = 30 ]'
# shellcheck disable=SC2086
box rr t $play --state-hash --rerecord
check "box:rerecord" "saved and loaded around every frame, the run is the straight run: every report and the state at the end" \
	same "$work/a.out" "$work/rr.out"
# shellcheck disable=SC2086
box ss t $play --state-hash --session
check "box:session" "saved at frame 150 and loaded into a new host, the run is the straight run: every report and the state at the end" \
	same "$work/a.out" "$work/ss.out"
# shellcheck disable=SC2086
box sv t $play --save-at 150 "$work/at150.state"
# shellcheck disable=SC2086
box rs t $play --resume "$work/at150.state" 150 --state-hash
# the runner counts lag frames from its own start, so the resumed run's
# count is compared as the frames since 150 (a frame with no new picture is
# lag)
awk '$1 == "state" || ($1 == "frame" && $2 > 150)' "$work/a.out" | sed 's/ lag [0-9]*$//' > "$work/a-after150.out"
sed 's/ lag [0-9]*$//' "$work/rs.out" > "$work/rs-nolag.out"
lag150="$(stream "$work/a.out" | awk '$2 == 150 {print $NF}')"
check "box:resume" "a state written to a file before frame 150 and loaded by another process: the reports from there, the lag frames since ($(lag "$work/rs.out")) and the state at the end are the straight run's" \
	cond '[ "$(lines "$work/rs.out")" = 15 ] && same "$work/a-after150.out" "$work/rs-nolag.out" && [ "$(lag "$work/rs.out")" = "$(( $(lag "$work/a.out") - lag150 ))" ]'
box rw t --frames 300 --report 5 --press "$right":60:30 --press "$fire":70:1 --rewind
check "box:rewind" "a state kept at frame 150 and loaded at 225: the frames after the load repeat those after the save" \
	repeats "$work/rw.out" 150 225 75 5

# ------------------------------------------------- games, where they are
# Commercial games are not in the repository; these run where
# tests/games-local holds the named files (GAMES_DIR names another folder),
# and say SKIP where it does not. Each is named and checked by its SHA-1.
games="${GAMES_DIR:-$root/tests/games-local}"
game() { # <file> <sha1>: the game's path, or nothing if it is not there as named
	[ -f "$games/$1" ] && [ "$(sha1sum < "$games/$1" | cut -c1-40)" = "$2" ] && echo "$games/$1"
}
for g in "Angry_Birds.jar 4cbb0ee80a3801fef8dcf0fdfda4489662fea9e0 angry-birds" \
	"BaldursGate.jar 85d26a4e06ba1c9f4545c78ee0e186ef72e1422e baldurs-gate" \
	"Cars2.jar 1ed2c3495846bc7c404089dbc03d309d77f34d9b cars-2" \
	"GameofLife.jar 5304706d7495deb6e60a1c2b21d41cd953dbd576 game-of-life"; do
	gfile="${g%% *}"; rest="${g#* }"; gsha="${rest%% *}"; gname="${rest#* }"
	f="$(game "$gfile" "$gsha")"
	if [ -n "$f" ]; then
		folder "$gname" '{}' "$f"
		# (frames 1.1 times what they were before chimera#730, when a frame
		# was about a tenth longer than 1/60 s of the game's clock)
		box "$gname" "$gname" --frames 990 --report 165 --press "$fire":330:3 --press "$fire":495:3 --press "$fire":660:3 --press "$fire":825:3
		gout="$work/$gname.out"
		check "game:$gname" "$gfile starts and draws: $(lines "$gout") reports in 990 frames, $(pictures "$gout") different pictures" \
			cond '[ "$(lines "$gout")" = 6 ] && [ "$(pictures "$gout")" -ge 4 ]'
	else
		report "game:$gname" SKIP "$gfile (sha1 $gsha) is not in $games"
	fi
done
f="$(game Doom.jar 7955b75a4bfd83593938fcf3006a9fa220909666)"
if [ -n "$f" ]; then
	folder doom '{}' "$f"
	# Fire answers its sound question, starts a game and turns its pages
	# (frames 1.1 times what they were before chimera#730)
	doom="--frames 1980 --report 33 --press $fire:1056:3 --press $fire:1320:3 --press $fire:1485:3 --press $fire:1650:3"
	# shellcheck disable=SC2086
	box doom-a doom $doom --state-hash
	# shellcheck disable=SC2086
	box doom-rr doom $doom --state-hash --rerecord
	check "game:doom-rpg" "Doom RPG (Doom.jar) starts and plays its music once sound is chosen ($(pictures "$work/doom-a.out") pictures, $(sounds "$work/doom-a.out") sounds in 60 reports), and saved and loaded around every one of 1980 frames it is the straight run: every report and the state at the end" \
		cond '[ "$(lines "$work/doom-a.out")" = 60 ] && [ "$(pictures "$work/doom-a.out")" -ge 10 ] && [ "$(sounds "$work/doom-a.out")" -ge 10 ] && same "$work/doom-a.out" "$work/doom-rr.out"'
else
	report "game:doom-rpg" SKIP "Doom.jar (sha1 7955b75a4bfd83593938fcf3006a9fa220909666) is not in $games"
fi

# ------------------------------------------------- refusals
folder none '{}'
box none none --frames 1
check "refused:no-game" "a machine with no game is refused, and says so" grep -q "Init failed.*error.no_game$" "$work/none.out" "$work/none.err"

folder nosf '{"customSoundfont":true}' "$midlet"
box nosf nosf --frames 1
check "refused:no-soundfont" "Use custom MIDI soundfont with no soundfont is refused, and says so" grep -q "Init failed.*error.soundfont_missing" "$work/nosf.out" "$work/nosf.err"
folder badsf '{"customSoundfont":true}' "$midlet"
head -c 4096 /dev/zero > "$work/badsf/soundfont.sf2"
box badsf badsf --frames 1
check "refused:bad-soundfont" "a soundfont that is not a SoundFont 2 file is refused, and says so" grep -q "Init failed.*error.soundfont_unreadable" "$work/badsf.out" "$work/badsf.err"
folder fps1 '{"fpsLimit":"1"}' "$midlet"
box fps1 fps1 --frames 1
check "refused:frame-limit" "a frame limit outside 2 to 80 is refused, and says so" grep -q "Init failed.*error.frame_limit.1" "$work/fps1.out" "$work/fps1.err"
folder notf '{"customTextFont":true}' "$midlet"
box notf notf --frames 1
check "refused:no-textfont" "Use custom text font with no font is refused, and says so" grep -q "Init failed.*error.textfont_missing" "$work/notf.out" "$work/notf.err"
folder badtf '{"customTextFont":true}' "$midlet"
head -c 4096 /dev/zero > "$work/badtf/textfont.ttf"
box badtf badtf --frames 1
check "refused:bad-textfont" "a text font that is not a TrueType font is refused, and says so (FreeJ2ME would go on with its own)" grep -q "Init failed.*error.textfont_unreadable" "$work/badtf.out" "$work/badtf.err"
folder badset '{"backlightColor":"Blue"}' "$midlet"
box badset badset --frames 1
check "refused:setting-value" "a value a setting does not have (Backlight Color 'Blue') is refused, and says so" grep -q "Init failed.*error.setting_value.backlightColor.Blue" "$work/badset.out" "$work/badset.err"

# ------------------------------------------------- the native runner
if [ -x "$native" ]; then
	nat nat t --frames 300 --report 30
	# natively the synthesizer renders on the host's clock: on a slow
	# machine it falls behind and some frames are silent, so sound is only
	# asked to play at all
	check "native:runs" "the native runner runs the MIDlet too: $(lines "$work/nat.out") reports, $(pictures "$work/nat.out") different pictures, $(sounds "$work/nat.out") different sounds (not compared with the sandbox: see the top of this script)" \
		cond '[ "$(lines "$work/nat.out")" = 10 ] && [ "$(pictures "$work/nat.out")" -ge 9 ] && [ "$(sounds "$work/nat.out")" -ge 2 ]'
else
	report "native:runs" SKIP "build/bin/run-native is not built (waterbox/build-native.sh)"
fi

# ------------------------------------------------- Chimera's engine
runner="$chimera_root/build/dll/chimera-run"
package="$chimera_root/build/Cores/freej2me.chimeraCore"
if [ -n "$chimera_root" ] && [ -x "$runner" ] && [ -f "$package" ]; then
	mkdir -p "$work/proj"
	cp "$midlet" "$work/proj/"
	# a project's row N is the runner's frame N + 1
	python3 "$root/tests/make-project.py" "$package" "$work/proj/test.chimeraProject" 200 \
		"press=Right:59:30" "press=Fire:69:1" panel="$work/panel.out" -- game="$work/proj/$(basename "$midlet")" > /dev/null
	"$runner" --project "$work/proj/test.chimeraProject" "$package" --files "$work/proj" --frames 200 \
		--screenshot 120="$work/engine.tga" > "$work/engine.log" 2>&1
	box eng t --frames 121 --report 121 --press "$right":60:30 --press "$fire":70:1 --vid-out "$work/eng.raw"
	check "engine:boot" "a project of the test MIDlet with presses plays in Chimera's headless runner to the sandbox runner's picture at frame 121" \
		python3 - "$work/engine.tga" "$work/eng.raw" <<'PY'
import struct, sys
d = open(sys.argv[1], "rb").read()
w, h = struct.unpack("<HH", d[12:16])
px = d[18 + d[0]:]
rows = [px[y * w * 4:(y + 1) * w * 4] for y in range(h)]
if not d[17] & 0x20:
    rows = rows[::-1]
r = open(sys.argv[2], "rb").read()
nl = r.index(b"\n")
sys.exit(0 if r[:nl].split() == [str(w).encode(), str(h).encode()] and b"".join(rows) == r[nl + 1:] else 1)
PY
	# a Turbo seek runs frames without drawing them and stores states on the
	# way: each must be the same bytes as a state stored after the same frames
	# drawn (Chimera's turbo states check)
	"$runner" --project "$work/proj/test.chimeraProject" "$package" --files "$work/proj" \
		--check-turbo-states 100,150,200 > "$work/turbo.log" 2>&1
	turbo_rc=$?
	check "engine:turbo-states" "states stored at frames 100, 150 and 200 of the test MIDlet's project, after its picture changed, are the same bytes drawn or not: $(sed -n 's/^turbo-states frame \([0-9]*\): \(the same\|differs\).*/\1 \2/p' "$work/turbo.log" | paste -sd, -)" \
		cond '[ $turbo_rc = 0 ] && [ "$(grep -c ": the same" "$work/turbo.log")" = 3 ]'
	# --state makes the loaded machine the one the movie starts from: the
	# rest of the run is a project of its own, from row 0
	python3 "$root/tests/make-project.py" "$package" "$work/proj/long.chimeraProject" 300 \
		"press=Right:59:30" "press=Fire:69:1" panel="$work/panel.out" -- game="$work/proj/$(basename "$midlet")" > /dev/null
	python3 "$root/tests/make-project.py" "$package" "$work/proj/rest.chimeraProject" 150 \
		panel="$work/panel.out" -- game="$work/proj/$(basename "$midlet")" > /dev/null
	"$runner" --project "$work/proj/long.chimeraProject" "$package" --files "$work/proj" --frames 300 \
		--save-state 150="$work/proj/at150.state" --screenshot 291="$work/straight291.tga" --screenshot 299="$work/straight299.tga" > "$work/engine2.log" 2>&1
	"$runner" --project "$work/proj/rest.chimeraProject" "$package" --files "$work/proj" --state "$work/proj/at150.state" --frames 150 \
		--screenshot 140="$work/resumed140.tga" --screenshot 148="$work/resumed148.tga" > "$work/engine3.log" 2>&1
	check "engine:resume" "a state Chimera's headless runner saved at frame 150, loaded by another run of it: frames 140 and 148 after the load are the straight run's frames 291 and 299" \
		cond 'cmp -s "$work/resumed140.tga" "$work/straight291.tga" && cmp -s "$work/resumed148.tga" "$work/straight299.tga" && ! cmp -s "$work/straight291.tga" "$work/straight299.tga"'
	# A screen bigger than the 240x320 the package once declared was cut to
	# its top-left 240x320 in Chimera (chimera#303: EDGE EX at 360x640 showed
	# a quarter of itself). The picture must be the phone's whole screen, the
	# sandbox runner's own at frame 121.
	folder big '{"screenSize":"360x640"}' "$midlet"
	python3 "$root/tests/make-project.py" "$package" "$work/proj/big.chimeraProject" 130 screenSize=360x640 \
		"press=Right:59:30" panel="$work/panel.out" -- game="$work/proj/$(basename "$midlet")" > /dev/null
	"$runner" --project "$work/proj/big.chimeraProject" "$package" --files "$work/proj" --frames 130 \
		--screenshot 120="$work/big.tga" > "$work/big-engine.log" 2>&1
	box bigb big --frames 121 --report 121 --press "$right":60:30 --vid-out "$work/big.raw"
	check "engine:screen-size" "at Screen Size 360x640 Chimera's picture is the whole 360x640 screen, the sandbox runner's own at frame 121" \
		python3 - "$work/big.tga" "$work/big.raw" <<'PY'
import struct, sys
d = open(sys.argv[1], "rb").read()
w, h = struct.unpack("<HH", d[12:16])
px = d[18 + d[0]:]
rows = [px[y * w * 4:(y + 1) * w * 4] for y in range(h)]
if not d[17] & 0x20:
    rows = rows[::-1]
r = open(sys.argv[2], "rb").read()
nl = r.index(b"\n")
sys.exit(0 if (w, h) == (360, 640) and r[:nl].split() == [b"360", b"640"] and b"".join(rows) == r[nl + 1:] else 1)
PY
	# The largest screen turned (chimera#684, chimera#685): at Screen Size
	# 854x480 and Screen Rotation 90, Chimera's picture is the whole 480x854
	# picture, the sandbox runner's own at frame 121. With the room of
	# 800x800 the package declared before, its rows were cut.
	folder bigrot '{"screenSize":"854x480","rotation":"90"}' "$midlet"
	python3 "$root/tests/make-project.py" "$package" "$work/proj/bigrot.chimeraProject" 130 screenSize=854x480 rotation=90 \
		"press=Right:59:30" panel="$work/panel.out" -- game="$work/proj/$(basename "$midlet")" > /dev/null
	"$runner" --project "$work/proj/bigrot.chimeraProject" "$package" --files "$work/proj" --frames 130 \
		--screenshot 120="$work/bigrot.tga" > "$work/bigrot-engine.log" 2>&1
	box bigrotb bigrot --frames 121 --report 121 --press "$right":60:30 --vid-out "$work/bigrot.raw"
	check "engine:rotation" "at Screen Size 854x480 turned 90 degrees, Chimera's picture is the whole 480x854 picture, the sandbox runner's own at frame 121" \
		python3 - "$work/bigrot.tga" "$work/bigrot.raw" <<'PY'
import struct, sys
try:
    d = open(sys.argv[1], "rb").read()
except OSError:
    sys.exit(1)
w, h = struct.unpack("<HH", d[12:16])
px = d[18 + d[0]:]
rows = [px[y * w * 4:(y + 1) * w * 4] for y in range(h)]
if not d[17] & 0x20:
    rows = rows[::-1]
r = open(sys.argv[2], "rb").read()
nl = r.index(b"\n")
sys.exit(0 if (w, h) == (480, 854) and r[:nl].split() == [b"480", b"854"] and b"".join(rows) == r[nl + 1:] else 1)
PY
	# the soundfont as the project's firmware: Chimera mounts it under its id
	# and the machine is the sandbox runner's with the same file (without the
	# file the core refuses to start, and there is no picture)
	if [ -f "$work/sf/soundfont.sf2" ]; then
		mkdir -p "$work/projsf"
		cp "$midlet" "$work/projsf/"
		python3 "$root/tests/make-project.py" "$package" "$work/projsf/sf.chimeraProject" 200 \
			customSoundfont=true firmware=soundfont.sf2="$work/sf/soundfont.sf2" panel="$work/panel.out" \
			-- game="$work/projsf/$(basename "$midlet")" > /dev/null
		"$runner" --project "$work/projsf/sf.chimeraProject" "$package" --files "$work/projsf" \
			--firmware soundfont.sf2="$work/sf/soundfont.sf2" --frames 200 --screenshot 120="$work/enginesf.tga" > "$work/enginesf.log" 2>&1
		box engsf sf --frames 121 --report 121 --vid-out "$work/engsf.raw"
		check "engine:soundfont" "a project with Use custom MIDI soundfont and the soundfont as its firmware plays in Chimera's headless runner to the sandbox runner's picture at frame 121" \
			python3 - "$work/enginesf.tga" "$work/engsf.raw" <<'PY'
import struct, sys
try:
    d = open(sys.argv[1], "rb").read()
except OSError:
    sys.exit(1)
w, h = struct.unpack("<HH", d[12:16])
px = d[18 + d[0]:]
rows = [px[y * w * 4:(y + 1) * w * 4] for y in range(h)]
if not d[17] & 0x20:
    rows = rows[::-1]
r = open(sys.argv[2], "rb").read()
nl = r.index(b"\n")
sys.exit(0 if r[:nl].split() == [str(w).encode(), str(h).encode()] and b"".join(rows) == r[nl + 1:] else 1)
PY
	else
		report "engine:soundfont" SKIP "no soundfont was made (build/soundbank/soundbank-emg.sf2 is not built)"
	fi
	# chimera#721: a project with every new setting changed, the text font
	# as its firmware, the 3D scene on and MIDP FG/BG pressed twice plays in
	# Chimera's headless runner to the sandbox runner's picture at frame 121
	if [ -f "$work/all/textfont.ttf" ]; then
		mkdir -p "$work/projall"
		cp "$midlet" "$work/projall/"
		python3 "$root/tests/make-project.py" "$package" "$work/projall/all.chimeraProject" 200 \
			backlightColor=Orange 'fontSizeOffset="3"' customTextFont=true m3gAntiAliasing=on m3gBilinearFiltering=on m3gDithering=on m3gMipmapping=nearest \
			"press=Num 3:29:1" "press=MIDP FG/BG:99:1" "press=MIDP FG/BG:109:1" firmware=textfont.ttf="$work/all/textfont.ttf" panel="$work/panel.out" \
			-- game="$work/projall/$(basename "$midlet")" > /dev/null
		"$runner" --project "$work/projall/all.chimeraProject" "$package" --files "$work/projall" \
			--firmware textfont.ttf="$work/all/textfont.ttf" --frames 200 --screenshot 120="$work/engineall.tga" > "$work/engineall.log" 2>&1
		box engall all --frames 121 --report 121 --press "$num3":30:1 --press "$fgbg":100:1 --press "$fgbg":110:1 --vid-out "$work/engall.raw"
		check "engine:new-settings" "a project with every new setting changed, the text font as its firmware and MIDP FG/BG pressed twice plays in Chimera's headless runner to the sandbox runner's picture at frame 121" \
			python3 - "$work/engineall.tga" "$work/engall.raw" <<'PY'
import struct, sys
try:
    d = open(sys.argv[1], "rb").read()
except OSError:
    sys.exit(1)
w, h = struct.unpack("<HH", d[12:16])
px = d[18 + d[0]:]
rows = [px[y * w * 4:(y + 1) * w * 4] for y in range(h)]
if not d[17] & 0x20:
    rows = rows[::-1]
r = open(sys.argv[2], "rb").read()
nl = r.index(b"\n")
sys.exit(0 if r[:nl].split() == [str(w).encode(), str(h).encode()] and b"".join(rows) == r[nl + 1:] else 1)
PY
	else
		report "engine:new-settings" SKIP "no text font was copied (build/rt/lib/fonts/DejaVuSerif-Bold.ttf is not built)"
	fi
	# chimera#735: a project made before Repaint on MIDP Display setCurrent
	# became on by default recorded it off, and keeps it off in Chimera; a
	# new project has it on. Each plays in Chimera's headless runner to the
	# sandbox runner's picture with its value (the red square: painted).
	mkdir -p "$work/projrp"
	cp "$tempo" "$work/projrp/"
	"$runwbx" "$core" "$work/tempo" --frames 1 --list-panel > "$work/tempo-panel.out" 2> /dev/null
	python3 "$root/tests/make-project.py" "$package" "$work/projrp/old.chimeraProject" 70 compatRepaintOnSetCurrent=false sound=on \
		panel="$work/tempo-panel.out" -- game="$work/projrp/$(basename "$tempo")" > /dev/null
	python3 "$root/tests/make-project.py" "$package" "$work/projrp/new.chimeraProject" 70 \
		panel="$work/tempo-panel.out" -- game="$work/projrp/$(basename "$tempo")" > /dev/null
	"$runner" --project "$work/projrp/old.chimeraProject" "$package" --files "$work/projrp" --frames 70 \
		--screenshot 59="$work/engrpold.tga" > "$work/engrpold.log" 2>&1
	"$runner" --project "$work/projrp/new.chimeraProject" "$package" --files "$work/projrp" --frames 70 \
		--screenshot 59="$work/engrpnew.tga" > "$work/engrpnew.log" 2>&1
	tga_is() { python3 - "$1" "$2" <<'PY'
import struct, sys
try:
    d = open(sys.argv[1], "rb").read()
except OSError:
    sys.exit(1)
w, h = struct.unpack("<HH", d[12:16])
px = d[18 + d[0]:]
rows = [px[y * w * 4:(y + 1) * w * 4] for y in range(h)]
if not d[17] & 0x20:
    rows = rows[::-1]
r = open(sys.argv[2], "rb").read()
nl = r.index(b"\n")
sys.exit(0 if r[:nl].split() == [str(w).encode(), str(h).encode()] and b"".join(rows) == r[nl + 1:] else 1)
PY
}
	check "engine:old-project" "a project that recorded Repaint on MIDP Display setCurrent off, as every project made before did, plays in Chimera's headless runner with it off, and a new project with it on: each is the sandbox runner's picture at frame 60 (painted: $(red "$work/rpoff.raw") and $(red "$work/rpdef.raw"))" \
		cond 'tga_is "$work/engrpold.tga" "$work/rpoff.raw" && tga_is "$work/engrpnew.tga" "$work/rpdef.raw" && [ "$(red "$work/rpoff.raw")" = no ] && [ "$(red "$work/rpdef.raw")" = yes ]'
else
	report "engine:boot" SKIP "needs CHIMERA_ROOT with build/dll/chimera-run and build/Cores/freej2me.chimeraCore"
	report "engine:turbo-states" SKIP "needs CHIMERA_ROOT with build/dll/chimera-run and build/Cores/freej2me.chimeraCore"
	report "engine:resume" SKIP "needs CHIMERA_ROOT with build/dll/chimera-run and build/Cores/freej2me.chimeraCore"
	report "engine:screen-size" SKIP "needs CHIMERA_ROOT with build/dll/chimera-run and build/Cores/freej2me.chimeraCore"
	report "engine:rotation" SKIP "needs CHIMERA_ROOT with build/dll/chimera-run and build/Cores/freej2me.chimeraCore"
	report "engine:soundfont" SKIP "needs CHIMERA_ROOT with build/dll/chimera-run and build/Cores/freej2me.chimeraCore"
	report "engine:new-settings" SKIP "needs CHIMERA_ROOT with build/dll/chimera-run and build/Cores/freej2me.chimeraCore"
	report "engine:old-project" SKIP "needs CHIMERA_ROOT with build/dll/chimera-run and build/Cores/freej2me.chimeraCore"
fi

# a project that recorded Text Encoding GBK or Big5, removed in chimera#735,
# opened in Chimera's headless runner: refused, with the reason in words
if [ -n "$chimera_root" ] && [ -x "$runner" ] && [ -f "$package" ]; then
	mkdir -p "$work/projenc"
	cp "$midlet" "$work/projenc/"
	folder encpanel '{}' "$midlet"
	"$runwbx" "$core" "$work/encpanel" --frames 1 --list-panel > "$work/encpanel.out" 2> /dev/null
	for enc in GBK Big5; do
		python3 "$root/tests/make-project.py" "$package" "$work/projenc/$enc.chimeraProject" 10 textEncoding=$enc \
			panel="$work/encpanel.out" -- game="$work/projenc/$(basename "$midlet")" > /dev/null
		"$runner" --project "$work/projenc/$enc.chimeraProject" "$package" --files "$work/projenc" --frames 10 > "$work/engenc$enc.log" 2>&1
		echo "exit $?" >> "$work/engenc$enc.log"
	done
	check "engine:removed-encoding" "a project that recorded Text Encoding GBK, and one Big5, does not open in Chimera's headless runner, which says GBK and Big5 were removed and to make a new project with 'auto'" \
		cond '! grep -q "^exit 0$" "$work/engencGBK.log" "$work/engencBig5.log" && grep -q "Text Encoding is GBK, which this core no longer has.*Make a new project with Text Encoding .auto." "$work/engencGBK.log" && grep -q "Text Encoding is Big5, which this core no longer has" "$work/engencBig5.log"'
else
	report "engine:removed-encoding" SKIP "needs CHIMERA_ROOT with build/dll/chimera-run and build/Cores/freej2me.chimeraCore"
fi

echo
echo "$ok passed, $failed failed, $skipped skipped"
[ "$failed" -eq 0 ]
