# chimera-core-freej2me

A core for [Chimera](https://github.com/ToolAssisted-run/chimera), the
frontend for tool-assisted speedruns, for **J2ME games**: the Java games of
2000s mobile phones. It runs
[FreeJ2ME-Plus](https://github.com/TASEmulators/freej2me-plus) 1.53 on a Java VM
(OpenJDK 21) built into the core, and produces one file,
`freej2me.chimeraCore`, that goes in Chimera's `cores` folder.

## Status

Published: a dated nightly is made once a day when `main` moved and its
tests pass. Chimera's Core Manager lists it.

- The core's own test MIDlet runs in the sandbox with its keys, touch
  screen, text, record store and sound (MIDI music, tones and WAV sound
  effects), the same in every run, through savestates and in a new process,
  and in Chimera's own headless runner.
- Five games tried, from boot to their menus and further: Angry Birds
  (to level 1, with its music), Baldur's Gate, Cars 2 (to its name screen,
  with sound), Doom RPG (a Russian build: through its sound question, menu
  and loading into the story, with music) and The Game of Life. Doom RPG is
  the same through savestates around every one of 1980 frames.
- Windows: the test MIDlet's project gives the same pictures in Chimera's
  Windows headless runner as on Linux, and a state saved on either and
  loaded by another run continues the same.
- Japanese text draws with IPAex Gothic, a Japanese font in the core, and
  Chinese text with Droid Sans Fallback. Chinese games need no setting:
  Text Encoding "auto" reads them. The GBK and Big5 encodings were removed
  (chimera#735); a project that chose one no longer opens.
- Export Save Data gives the game's record stores as a zip, and a project
  can start from one.
- RAM Watch and RAM Search read the Java heap (128 MB with GeneralUser GS,
  64 MB with Java's own sounds), where the game's
  objects and its classes' variables are. The collector moves objects now and
  then, so an address found holds its value until the next collection.
- In Chimera's window, on Linux and on Windows, the test MIDlet ends in the
  same machine as in the headless runner; on Linux so does Doom RPG.
- Not tried yet: DoJa (i-appli) games, for want of one.

## What you bring

A game: its `.jar`, with the `.jad` that came with it if there is one. A
KDDI game is one `.kjx` file. Nothing else is needed: the Java VM, its
fonts and the sounds MIDI music is played with are in the core: GeneralUser
GS, a soundfont by S. Christian Collins, and Java's own. A project can also
start from saved data: the zip Export Save Data writes, and, if you want
them, use a MIDI soundfont (`.sf2`) or a text font (`.ttf`) of your own,
given as firmware.

## Buttons and settings

- **Keys**: Up, Down, Left, Right, Fire, Left Soft, Right Soft, Num 0 to Num
  9, Star, Pound, Clear and Send (the call key).
- **MIDP FG/BG**: sends the game to the background and brings it back, a
  press each, as FreeJ2ME-Plus's own "Move App to BG/FG" does (key Z). Some
  games have glitches that only this reaches. The movie records it.
- **Touch screen**: Touch, held where Touch X and Touch Y say.
- **Settings**: Screen Size (the 42 FreeJ2ME-Plus offers), Screen Rotation
  (0, 90, 180 or 270 degrees), Backlight Color, Font Size Offset (-4 to +4
  points), Phone Keys (which maker's key codes the keys send), Frame Limit
  (2 to 80 pictures a second, or off), Sound (GeneralUser GS, Java's
  built-in sounds, or off; a project made before GeneralUser GS came with
  the core keeps Java's), MIDI Synthesizers, Text Encoding, FreeJ2ME-Plus's
  nine compatibility settings (Repaint on MIDP Display setCurrent is on for
  a new project, as phones do it), the M3G (3D)
  renderer's perspective correction and its quality, anti-aliasing,
  bilinear filtering, dithering and mipmapping, the DoJa API version, a MIDI
  soundfont of your own (an .sf2 file) and a text font of your own (a .ttf
  file), both given as firmware. All of them are part of the machine: a
  movie needs the same values.
- **Lag**: a frame in which the game drew no new picture is a lag frame.

## Building and testing

[docs/BUILDING.md](docs/BUILDING.md) has every step. [docs/PLAN.md](docs/PLAN.md)
is the design log: what was decided, why, and what was measured.

## Licence

This repository's own code is MIT, except the front end in `java/`, which is
GPL-3.0-or-later like FreeJ2ME-Plus. FreeJ2ME-Plus is GPL-3.0-or-later;
OpenJDK's HotSpot is GPL-2.0-only and its class library adds the Classpath
Exception. GeneralUser GS is under its author's licence, which allows its
use in software. The package carries every licence text. See [LICENSE](LICENSE).
