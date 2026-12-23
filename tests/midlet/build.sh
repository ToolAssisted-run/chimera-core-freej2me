#!/bin/sh
# Builds tests/midlet/test-midlet.jar, test-tempo.jar, test-text.jar and
# test-classcheck.jar (into build/tests) against FreeJ2ME's own MIDP classes,
# with a JDK 21 javac (BOOT_JDK, else the PATH's).
# SPDX-License-Identifier: MIT
set -eu
here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/../.." && pwd)"
out="$root/build/tests/midlet"
javac="${BOOT_JDK:+$BOOT_JDK/bin/}javac"
jar="$root/build/jdk/images/jdk/bin/jar"
rm -rf "$out"
mkdir -p "$out/classes"
"$javac" --release 8 -nowarn -cp "$root/build/java/freej2me.jar" -d "$out/classes" -encoding utf-8 "$here/src/TestMIDlet.java" "$here/src/TempoMIDlet.java" "$here/src/TextMIDlet.java" "$here/src/ClassCheckMIDlet.java" 2>&1 | grep -v '^warning: \[options\]\|^1 warning$' || true
[ -f "$out/classes/TestMIDlet.class" ] || { echo "the test MIDlet did not compile" >&2; exit 1; }
[ -f "$out/classes/TempoMIDlet.class" ] || { echo "the tempo MIDlet did not compile" >&2; exit 1; }
[ -f "$out/classes/TextMIDlet.class" ] || { echo "the text MIDlet did not compile" >&2; exit 1; }
[ -f "$out/classes/ClassCheckMIDlet.class" ] || { echo "the class-lookup MIDlet did not compile" >&2; exit 1; }
# the tempo MIDlet (chimera#730): a MIDI file with a tempo change, played
# while the machine is busy; a jar of its own, so the test MIDlet's jar is
# the one it was
mkdir -p "$out/tempo-classes"
mv "$out/classes"/TempoMIDlet*.class "$out/tempo-classes/"
# the text MIDlet (chimera#735): Chinese text got the ways a game gets it,
# with its resources (the sentence in UTF-8, GBK, writeUTF and Big5)
mkdir -p "$out/text-classes"
mv "$out/classes"/TextMIDlet*.class "$out/text-classes/"
python3 "$here/make-text-resources.py" "$here/src/TextMIDlet.java" "$out/text-classes"
# the class-lookup MIDlet (chimera#867): Class.forName on com.sprintpcs.*
# throws ClassNotFoundException while normal lookups and direct calls work
mkdir -p "$out/classcheck-classes"
mv "$out/classes"/ClassCheckMIDlet*.class "$out/classcheck-classes/"
"$jar" --create --date=2000-01-01T00:00:02Z --file "$out/test-classcheck.jar" --manifest "$here/MANIFEST-classcheck.MF" -C "$out/classcheck-classes" .
"$jar" --create --date=2000-01-01T00:00:02Z --file "$out/test-text.jar" --manifest "$here/MANIFEST-text.MF" -C "$out/text-classes" .
"$jar" --create --date=2000-01-01T00:00:02Z --file "$out/test-tempo.jar" --manifest "$here/MANIFEST-tempo.MF" -C "$out/tempo-classes" .
"$jar" --create --date=2000-01-01T00:00:02Z --file "$out/test-midlet.jar" --manifest "$here/MANIFEST.MF" -C "$out/classes" .
# the same MIDlet named "Test/Two?": FreeJ2ME-Plus keeps its record stores
# under rms/Test_Two_ (characters a folder name cannot have made _)
sed 's|^MIDlet-1: Test,|MIDlet-1: Test/Two?,|' "$here/MANIFEST.MF" > "$out/MANIFEST-named.MF"
"$jar" --create --date=2000-01-01T00:00:02Z --file "$out/test-midlet-named.jar" --manifest "$out/MANIFEST-named.MF" -C "$out/classes" .
echo "built $out/test-midlet.jar, $out/test-midlet-named.jar, $out/test-tempo.jar, $out/test-text.jar and $out/test-classcheck.jar"
