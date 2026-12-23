# PLAN - the FreeJ2ME-Plus core

The design log: what was decided, why, and what was measured. Newest
sections last.

## 2026-10-17 - why this core, and what it is

Chimera issue #297 asks for J2ME (and DoJa, i-appli) games.
[FreeJ2ME-Plus](https://github.com/TASEmulators/freej2me-plus) is the
emulator the TASVideos community keeps for them; it is written in Java. An
earlier plan for KEmulator (2026-09-19) concluded that a core could not host
a Java VM: that was before miniBox's machine spec 3 gave guests timed waits
on the sandbox's own clock.

A spike (in a scratch folder, 2026-10-17) showed that OpenJDK 21 built as
Zero - HotSpot with only its interpreter, no compiler and no generated
machine code - runs in the sandbox, linked statically, and that a Java
program run there is the same in every run, through savestates and in a new
process. It found two things in miniBox, one of them a bug:

- **Host values in the vector registers.** miniBox left xmm0-15 as the host
  had them at every entry into the guest; a guest function that takes
  variable arguments saves them into its memory, so the states of two
  processes differed. Fixed in miniBox c0aad51 (and Chimera 1dae12a), with
  tests seen failing on Linux and Windows without the fix.
- **The order of threads woken together** is not saved in a state; this was
  looked at and is not a bug: every waiter due at a moment is woken before
  any runs, and the next to run is chosen by thread number.

## 2026-10-17 - the licence (user-decided, 2026-10-17)

HotSpot is under the GPL version 2 only, without the Classpath Exception
(the exception covers the class library). FreeJ2ME-Plus is under the GPL
version 3 or later. The two licences are not compatible for one program in
general. The design keeps the boundary the java launcher has: the C program
starts the VM and calls Java through JNI, and nothing in Java calls back
into our C (the front end declares no native methods). The owner accepted
this basis. The repository's own C is MIT; the front end in `java/` is
GPL-3.0-or-later, as it runs with FreeJ2ME-Plus.

## 2026-10-17 - the repository (user-decided, 2026-10-17)

Created locally as `chimera-core-freej2me`; making it public, and the roster
row, wait for the owner's word.

## 2026-10-17 - how the core is put together

- **The VM.** OpenJDK jdk21u at tag jdk-21.0.12.1-ga, Zero, with the serial
  collector and nothing else that is optional (no JIT, no CDS, no JVMTI, no
  management). `build-jdk.sh` builds it for the host with upstream's own
  build; `build-guest.py` compiles the same 1076 files again from the build's
  `compile_commands.json` with the guest's flags: `-DSTATIC_BUILD` (every
  library linked in), library-based thread-locals (the guest has no
  `__thread`), musl. HotSpot finds its libraries linked in through
  `JNI_OnLoad_<name>` (generated for those that have none) and a table of
  every native function that `dlsym` answers from.
- **Two patches to OpenJDK** (both inside `#ifdef CHIMERA_CORE`):
  0001 lets HotSpot take a library as present though no file of it exists;
  0002 makes Zero pay for the code it runs - every 1000 backward branches or
  method entries cost 20 microseconds of the machine's clock (a sleep), and a
  backward branch checks for a safepoint. Without it, a thread spinning on a
  variable never lets the thread that would set it run, and never lets a
  timed wait expire: the spike hung on exactly that.
- **The VM's thread.** `driver.c` creates the VM on a thread of its own (on
  the first thread HotSpot looks for the process's stack in /proc) and asks
  it for one thing at a time: start the game, run a frame. The VM thread
  calls `chimera.Frontend` through JNI.
- **Files.** The sandbox's file table is outside the guest and not in a
  state; a VM keeps files open across frames. So every file call is routed
  (`--wrap`) to `memfs.c`, which serves them from guest memory. The
  runtime's files (37 files, 66 MB: the class library, fonts, the sound
  bank, the two jars) are packed and built into the core's image as
  read-only data: in no savestate, and the class library, which the VM maps
  whole, is mapped as the pack's own bytes with nothing copied. The game and
  the settings are copied in by Init. What the game writes (FreeJ2ME's
  configuration, record stores) lives in guest memory and in the state.
- **The VM starts in Init**, before the sandbox seals the machine. Its
  start-up and the game's loading are then part of the sealed image, not of
  every state. In the spike, which started the VM on the first frame, a
  state was about 100 MB; here it is 14 MB after 300 frames of the test
  MIDlet.
- **The front end** (`java/chimera/Frontend.java`) is modelled on
  FreeJ2ME-Plus's libretro front end: the same settings set in the same
  order (load, settings, run), the same key events (a held key repeats once
  a frame), a frame of 1/60 s of sleep, then the picture copied from
  FreeJ2ME's screen buffer.
- **Sound.** The JDK's sound devices are not built (no libjsound); the front
  end's jar registers a mixer of its own (`chimera.sound`), the only one Java
  Sound finds. Every line a program opens - Gervill, the JDK's MIDI
  synthesizer, opens one per synthesizer; FreeJ2ME plays WAV sound as clips -
  plays into one stereo bus at 44100 Hz, which each frame takes 735 samples
  of. A line's writer waits while its buffer (at most three frames) is full,
  so a synthesizer renders exactly as far ahead as that, in every run. Lines
  of other rates and sizes are converted as they play (linear steps).
- **The sound bank.** Gervill makes its bank the first time it opens when
  none is installed - 50 seconds in an interpreter, and the result is
  written into the user's home folder. The build makes it once, with the
  built VM, and installs it in the runtime's `lib/audio`, where Gervill looks
  first. Its maker draws random phases from `Math.random()`, which nothing
  seeds: two builds made two different banks. `MakeSoundbank.java` seeds
  that generator first; two builds now make the same bank, byte for byte.
- **Fonts.** FreeJ2ME draws text with Java's logical fonts. The runtime has
  the DejaVu fonts and a font table (`-Dsun.awt.fontconfig`, which needs no
  fontconfig library; paths through `$JRE_LIB_FONTS`). The build checks the
  fonts against `fonts.sha256`.
- **Settings** are FreeJ2ME's own: Screen Size, Phone Keys, Frame Limit,
  Sound, MIDI Synthesizers, and Text Encoding, which is the VM's
  `file.encoding` (a VM cannot change it once started; FreeJ2ME restarts its
  process for it, which a core cannot, so a game that asks for another
  encoding than the one chosen is refused with a message saying which).
- **Controls**: the phone's 20 keys in FreeJ2ME's numbering, and the touch
  screen as Touch and Touch X/Y (0 to 65535, a fraction of the picture).
  `InputWasRead` answers 1 every frame: a J2ME game is told of a key when it
  changes, so there is no frame that "did not read" its input to report.

## 2026-10-17 - measured

On this machine (WSL2, 20 threads), with the test MIDlet:

- Build from scratch: OpenJDK 4 minutes; the Java half 80 seconds the first
  time (45 of them the sound bank), 35 after; the guest a few minutes the
  first time, 40 seconds after.
- `core.wbx` 103 MB; the package 36.6 MB; packaging is deterministic.
- Start-up (host, Init, VM, game) 2.0 seconds. A frame 4.6 ms with four MIDI
  synthesizers, 2.8 ms with one (1200 frames). The host process uses about
  270 MB.
- A state after 300 frames: 14 MB.
- The test script (`run-gate.sh`): 17 passed, 0 failed, 0 skipped, with
  CHIMERA_ROOT set, once committed. With the games and `box:resume` added
  later the same day: 23 passed, 0 failed, 0 skipped.
- Chimera's contract tests on the package: 20 passed, 0 failed.

The sound was checked by measuring it: the dominant pitch of the test
MIDlet's tune, a quarter of a second at a time, walks C4 (262 Hz) to C5
(523 Hz) and back, and the WAV beep shows at the frame it is pressed.

## 2026-10-17 - the tests, and how each was seen to fail

One build broke on purpose: the keys and the touch never reached the
machine, the sound was never mixed, the Screen Size setting was ignored, a
value kept in memory that is in no state was drawn into the picture, the
message for a missing game was changed, and two buttons were swapped in
`waterbox.config`; a source was touched after the build, and the package
was left from before the break. The test script then failed `package:fresh`,
`package:controls`, `j2me:keys`, `j2me:touch`, `j2me:sound`, `j2me:effects`,
`j2me:screen-size`, `box:session`, `box:rewind`, `refused:no-game`,
`native:runs` and `engine:boot`; `source:patched` failed as there was no
commit yet.

Not seen to fail: `box:again` and `box:rerecord`. Nothing in the core alone
makes two runs differ (the sandbox gives a guest nothing of the host's),
and a save and a load of the same moment leave everything the same - a
value in no state survives them too. miniBox's host from before c0aad51,
which made the spike's runs differ, no longer makes this core's differ
either: the VM's start-up, where the spike's leaked values landed, is now
before the seal. Their comparison is the one `box:session` failed with.

## 2026-10-17 - Windows, and Chimera's own runner

The package in Chimera's headless runner (`chimera-run`, Chimera 1dae12a
with miniBox c0aad51) plays a project of the test MIDlet with presses to
the same picture as `run-wbx` (the project's row N is the runner's frame
N + 1), on Linux and on Windows 11 (the Windows build of the same runner,
run through WSL from %TEMP%\chimera-freej2me): the pictures at frames 120
and 299 are identical between the two systems, and so is the picture after
`chimera-run --rerecord` (a state saved and loaded around every frame).

`chimera-run --state` with a state saved at frame 150 at first seemed to
follow the straight run for 60 frames and then depart from it, on Linux and
on Windows. It does not: `--state` makes the loaded machine the one the
movie starts from, so the runner plays the movie from its first row again,
and the test project's Right, held from row 59, was pressed a second time
59 frames after the load - where the run departed (the score the test
MIDlet saved differed by two steps of the square). With a project of no
presses for the rest of the run, the frames after the load are the
straight run's, on both systems, with a state saved on either: the test
`engine:resume`. The first form of that test, which replayed the presses,
is the case of it failing.

## 2026-10-17 - the first games

The owner gave five games (kept outside the repository, in
`tests/games-local`; the test script names each by SHA-1 and says SKIP
without it). All five start with the default settings (240x320, Nokia keys)
and draw correctly to their menus:

- **Angry Birds** (Rovio, MIDP 2.0): through its logos, language and menu
  to level 1, with its music. In the level two small rectangles are drawn
  plain white beside the slingshot; the native runner draws them the same,
  so it is not the sandbox: FreeJ2ME, or this runtime. Not traced.
- **Baldur's Gate** (Sorrent, MIDP 1.0): its loading form and title menu.
- **Cars 2** (Disney, MIDP 2.0): logos, its sound question, the title and
  the player name screen, with sound.
- **Doom RPG** (JAMDAT, MIDP 2.0; this file is a Russian build, made for
  176x208, which it draws in the corner of 240x320): logos, its sound
  question, the menu, loading and the story pages, with music from the
  moment sound is chosen. Two runs, savestates around every one of 1800
  frames (26 seconds), a new host from frame 900 and another process from
  frame 900 all end in the same 27 MB state with the same 60 reports.
- **The Game of Life** (Glu, MIDP 2.0): its logos and licence screens.

Speed: 900 frames in 7 to 10 seconds for each (8 to 11 ms a frame, on this
machine), so faster than the phone ran them. No game was played for long:
what happens deeper in each is not known.

The game: tests were seen to fail with a core whose picture never changed
after the first frame; `box:resume` with a value kept in no state drawn
into the picture.

## 2026-10-17 - Japanese text, save data, memory (owner: "do the rest")

- **Japanese text.** FreeJ2ME draws with Java's logical fonts. The font
  table now has IPAex Gothic (Debian's fonts-ipaexfont-gothic, the IPA Font
  License, carried unmodified, checked by SHA-256) as the fallback for
  characters DejaVu lacks; DejaVu stays first, so Latin text keeps its look
  and its measurements. Measured on the five games: four give the same
  pictures and sound in every report as before; Angry Birds took one press
  a report earlier (a timing shift: the machine changed) and is the same
  again from frame 750. No file was needed from the owner. The test
  `j2me:japanese` checks the MIDlet's Japanese line against the pixels IPAex
  Gothic draws; built without the fallback, it fails.
- **Save data.** FreeJ2ME keeps a record store as a description,
  `rms/<suite>/<name>.rms`, and a file for each record. Export Save Data
  lists every file under `rms/` that the game wrote (from memfs), so
  several files make a zip; the "Save data" slot takes that zip back, and
  the front end unpacks it into `rms/<suite>/` after the game is loaded and
  before it runs (in Init, so in the sealed image). A zip with files of
  another game, or files that are not FreeJ2ME's, is refused with a message.
  One `.rms` file alone is not accepted: it is a store without its records.
- **Memory.** One domain, "Java Heap": the serial collector's reserved range,
  64 MB, which `heap.cpp` (compiled with HotSpot's own flags) reads from the
  VM. The VM now commits its whole heap from the start (`-Xms64m`, was 16),
  so every byte of it is memory the machine has. RAM Search finds the test
  MIDlet's square: exactly one place goes from 100 to 151 when Right is
  held. The collector moves objects, so an address holds its value until
  the next collection moves the object; static fields live in the heap
  too. Reading the memory leaves the machine as it was (`memory:looking`).

Seen to fail, each once: `save:export` with an export that listed nothing,
`save:import` with the slot's zip ignored (it passed on the first try with
both broken at once, as two empty folders match; it now also asks for the
store at frame 20, before the MIDlet's own first save), `save:refused` with
the zip ignored, `memory:heap` with the domain half its size,
`memory:looking` with a read that changed the picture.

The test script: 30 passed, 0 failed, 0 skipped (games and CHIMERA_ROOT).

## 2026-10-17 - in Chimera's window

`tests/run-frontend.sh` (from chimera-core-tic80) runs the package in
Chimera's window (run headless), through a Lua
script: the test MIDlet project, 300 frames with Right, Fire and Num 5
pressed, leaves a Java heap whose SHA-256 is the headless runner's
(`window:midlet`); the key bindings the package ships are the ones Chimera
adopts (`window:keys`); Doom RPG, 1500 frames through its sound question
into the game, leaves the headless runner's heap (`window:doom`, SKIP
without the file). 3 passed, 0 failed, 0 skipped, 47 seconds. Seen to fail:
`window:keys` against changed bindings, `window:midlet` and `window:doom`
against a headless run one frame short.

On Windows 11, Chimera's window (the same build, `--headless --chromeless`,
from %TEMP%\chimera-freej2me) played the same project; its machine at the
frame the script stopped on is the Linux headless runner's at that frame,
byte for byte (the Java heap's SHA-256). There the window had run two
frames before the Lua script began (302 for the script's 300); the movie
drove those frames too, so this is when the script attaches, not the core.

## 2026-10-17 - published (user-decided, 2026-10-17)

The owner: "Publish. The usual: readme, tools/ page, discord hook,
nightly/dev releases". The repository is public at
ToolAssisted-run/chimera-core-freej2me; CI builds it from a fresh clone
(OpenJDK included) and publishes through Chimera's publish-core workflow.
Chimera issue #297 asked for two cores, openDoJa and FreeJ2ME-Plus; this
is the second. The owner closed the issue without openDoJa (2026-10-17): an
openDoJa core is a new issue if it is still wanted. No DoJa game has been
tried yet.

## 2026-10-17 - the first CI runs, and what was published

Five runs failed before the sixth passed, each on something this machine
had and a runner did not: libltdl-dev (a macro libffi's autogen.sh uses);
the X11, fontconfig and CUPS headers, which a guest compile does not find in
/usr/include (this machine passed them in an explicit path; all 1077 files
were then compiled here as on a runner, without it, to find the whole set);
and the native runner's sound test, which asked for more on a slow machine
than a host-clock synthesizer gives. The sixth: the test script 25 passed,
0 failed, 5 skipped (the games), the window test 2 passed, 1 skipped,
Chimera's package checks 20 passed; published as "Development build
8fbf7c48".

The published package (GCC 13 on the runner) against this machine's: the
same pictures (the test MIDlet at frame 300, Doom RPG at 1500 through
Chimera's headless runner). The Java heaps differ in about a thousand
8-byte words, all but six of them addresses moved by the same 0x3f000 - the
two core files are of different sizes, so memory is placed differently; the
six are not traced. Each package is the same machine run to run (CI ran
the determinism tests on its own build).

## 2026-10-17 - a screen bigger than 240x320 (chimera#303)

EDGE EX's Nokia 5800 version at Screen Size 360x640 showed about a quarter
of itself in Chimera. The package declared a 240x320 picture: that is the
room the frontend keeps for the picture, and Chimera cuts a bigger one to
it, row by row (the engine does since chimera#270), so 360x640 came out as
its top-left 240x320. The core always drew the whole screen; the sandbox
runner's pictures were right.

The package now declares 800x800, room for the largest sizes (480x800 and
800x480), and no virtual size: the pixels are square, so Chimera shows the
picture in its own shape, upright or on its side. New test
`engine:screen-size`: a project at 360x640 through chimera-run is the whole
360x640 screen, the sandbox runner's own at frame 121. It failed with the
old package (30 passed, 1 failed) and passes with the new one (31 passed).

## 2026-10-17 - settings, lag frames, a soundfont, a smaller core (chimera#301, user-decided)

A user asked for more of FreeJ2ME-Plus's settings; the owner chose all four
groups.

- **Settings.** FreeJ2ME-Plus's nine compatibility settings, each a project
  setting under FreeJ2ME's own label and with its explanation in plain words
  (Override Mobile Platform checks on, as in FreeJ2ME; the rest off). The
  frame limit takes 2 to 80 pictures a second or off (it was 60, 30, 20, 15
  or off; those stay valid, so older projects open unchanged). M3G
  perspective correction (Always Disabled, App-Controlled, Force-Enabled)
  and its quality (Extra, High, Average, Low), and the DoJa API version
  (DoJa-1.0 to Star-2.0), with FreeJ2ME's labels as the options' labels.
  core.c hands each to FreeJ2ME under FreeJ2ME's own name, before the game
  runs, as before.
- **Lag frames.** FreeJ2ME passes keys to the game through a queue, so a
  game never misses one, and "the game did not read the controls" never
  happened: every frame was reported read. A frame is now lag when the game
  gave the screen no new picture in it. FreeJ2ME calls the front end's
  painter once for each picture the game finishes (flushGraphics and the
  Canvas repaint both end there); the front end counts the calls, and a
  frame in which the count did not move is lag. Many J2ME games draw 12 to
  25 pictures a second, so many frames are lag frames.
- **Soundfont.** A setting, Use custom MIDI soundfont, and a firmware file,
  soundfont.sf2, asked for only when it is on. It has no fixed hash: any
  soundfont is taken, and the project records which file it was (the frontend
  does this for every firmware declared without a hash). The core puts it
  where FreeJ2ME looks for one (freej2me_system/customMIDI) and sets
  FreeJ2ME's soundfont setting to Custom. FreeJ2ME goes on with Java's own
  sounds when a soundfont does not load; the core refuses the project
  instead, and says so. The soundfont is in the machine's memory, so a large
  one makes every savestate larger by about its size.

  Two things were found on the way. FreeJ2ME opened the soundfont as a file,
  and Java's synthesizer then reads such a soundfont's samples from the file
  note by note; patch freej2me-plus/0001 reads it whole, as Java reads its
  own soundbank. And even then the music had a gap of about a second after
  starting (the test MIDlet: 55 of 300 frames silent once it began). The
  cause was Java's "jitter correction": a thread in the synthesizer that
  keeps time by the clock and sleeps, between the synthesizer and the sound
  line. The core's sound line already makes the synthesizer wait for each
  frame, and the two fought whenever the synthesizer had been busy (loading
  the soundfont into synthesizers that were already open is enough: loading
  Java's own soundbank a second time gave the same gap). It is now off, set
  through the synthesizer's stored settings before any synthesizer opens.
  This changes every game's sound, not only with a soundfont: the test
  MIDlet's tune is heard from frame 3 instead of 27, and a tune started by
  a key is heard 4 frames after it instead of 12. It is a different machine:
  a movie made with an earlier build may not play back the same where a
  game waits on its music.
- **Frame limits above 60.** FreeJ2ME moves a ticker and an animated gauge
  by 60 divided by the limit each picture, which is 0 above 60, so they
  stood still. Patch freej2me-plus/0002 moves them by 1 a picture there, as
  with no limit.
- **A smaller core.** The runtime packed into the core was already only what
  runs: a jlink image of four modules (java.base, java.desktop, java.prefs,
  jdk.charsets), without debugging attributes, headers or manual pages, and
  none of the JDK's tools. What was left to remove was core.wbx's own
  debugging information, 24 MB of it, which nothing in the sandbox reads:
  build-guest.sh now strips it (the function names stay, for a crash
  report). core.wbx went from 108.8 MB to 84.8 MB, the package from 40.7 MB
  to 32.8 MB. Compressing the runtime's class archive (jlink --compress) was
  measured and rejected: the archive went from 56.8 to 26.2 MB, but the
  package is a zip, and a compressed archive compresses worse - 25.1 MB
  zipped against 17.9 MB, a bigger download.

New tests, each seen to fail with its part taken out: `j2me:lag` (lag
frames in 300: 146 at Frame Limit 60, 226 at 15, 289 at 2; 0 at every limit
without it), `settings:freej2me` (FreeJ2ME's own settings file holds the
project's values; the DoJa version left out showed 200),
`j2me:sound-start` (the tune from frame 3; 27 with jitter correction),
`j2me:soundfont` (another sound than Java's own, no silent frame once the
tune starts, and the same through savestates around every frame),
`engine:soundfont` (a project with the soundfont as firmware plays in
Chimera's headless runner to the sandbox runner's picture; without the
firmware the core refuses to start and the test fails; the two runners'
Java heaps differ in 586 bytes of object addresses, so the picture is
compared), `package:no-debug-info`, and three refusals (no soundfont, a
soundfont that is not one, a frame limit of 1).
`box:resume` now compares the lag frames since the load: the runner counts
them from its own start, so a resumed run's running total starts at 0.

## 2026-10-17 - music changing seconds late in EDGE EX (chimera#305)

A user reported that in EDGE EX (Nokia 5800 build) the old music kept
playing for a few seconds after a new level or the main menu started. With
the game (the owner's copy) and the user's own project, replayed on the build
they used (8fbf7c48) and on the one with the synthesizer's jitter correction
off (371dae77, above), through a copy of the sandbox runner that prints each
MIDI player's start and stop with its frame:

- The game asks for its tunes at the same frames on both builds (157, 593,
  2020, 3171, 6289 in that run): it stops, deallocates and closes the old
  player, then creates, realizes, prefetches and starts the new one.
- On 8fbf7c48 every tune is heard 355 to 357 frames (about 6 seconds) late,
  for the whole run: the recording matches the 371dae77 one shifted by that
  much (correlation 0.99 and above), and the old tune is what sounds in
  between.
- On 371dae77 each tune is heard within 2 frames of the game asking.

So the jitter correction delayed the sound by far more here than with the
test MIDlet (0.4 s): the delay it builds up depends on what the game does
while it runs. No change was needed beyond 371dae77; `j2me:sound-start`
holds the start of a tune to 10 frames. The game is not in the repository.

## 2026-10-20 - Chinese games (chimera#326)

A Chinese game showed boxes where its text was ("Journey to the West",
reported with a picture): its text is GBK, which the core could not be
told, and no font in the core had the characters.

- Text Encoding takes GBK (Simplified Chinese; it reads GB2312 too) and Big5
  (Traditional). FreeJ2ME-Plus took only ISO_8859_1, Shift_JIS and EUC_KR:
  started with anything else it asked for a restart in ISO_8859_1, which the
  core reports as a refusal. Patch 0003 adds the two, and reads the game's
  text in them when the machine was started with one (no kind of game file
  asks for a Chinese encoding, so "auto" never picks one).
- Droid Sans Fallback (Apache 2.0, Debian's fonts-droid-fallback) is the
  font for a character neither DejaVu nor IPAex Gothic has, after IPAex
  Gothic: Japanese text draws as before, and the simplified characters
  Japanese does not use are found.
- The test MIDlet draws four characters from GBK bytes. With GBK they are
  Chinese, drawn with the new font; with the default, the Latin-1 letters
  they always were (gate test j2me:chinese, broken on purpose once: with the
  Chinese font left out of the font table the line came out different, as
  IPAex Gothic has the first two characters and not the last two, and the
  test failed). Big5 starts the MIDlet (j2me:big5).
- Not tried: the reporter's game, which is not here. Measured on the test
  MIDlet only.

## 2026-11-06 - aarch64 (chimera#536)

The core is built for aarch64 too, from the same sources, and published
beside the x86-64 package. Requested in chimera#536.

- **The build goes by the CPU it runs on** (`uname -m`): miniBox's
  code-generation flags for that CPU (its `meson.build`, the guest's
  `waterbox_cpu_flags`), the configure triplets of OpenJDK and libffi,
  the kernel and C++ header folders, the machine name `uname` gives inside
  the box, and `sigsetjmp`'s one instruction. On aarch64 the linked core
  goes through miniBox's `wbx-tp-rewrite.py` (2 thread-pointer reads), as
  miniBox's own guests do.
- **Patch 0003**, inside `CHIMERA_CORE`: the first aarch64 core stopped
  before the VM started, "Could not allocate compressed class space:
  33554432 bytes". On aarch64 HotSpot reserves its class space only at
  addresses its compiled code decodes in one instruction (4G-aligned below
  32G and so on) and gives up when none is free; the box has no memory
  there. Zero decodes a class pointer in C++, right at any base, so the
  space is reserved anywhere, as on x86-64. Both changes are under
  `AARCH64`: the x86-64 core compiles to the same code.
- **CI** builds and tests on ubuntu-24.04 and ubuntu-24.04-arm (the same
  Ubuntu, so the same compiler and fonts), and the nightly publishes both
  packages. `runsOn` lists the three aarch64 systems.
- **Measured**: on each CPU the test script passed 37 and skipped 5 (the
  games, which are not on a runner), the window test passed 2 and skipped
  1, and Chimera's package checks passed.
- **Not tried**: Windows on aarch64 and an Apple silicon Mac (CI ran Linux
  only); a commercial game on aarch64; whether a movie made on one CPU
  replays on the other (the runs on each CPU were compared only with each
  other). The core exports no GuestFaultHandler, so a host with 16 KiB pages
  does not refuse it for that.

## 2026-11-22 - a Send key, the phone's call key (Chimera #638)

A game being made into a tool-assisted run skips its dialogue when it is
given key code -10 in `keyPressed`, which is what a Nokia sends for the green
call key (Send). The core had no such button.

- **The button**: "Send", mnemonic "S", default host key S. It is the last
  button, after Touch, and not before it. A movie writes an entry by the
  buttons' position, so putting Send before Touch would have turned every
  Touch in a movie made earlier into a Send. At the end, a movie or project
  made before this change replays as it did; a movie made after it has one
  more column.
- **The code it sends** (FreeJ2ME's key 23 for it; 20 to 22 are its own
  fast forward, rotate and pause hotkeys). FreeJ2ME defines a call key for
  two of the Phone Keys settings only:
  - Standard, NokiaKeyboard, LG, Motorola, MotoTriplets, MotoV8, Sagem,
    Siemens, KDDI and BlackBerry89: -10, the Nokia code. FreeJ2ME defines no
    other code for them, and -10 is not one of their other keys' codes.
    (A Siemens phone's real Send code may be another; it is not guessed.)
  - SKT: 190 (`Canvas.KEY_CALL`, which FreeJ2ME defines for SKT).
  - MotoA1000: nothing. Its left soft key is -10, so sending -10 would be
    that key twice. The game is given no key at all.
  No code is a game action (`getGameAction` gives 0), so the key does not
  move anything in FreeJ2ME's own menus.
- **It costs nothing while it is not pressed** (owner, 2026-11-22). The
  sandbox's clock counts the Java code a game runs, so a first version that
  tested Send inside `Frontend.frame` made every frame a few instructions
  longer, and a movie made before replayed with sound and lag a frame or
  two off. Two more tries showed how little it takes: a new method in
  `Frontend` still moved the lag by 1 frame, and a new class in the front
  end's jar moved it by up to 3 (opening a longer jar is Java code too).
  So nothing of ours is added to the Java side. `driver.c` remembers
  whether the game was last told Send was down, and only on a frame where
  that changes it calls FreeJ2ME's own `MobilePlatform.keyPressed` or
  `keyReleased` through JNI, with the code worked out in C from FreeJ2ME's
  `Mobile.skt` and `Mobile.motoA1000` (the codes -10 and 190 are copied
  into `driver.c`, with the names they have in FreeJ2ME). The classes,
  methods and fields are looked up on the frame Send first changes, not at
  start, since looking a class up runs Java code too. The call goes just
  before `Frontend.frame`, which hands the frame's other keys over first
  thing, so Send reaches the game in the same frame as they do. Send does
  not repeat while held. End (the red key, -11) is not added: on a real
  phone it closes the program.
- **Tested**: the test MIDlet draws a square for each of -10 given to
  `keyPressed`, -10 given to `keyReleased`, a game action given for -10 (which
  must not happen) and 190. New tests `j2me:send` (Send gives green and cyan
  and no red; Clear gives none) and `j2me:send-phones` (SKT gives 190 and
  not -10; MotoA1000 gives nothing). `package:controls` now expects 22
  buttons, Send last. With the package in a Chimera checkout, the test
  script passed 39 and skipped 5 (the commercial games, which are not
  here), and the window test passed 2 and skipped 1. Broken on purpose
  once: with a test MIDlet that looked for -11 instead of -10, `j2me:send`
  finds no squares and fails.
- **What a movie made before sees**: nothing differs. A 400-frame run with
  all 21 old buttons pressed, on the old test MIDlet, was compared with the
  build of 19 November (the one before Send) and with a build of the
  sources before this change: the pictures, the sound and the lag count
  are the same at all 10 reports. The memory digest (`ram`) is not the
  same, from the first report, before any key: the core's own code and data
  changed (the build of the sources before this change matches the old one
  in all columns, so the build itself is repeatable). That is the memory
  of the machine, not what the game does; its cause was not traced further.

## 2026-11-29 - every screen size FreeJ2ME-Plus offers, and Screen Rotation (user-decided, 2026-11-29, chimera#684, chimera#685)

Two requests from a user, both decided by the owner on 2026-11-29: offer
every screen size FreeJ2ME-Plus itself offers, and offer its screen
rotation. The defaults stay as they were, so a project or a movie made
before opens and plays the same.

- **Screen Size** offered 25 sizes. It now offers the 42 of FreeJ2ME-Plus,
  in FreeJ2ME-Plus's order: the 41 of the version this core builds
  (baca76a4, `supportedResolutions` in `FJGUI.java`) and 480x360, which
  upstream added later (a9c2684c, "Add 480x360 resolution.", on its devel
  branch). That upstream change only adds the size to its menus: FreeJ2ME
  takes any size, so the version this core builds runs 480x360 unchanged.
  The 17 new sizes are 160x128, 180x320, 208x173, 208x320, 220x220,
  240x260, 320x180, 320x320, 345x800, 360x480, 480x320, 480x360, 480x640,
  480x854, 640x480, 800x345 and 854x480. The default is still 240x320.
- **Screen Rotation** (setting `rotation`): 0, 90, 180 or 270 degrees,
  default 0, as FreeJ2ME-Plus's own "rotate" setting, with its labels (No
  rotation, 90 degrees, ...). 90 is a quarter turn clockwise and 270 a
  quarter turn counter-clockwise, as FreeJ2ME-Plus's standalone window
  turns the screen (`Graphics2D.rotate` there, and its arithmetic for a
  touch, which agrees). In FreeJ2ME-Plus the rotation is the window's only:
  the game is not told, and draws for the screen it was given. So here it
  is done in the core's C code, outside the Java machine: `core.c` turns
  the picture it hands Chimera, says the turned size (a 240x320 screen
  turned 90 degrees is a 320x240 picture), and turns a touch back, so a
  touch lands where it is seen. FreeJ2ME's own "rotate" is not written into
  its settings file: that would change the Java machine for nothing. The
  setting is part of the machine all the same, for a movie that touches
  the screen: Touch X and Touch Y are fractions of the picture as seen.
- **The room the package declares** for the picture went from 800x800 to
  854x854: the largest sizes are now 480x854 and 854x480, each the other
  turned a quarter.

Tested:

- New tests: `j2me:screen-sizes` (each of the 42 sizes the package
  declares gives a picture of that size; read from `waterbox.config`, so a
  size added there is tested), `j2me:rotation` (at 90, 180 and 270 the
  picture at each of 10 reports is the unturned run's picture turned, pixel
  for pixel, with its size turned, and the sound and the lag frames are the
  unturned run's; the turned runs touch where the unturned run's touch
  point is seen, and the MIDlet's touch mark lands in the same place) and
  `engine:rotation` (at 854x480 turned 90 degrees, Chimera's headless
  runner shows the whole 480x854 picture, the sandbox runner's own).
- Broken on purpose, each seen to fail: 480x360 handed to FreeJ2ME as
  480x320 (`j2me:screen-sizes`: "wrong: 480x360:480x320"); the picture at
  90 turned counter-clockwise (`j2me:rotation`: wrong at 90); the room left
  at 800x800 (`engine:rotation`); and, in a build of its own, a touch at 90
  scaled instead of turned (`j2me:rotation` failed while the pictures
  without a touch were right).
- The memory digest of the Java heap is not compared between rotations: the
  heap holds a few addresses of the core's own memory, which move with the
  length of the project's settings file. `{}` and `{"rotation":"0"}` give
  the same digest, `{"rotation":"0" }`, one space longer, does not.
- **The defaults are the machine of before.** A 600-frame run of the test
  MIDlet with keys, two touches and sound, on the core of 9edfc90 and on
  this one, with the same settings file (`{}`, and again with
  `{"rotation":"0","screenSize":"240x320"}`): the picture, sound and lag
  digests are the same at all 60 reports, and the last picture and all
  1,764,000 bytes of sound are byte for byte the same. The Java heap's
  digest differs from the first report: 8 bytes of its 64 MB, one address
  of the core's own memory (0x36f0047ea20 before, 0x36f0047ecf0 now), as
  the core's code grew; the Send key's change (2026-11-22) saw the same.
  A project made before the change has no `rotation` in its settings file;
  one made after has `"rotation":"0"`, and the heap's digest is then
  another for the reason above, with the same game.
- Native and sandbox are not compared in this core (the top of
  `run-gate.sh`); the native runner runs the same `core.c`.
- With the package in a Chimera checkout and the five commercial games:
  the test script passed 47, failed 0, skipped 0; the window test passed 3
  (Doom RPG included); Chimera's contract tests passed, and
  `check-core-texts.py` found every key.

Not tested: a commercial game turned or at a new size (the games the test
script runs ran at the defaults only), and Chimera's window by hand.

## 2026-12-03 - FreeJ2ME-Plus 1.53 (user-decided, 2026-12-03, chimera#721)

A user asked for FreeJ2ME-Plus's newest release, 1.53, and for more of its
settings, which the next section adds. The owner decided "Update + all
settings".

- **The version.** The core built FreeJ2ME-Plus at baca76a4, a commit of
  its development branch 391 commits after release 1.52. It now builds
  52b25f75, the commit tagged 1.53 (2026-11-15), 39 commits later. Among
  them, those that change what a game sees: the frame limiter (a game that
  calls Thread.yield is now held back at most once a picture, where every
  yield waited before), drawing (fillPolygon, the REPLACE blending, DoJa's
  background colour), M3G (blended objects drawn back to front, MODULATE
  blending, the camera's depth range), LCDUI forms and command lists, MIDI
  volume and notes, record stores, and the "Move App to BG/FG" hotkey of
  FreeJ2ME-Plus's own window, which the next section offers.
- **The patches.** All three still apply. Two were written again because
  the lines around them moved (0001, the soundfont read whole; 0003, the
  Chinese text encodings); their changes are the same. 0002 (tickers and
  gauges above 60 pictures a second) is unchanged: upstream still moves
  them by 60 divided by the limit.
- **Save data.** 1.53 keeps a game's record stores under its suite name
  with the characters a folder name cannot have (\ / : * ? " < > |) turned
  into _ (upstream 7645a7aa). The front end put a project's save data under
  the name as it was, where such a game would not find it. It now puts it
  under the folder 1.53 uses, and takes save data an earlier core exported
  under the old name as well. New test `save:clean-name`: the test MIDlet,
  built a second time and named "Test/Two?", saves under rms/Test_Two_, and
  a project starts from that save data and from the same files under
  rms/Test/Two?/. Broken on purpose (the front end putting save data under
  the name as it was), it failed.
- **What it does to movies made before.** The same inputs through the core
  before (origin/main 333a479, FreeJ2ME-Plus baca76a4) and the updated one,
  compared at every report (the picture, the sound and the lag count; the
  test MIDlet of before for both). No run came out the same:
  - the test MIDlet, five runs (idle; keys, a touch and sound; Send; frame
    limits 15 and off): the sound differs from the first report, frame 10,
    in every report, and the lag count from frame 50: the game's pictures
    come on other frames (at frame 300, 149 lag frames before and 143 now
    in the run with keys);
  - Doom RPG, 1800 frames: the same pictures and lag up to frame 1350; from
    1380 two frames less lag and three pictures different, then the same
    screens again; the sound differs in 20 of 60 reports;
  - Baldur's Gate: its loading form is drawn differently from frame 30 to
    480, then the same pictures;
  - Angry Birds, Cars 2 and The Game of Life: the same pictures (but one of
    Angry Birds'), the lag count different from frames 180, 660 and 240;
  - EDGE EX at 360x640: the lag count different from frame 30, 8 of 60
    pictures different.

  1.53 changed how MIDI notes and volume are played (upstream ef4f78ba,
  d74d67f8), how LCDUI forms are drawn (5f79b1f7) and the frame limiter;
  which of the 39 commits moves which run was not traced. 1.53 is another
  machine, as the earlier change of the core's sound was (2026-10-17): a movie made with an earlier build can lose sync where
  the game's timing matters. A project records the version of the core it
  was made with, and Chimera keeps every version of a core side by side
  (Chimera's docs/core-manager.md), so such a movie still plays with the
  package it was made with.
- **The owner's decision on it** (user-decided, 2026-12-03): told of these
  measurements, the owner chose "Update now". The core moves to 1.53, and a
  movie made with an earlier build is played with the core version it was
  made with, which its project names and which Chimera keeps beside the new
  one.
- **Tested** on these files before the commit, with the package in a
  Chimera checkout and the five commercial games: the test script passed
  47 of its 48 tests and skipped none. The one that failed,
  `source:patched`, compares the submodule with the pin the repository has
  committed, which was still baca76a4 then.

## 2026-12-03 - MIDP FG/BG, the backlight, the text font and four M3G settings (user-decided, 2026-12-03, chimera#721)

The same request: the settings of FreeJ2ME-Plus's own window that the core
did not offer. The owner chose all of them. Each takes upstream's name, its
values and its default, and the defaults are the machine of before.

- **Screen Size** already offered every size 1.53 has (the 42 of
  2026-11-29; 1.53 added 480x360, which the core offered already). New
  test `package:screen-sizes`: the package's list is the one in the
  FreeJ2ME-Plus the core builds (`supportedResolutions` in its FJGUI.java),
  in its order, so a size upstream adds shows up as a failure. With the
  FreeJ2ME-Plus of before (baca76a4, 41 sizes) it fails.
- **MIDP FG/BG** (button "MIDP FG/BG", letter B, host key Z as in
  FreeJ2ME-Plus's window): a press sends the game to the background and the
  next brings it back. It is FreeJ2ME-Plus's own
  `MobilePlatform.hideRestoreApp` (new in 1.53): the screen's Canvas gets
  hideNotify and the MIDlet pauseApp, and FreeJ2ME lays a pale veil over
  the screen; brought back, showNotify and startApp. Upstream does nothing
  for a DoJa game, or when the screen is not a Canvas (a form or a list),
  and neither does the core. It acts on the frame the button goes down,
  once: held down, it does nothing more. (FreeJ2ME-Plus's own window acts
  when the key is let go; in a movie, the frame the button is pressed is
  the frame that acts.) It is the last button, after Send, so a movie made
  before keeps its columns. As with Send (2026-11-22), nothing of ours is
  added to the Java side: driver.c calls FreeJ2ME's method through JNI on
  the frame the button goes down, and looks it up on the first press, so a
  run that never presses it runs the same Java code as before it existed.
  Whether it was down the frame before is in the core's memory, so a
  savestate taken while it is held carries it.
- **Backlight Color** (`backlightColor`, FreeJ2ME's `backlightcolor`):
  White/Disabled (the default, as in FreeJ2ME-Plus's own window and in the
  core until now), Green, Cyan, Orange, Violet, Red. FreeJ2ME-Plus 1.53
  tints every picture with the colour, always (its check of whether the
  game turned the light on is commented out upstream): each pixel keeps
  only the parts of red, green and blue the colour has (a bitwise and).
  That is Java code, a loop over the screen's pixels at every picture, so
  it moves the machine's clock (patch 0002: the clock counts the Java code
  that runs); a game can also read the colour (mmpp.media.BackLight). Part
  of the machine.
- **Font Size Offset** (`fontSizeOffset`, `fontoffset`): -4 to +4 points,
  default 0. The game's fonts are that much larger or smaller, and a game
  measures its text with them. Part of the machine.
- **Use custom text font** (`customTextFont`, the system setting
  `textfont`) with the firmware `textfont.ttf`, asked for only when it is
  on, like the soundfont (2026-10-17): any TrueType font, the project
  records which file. The core puts it where FreeJ2ME looks
  (freej2me_system/customFont, the first .ttf there). FreeJ2ME goes on with
  its own font when the file is not a font; the core has Java read it as
  FreeJ2ME will (java.awt.Font.createFont, through JNI from driver.c) before
  the game starts, and refuses the project if it cannot. The font is in the
  machine's memory, in every savestate. Part of the machine.
- **M3G Anti-Aliasing, Bilinear Filtering, Dithering** (`m3gantialiasmode`,
  `m3gbilinearmode`, `m3gditheringmode`): Always Disabled, App-Controlled
  (the default), Force-Enabled. **M3G Mipmapping** (`m3gmipmapmode`):
  Always Disabled, App-Controlled, Force-Nearest, Force-Linear. They change
  what FreeJ2ME's 3D renderer draws and how long it takes. Part of the
  machine. Fog (`m3gdisablefog`) was not asked for and is not offered.
- **Handed over only when not the default.** FreeJ2ME's own settings file
  already holds the defaults, so core.c gives FreeJ2ME each of these only
  when a project changes it: at the defaults the Java machine is told
  nothing new.
- **Which are part of the machine.** Chimera's setting declarations have no
  flag for it (docs/graphics-settings.md in Chimera): every setting is
  recorded in the project and restarts the core when changed. As the
  porting guide asks, each description says it: all of these change what
  the Java machine computes, so each says "It is part of the machine, so a
  movie needs the same value."
- **Texts** in all 26 languages; the three M3G settings reuse the option
  labels of M3G Perspective Correction, which are the same words.

Tested. The test MIDlet learned what the new tests look at: bars as wide
as its default font is high and as the word "Width" is wide; squares for
hideNotify, showNotify, pauseApp and startApp again, and no drawing while
it is in the background, as a game would; and, from the frame 3 is
pressed, a 3D (M3G) scene of two checkered floors, the left asking for
nothing, the right for anti-aliasing, dithering (its render hints),
bilinear filtering and linear mipmaps (its texture). New tests, each of
which failed on the core before the change (the same script on the package
of FreeJ2ME-Plus 1.53 alone, unless said otherwise):

- `package:screen-sizes`: the package's 42 sizes are those of the
  FreeJ2ME-Plus the core builds, in its order. Against baca76a4's list (41
  sizes) it fails.
- `j2me:fg-bg`: pressed at frame 150, the screen is veiled at 180 and all
  30 frames from 180 to 210 are lag (15 without it); pressed again at 210,
  the MIDlet is back and shows hideNotify, showNotify, pauseApp and startApp;
  held for 120 frames it acts once (all 120 frames from 180 to 300 lag).
  Broken on purpose (acting on every frame it is held), it failed.
- `j2me:backlight`: at each of the five colours no pixel has a bit the
  colour lacks, where the untinted picture has some; White/Disabled given
  is the picture of before.
- `j2me:font-size`: the font's height 14, 18 and 23 pixels and "Width" 30,
  42 and 56 wide at -4, 0 and +4; 0 given is the default.
- `j2me:text-font`: with DejaVu Serif Bold (a font of the runtime) as the
  project's font, "Width" is 50 pixels wide (42 in the default font), and
  the run is the same saved and loaded around every frame.
- `j2me:m3g`: for each of the nine values that are not the default, which
  floor differs from the default run's at frame 120: forcing a thing on
  changes the left floor only, forcing it off the right one only,
  Force-Nearest both, Force-Linear the left only (the floors have 123
  colours).
- `settings:states`: every new setting changed, the 3D scene on, MIDP FG/BG
  held across frame 150: saved and loaded around every frame, and saved at
  150 and loaded into a new host, the run is the straight run. Broken on
  purpose (whether MIDP FG/BG was down kept in memory no state carries), it
  failed.
- `settings:freej2me` (extended): FreeJ2ME's own settings files hold the
  project's backlight, font offset, four M3G values and custom font. With
  the native runner of before, they held FreeJ2ME's defaults.
- `package:firmware`: the firmware the core reads is declared under the
  names it opens (soundfont.sf2, textfont.ttf), each asked for only with
  its setting on. With the declaration of before, or with the font
  declared under another id, it fails.
- `refused:no-textfont`, `refused:bad-textfont`, `refused:setting-value`.
- `engine:new-settings`: a project with every new setting changed, the font
  as its firmware and MIDP FG/BG pressed twice plays in Chimera's headless
  runner to the sandbox runner's picture. Broken on purpose (the package
  naming the button otherwise than the core, so the project's movie had no
  column to press it in), it failed. Declaring the font under another id did
  not make it fail: the runner is handed the file under its id, so that is
  what `package:firmware` is for.

At their defaults the new settings cost nothing: the package of 1.53 alone
and this one, given the same inputs (the test MIDlet of before, five runs,
and the six games), give the same pictures, sound and lag at every report.

A game: Doom RPG at its own 176x208 fills the picture (at 240x320 it sat
in the middle); MIDP FG/BG pressed at frame 1560 veils its screen, which
then stays still while its music plays on, and pressed at 1680 brings the
game back, on the pictures of a run without the presses. The same with the
two presses saved and loaded around every frame, and through Chimera's
headless runner, as a project, the same pictures at 1590 (in the
background) and 1710. EDGE EX was on its sound question, which it kept
drawing while in the background.

With the package in a Chimera checkout and the five commercial games, on
these files before the commit: the test script passed 58 of the 59 tests
it had then (`package:firmware` came after, and passes) and skipped none;
`source:patched` failed for the reason given in the previous section.
Chimera's contract tests passed (26), `check-core-texts.py` found all 126
keys, and the window test passed 3, its key bindings the 23 controls'.
Native and sandbox are not compared in this core, so a setting's effect
natively was only checked to reach FreeJ2ME's settings files. Not tried: a
commercial game that draws with M3G, a DoJa game, and Windows or macOS.

## 2026-12-03 - the savestate test taken apart (chimera#721)

CI's aarch64 job failed `settings:states` on be91a95, twice (run
47141721089): 54 passed, 1 failed, 5 skipped (the games), while x86-64
passed everything. The test said only that it failed: not which of its two
comparisons, where, or in what. There is no aarch64 machine here. An arm64
Ubuntu run through qemu-aarch64 in user mode (with proot) builds miniBox,
but miniBox's own tests fail there (15 of 33; the sandbox stops before the
guest starts), as its tracking of written pages by page protection does
not survive qemu's emulated protections. So no aarch64 run of this core
could be made, and the cause is not known yet.

So the test now says what happened, and is split so that the next aarch64
run names the setting:

- Each run of the same inputs is compared with the straight run twice:
  saved and loaded around every frame, and saved at frame 150 and loaded
  into a new host. The test says, for each, "the same", or from which
  report it differs and in which parts (picture, its size, sound, lag,
  memory), or that only the state at the end differs.
- One test a setting, each with every other at its default:
  `states:backlight` (Orange), `states:font-size` (+3), `states:text-font`
  (DejaVu Serif Bold), `states:m3g-scene` (the MIDlet's 3D scene, M3G
  settings at their defaults), `states:m3g-aa`, `states:m3g-bilinear`,
  `states:m3g-dithering` (each Force-Enabled, with the scene),
  `states:m3g-mipmap` (Force-Nearest, with the scene) and `states:fg-bg`
  (held from frame 140 to 159, across the new host, and pressed again at
  200). `settings:states` is all of them at once, as before.

Tested on x86-64, with the package in a Chimera checkout and the five
commercial games: the test script passed 69 of 69. Broken on purpose (a
count of the frames a process has run, kept in memory no state carries,
pressing Fire at the 200th when a new setting or button is in play), all
ten failed, each saying "saved and loaded around every frame: the same;
and saved at frame 150 and loaded into a new host: differs from report
200" with the parts (memory, and the picture for three of them), while
`box:session`, the same check with nothing new in play, passed.

## 2026-12-03 - where in the state (chimera#721)

CI's aarch64 run of 5feaab9 named it: the six tests with the MIDlet's 3D
(M3G) scene on failed, `states:m3g-scene` at the M3G defaults among them,
and every other passed, the custom font included. Each said that every
report was the same (picture, sound, lag, the Java heap) and only the state
at the end differed, saved and loaded around every frame and moved to a new
host alike. M3G is Java code and the Java heap was the same at the last
report, so what differs is outside the heap: memory the VM keeps for itself,
the threads' records, or the floating-point words, which miniBox keeps in
the state too.

So the test now says where. `run-wbx --state-out FILE` writes the state at
the end, and `tests/state-diff.py` reads two of them as miniBox writes them
(host.c, memblock.c, threading.c): the memory's page maps, each page's
bytes, the thread set, the floating-point words, the open files. For
memory it names the guest address and what is there: a section of
core.wbx, a guest stack, the sbrk heap, the mmap arena. A savestate test
whose state at the end differs prints that under its line.

Tested on x86-64 (jaffanator01): the test script passed 69 of 69. With a
count kept in memory no state carries written into a byte of .bss each
frame, and a division by zero at the 200th frame a process runs (which sets
a floating-point flag), the run moved to a new host gave the straight run's
reports, and the tool said "0x36f05c68db1, .bss of core.wbx: 1 byte(s)" (the
byte, by the symbol table) and that the floating-point words differ; saved
and loaded around every frame it said "the same". Two states of the same
run read as the same, and a byte changed by hand in a copy was found at
its address.

## 2026-12-04 - which mapping (chimera#721)

CI's aarch64 run of e651030 said the same for all six failing tests, both
ways: one byte differs, at 0x36f0bad8e0e, in the mmap arena, and nothing
else. A fixed place in memory the guest mapped for itself: what it is
depends on which mapping it is in, and the aarch64 layout differs from
x86-64's (core.wbx is another size, so the arena starts elsewhere).

So a savestate test whose memory differs now also says:

- for each such byte, the bytes around it in both states, and whether it
  is on a guest thread's stack (from the thread records: whose, and how far
  below or above its stack pointer);
- which of the guest's own mappings it is in: the straight run again with
  miniBox's trace of the guest's system calls, and the mmap that made it,
  its size, and which thread was made next (a thread's stack is the
  reservation made just before it).

Tested on x86-64: the test script passed 69 of 69. Broken on purpose (a
byte of a 1 MiB buffer the core allocates, written each frame from a count
no state carries), the run moved to a new host said "1 byte(s) from
+0xe2e" with the two values (0x2c and 0x96: frames 300 and 150 counted),
and "+0x5e2e into the mmap of 0x101000 bytes", the buffer; a byte flipped
by hand in a state on a thread's stack was named as "on thread 13's
stack, 0x1d30 bytes below its stack pointer".

## 2026-12-04 - a signed return address (chimera#721)

CI's aarch64 run of 7253833 named the place, the same in all six failing
tests: the byte is on the stack of the guest thread with tid 4 (a 1 MiB
stack, one of the Java machine's own threads), 0x3822 bytes below its stack
pointer, in a part of the stack no longer in use. The 8 bytes around it are
a return address into the code, 0x36f0066e540, and the byte that differs is
its second-highest: 0x45 in the straight run, 0x38, 0x59, 0x63 and 0x2c in
the others.

That is pointer authentication, which aarch64 CPUs from ARMv8.3 on have: a
function built with it signs its return address with a key the kernel picks
for each process, in the address's unused top bits. This core builds
nothing with it: build-guest.py drops the JDK's own -mbranch-protection and
adds miniBox's flags, -mbranch-protection=none among them, and
build-guest.sh builds libffi and the core's C with the same flags. But
every aarch64 core links libgcc, which Ubuntu builds with signing, and
musl's printf of a floating-point number calls libgcc for its long double
arithmetic (__multf3 and the others; in the package CI built on 2026-12-03,
fmt_fp is at 0x36f0066d8b8, beside that address). That package has 155
signing instructions, every one in a libgcc function. Which call in a run
of the 3D scene leaves the address behind was not traced.

Fixed in miniBox (108521d), which this core gets through Chimera
(8f57bff): wbx-tp-rewrite.py, which build-guest.sh runs on an aarch64
core.wbx, turns each of those instructions into a nop, and check-wbx.sh,
which build-guest.sh runs next, refuses an aarch64 core.wbx that still
signs. Nothing in this repository changes for it. On x86-64 nothing changes
at all. Tested on x86-64 with the aarch64 package from CI: 155 such
instructions before the new tool, none after, and no other word changed.
Not proved yet: the savestate tests on the arm64 runners. CI's aarch64 run
on Chimera's commit is that check.

## 2026-12-07 - MIDI music too fast: a frame was longer than 1/60 s (chimera#730)

A user reported that the music of Need for Speed: Most Wanted (EA, 2006)
plays faster in the core than in FreeJ2ME-Plus 1.53 on Java 8, more so
with their own soundfont than with Java's sounds. A commenter found another
game's title tune at the right speed. The game is not here; the reporter's
two projects were read (their settings and inputs), not run.

- **The cause, in the core's front end.** Java's MIDI sequencer keeps time
  by the clock (RealTimeSequencer reads System.nanoTime about every
  millisecond and sends the notes that are due). The sound of a frame is
  always 735 samples, 1/60 s. So the music plays at its tempo only if a
  frame is 1/60 s of the machine's clock. It was longer: `Frontend.frame`
  slept a whole 1/60 s whatever the frame's own work had taken - the keys,
  the copy of the picture, the mix of every sound line (one a MIDI
  synthesizer) - and the clock moved on through that work, as every piece of
  Java code costs time (patch 0002), and as the synthesizer and the game's
  threads ran between this thread's steps (miniBox runs one thread at a
  time and adds each one's time to the one clock). How much longer depends
  on what runs in that time: more synthesizers made it longer (measured
  below); a soundfont with more to compute for each note, as the reporter
  had, presumably too (not measured). Not upstream's, and not OpenJDK 21's:
  on a real machine the clock and the sound card both run in real time.
- **Measured** with a new test MIDlet, the tempo MIDlet, which plays a
  file whose tempo changes half way (a note every 0.5 s, then every 0.3 s)
  while a thread of its keeps the machine busy (Num 1 stops it): the time
  between its notes, as the sound of 1200 frames has them (the
  median of about 20 gaps of each kind):

  | run (frames 120 to 1200)              | notes 0.5 s apart | notes 0.3 s apart |
  |---------------------------------------|-------------------|-------------------|
  | before, busy, 4 MIDI synthesizers     | 0.45 s            | 0.27 s            |
  | before, idle (Num 1), 4 synthesizers  | 0.45 s            | 0.27 s            |
  | before, busy, 1 synthesizer           | 0.48 s            | 0.29 s            |
  | after, each of the three              | 0.50 s            | 0.30 s            |

  So the music was about a tenth too fast at the default 4 synthesizers
  (each one's sound line is mixed in the frame's own work), a few hundredths
  at 1; the tempo change itself was played right, as was the file's
  division (96 ticks a beat). Neither the sequencer, the synthesizer nor
  FreeJ2ME-Plus is at fault.
- **The fix.** A frame now sleeps until 1/60 s after the last frame was due
  to end, not 1/60 s from when it sleeps: the time the frame's own work
  took is taken off its sleep. Over any stretch of frames the clock moves
  1/60 s a frame, as long as the machine is not busy for longer than a
  whole frame in one frame; a frame that runs over by more than a frame
  does not sleep, and is not made up for after (a game that does a second
  of work in a key press would otherwise get frames with no time in them
  for a while). Nothing reads the host's clock, so the machine is the same
  in every run.
- **What it changes.** Every game's timing, not only its music. A frame
  was about a tenth longer than 1/60 s of the machine's clock (with the
  default 4 synthesizers), so a game that times itself by the clock got a
  tenth more of its time each frame. Now it does not, and a game gets to
  each screen about 1.1 times as many frames in: Doom RPG's screens that
  came at frames 450, 660, 900, 1110 and 1320 now come at 510, 750, 990,
  1230 and 1470, the same pictures; Baldur's Gate's loading screens at 510
  to 570 instead of 450 to 510. A movie made with an earlier build will not
  play back the same where the game's timing matters; it plays with the
  core version it was made with, which its project names and which Chimera
  keeps beside the new one (as for 1.53, 2026-12-03). The machine is still
  the same in every run: nothing reads the host's clock.
- **Tests.** New: `j2me:tempo`, the tempo MIDlet for 1200 frames, busy and
  idle, its notes 0.5 and 0.3 s apart in the sound within 15 ms (the median
  gap). Broken on purpose: the same test on the core without the fix
  failed (0.45 and 0.27 s, busy and idle), and passed with it. Changed for
  the new timing, as the games are later in frames: the game tests run 1.1
  times as many frames with their presses 1.1 times later (990 frames and
  Fire at 330, 495, 660 and 825; Doom RPG 1980 frames and Fire at 1056,
  1320, 1485 and 1650, a report every 33), else Baldur's Gate showed 3
  pictures of the 4 asked for and Doom RPG's first Fire came before its
  sound question; and `j2me:fg-bg` presses MIDP FG/BG the second time at
  frame 211 instead of 210, as the MIDlet now draws in the very frame it
  is brought back, which the 30 frames it counts included.
- **A game gets less of the clock in a frame than before**, since the
  frame no longer stretches. The test MIDlet, which draws and then sleeps
  33 ms, gave a new picture in 153 of 300 frames before and 123 now with
  Sound off (lag frames 147 and 177), and in 150 and 101 with the default 4
  synthesizers (lag 150 and 199; `j2me:lag` allowed up to 200 at Frame
  Limit 60: see the next section). With
  music the drop is larger, because the Java synthesizer's work counts on
  the same clock, as everything in the machine does; on a phone the music
  chip costs the game nothing. Whether the synthesizer's threads should be
  left off the clock is a question of its own, not taken up here.
- **Tested** on these files before the commit, with the package in a
  Chimera checkout and the five commercial games: the test script passed
  70 of 70, the window test 3 of 3 (Doom RPG included), Chimera's package
  checks (27) and `check-core-texts.py` (126 keys) passed. Not tried: the
  game of the report, which is not here; a custom soundfont's share of the
  speed-up; aarch64 (no machine here: CI's arm64 job is the check), and
  Windows and macOS.

## 2026-12-07 - Repaint on MIDP Display setCurrent on for a new project (user-decided, 2026-12-07, chimera#735)

A user asked for FreeJ2ME-Plus's "Repaint on MIDP Display setCurrent"
compatibility setting to be on by default: FreeJ2ME-Plus leaves it off, as
the MIDP specification does not ask for the repaint, but real phones do it,
and many games need it (the user names Need for Speed: Most Wanted, Battle
City and Impossible Mission). The owner decided it on 2026-12-07.

- The package's default is now on, and so is the core's own when the
  settings leave it out (the sandbox runner with `{}`).
- **A project made before keeps it off.** Chimera's New Project window
  records every setting it shows at its value, so every project made before
  holds `"compatRepaintOnSetCurrent": false`, and Chimera hands the core that
  value, not the package's default (Chimera's docs/project.md, "Settings").
  Only a project made after the change, or one made by hand that leaves the
  setting out, gets it on.
- Upstream's own note at the setting (Display.java) names Need for Speed
  Most Wanted and Ratatouille as games that expect the repaint, and says
  it breaks others; so it stays a setting, on unless a project says off.
- **Tests.** The tempo MIDlet (2026-12-07, chimera#730) now draws a red
  square once the phone has called its paint(), which it never asks for:
  FreeJ2ME does when the setting is on and the screen comes forward.
  `j2me:repaint`: with the settings left out the square is there, with
  `"compatRepaintOnSetCurrent": false` it is not. `engine:old-project`: a
  project that recorded the setting off, as every project made before did,
  plays in Chimera's headless runner without the square, and a new project
  (the package's defaults, as the New Project window writes them) with it;
  each is the sandbox runner's picture at frame 60.
  `settings:repaint-default`: the package declares it on, and natively
  FreeJ2ME's own settings file says on when the setting is left out;
  `settings:freej2me` now gives it false and finds off. Broken on purpose:
  run with the core, the native runner, the package and the declarations
  of before (the setting off by default), all three new tests failed, and
  with these they passed.
- **`j2me:lag` changed.** With the repaint on, the test MIDlet at Frame
  Limit 60 had 238 lag frames of 300 (199 with it off), over the 200 the
  test allowed. Its pictures come in bursts since the previous section: a
  frame-by-frame count shows, in each second, half the frames or more with
  no picture, with the repaint on or off (why was not traced). So the test
  no longer rests on the MIDlet's own rate: at Frame Limit 60 it allows
  100 to 250, at 15 it asks for at least 225 (at most 75 pictures in 300
  frames at 15 a second; 226 measured), at 2 as before.
- **Tested** on these files before the commit, with the package in a
  Chimera checkout and the five commercial games: the test script passed
  73 of 73, the window test 3 of 3 (Doom RPG included), Chimera's package
  checks (27) and `check-core-texts.py` (126 keys) passed. Not tried: the
  games the user names, which are not here; aarch64, Windows and macOS.

## 2026-12-07 - GeneralUser GS, the soundfont of a new project (user-decided, 2026-12-07, chimera#735)

The same user asked for a better soundfont than the sounds Java's
synthesizer makes for itself, naming GeneralUser GS. The owner decided to
ship it as the default, if its licence allows, keeping "Use custom MIDI
soundfont" for a user's own.

- **The licence.** GeneralUser GS 2.0.3, by S. Christian Collins, licence
  v2.0 (its documentation/LICENSE.txt): "You may use GeneralUser GS without
  restriction for your own music creation, private or commercial ... Please
  feel free to use it in your software projects, and to modify the
  SoundFont bank or its packaging to suit your needs." That allows it in a
  package. The licence also says the origin of some samples is not certain
  (taken from free soundbanks on the web, none from commercial ones, no
  complaint since 2000), and asks that a website not link directly to the
  download files. The package carries the licence text
  (package-licenses.json).
- **Where it comes from.** The author's own repository,
  github.com/mrbumpy409/GeneralUser-GS, which his web page names and which
  he keeps "for automated packaging": a shallow submodule,
  `extern/generaluser-gs`, at 684543d5 (2.0.3, documentation r6).
  `build-java.sh` checks the file against `waterbox/generaluser-gs.sha256`
  and puts it in the runtime at lib/soundfonts (not lib/audio, where Java's
  synthesizer would take it for its own).
- **How old projects keep Java's sounds.** A new setting would not do it:
  a project made before does not have it, and Chimera gives the core the
  package's default for a setting a project does not have (it composes the
  defaults with the project's values), so an old project would have played
  with GeneralUser GS. So the choice is a value of the Sound setting, which
  every project made before recorded as "on": Sound is now "On, GeneralUser
  GS sounds" (`generaluser`, the default), "On, Java's built-in sounds"
  (`on`, the old value, unchanged) or "Off". "Use custom MIDI soundfont"
  takes the place of either, as before.
- **Made whole, it does not fit.** Java's synthesizer (Gervill) makes every
  instrument of a soundfont when the soundfont is loaded, and FreeJ2ME loads
  it into each of its 4 synthesizers. With GeneralUser GS that ran out of
  memory in a Java heap of 64, 128, 192 and 256 MB, and in 384 MB with MIDI
  Synthesizers 1; in 768 MB it kept about 550 MB, took about 50 s of the
  machine's clock to load and 264 s of jaffanator01's time to run 300
  frames (Java's own sounds: 6 s), and the host process used 1.8 GB. The
  same is true of GeneralUser GS given as a project's own soundfont today.
- **Made on first use (the owner's choice, 2026-12-07).** A machine whose
  Sound is "generaluser" gets a jar of its own on its class path,
  `gs.jar` (`java-gs/`), and Java's MIDI system is told to take its
  synthesizers from it (`javax.sound.midi.Synthesizer`). Each is one of
  Gervill's, wrapped: `loadAllInstruments` only takes note of the
  soundfont, and every program change and note on its way in - through
  the receiver the sequencer plays into, and through the channels FreeJ2ME
  plays tones on - first makes the instrument Gervill will look for, by
  the channel's bank and program, channel 10 for drums, with Gervill's own
  fallbacks (an instrument of the soundfont first, else one already loaded,
  Java's own). It is made on the thread that sends the note (the
  sequencer's, the game's), not on the one that renders the sound. It all
  runs on the machine's one clock, so an instrument is made at the same
  point in every run, and it lives in the Java heap, which a savestate
  carries. The heap is 128 MB with Sound "generaluser" (64 MB otherwise),
  as the soundfont's samples, 31 MB, are in it. A project's own soundfont
  is made on first use the same way when Sound is "generaluser", so a large
  one fits; with Sound "on" it is made whole in 64 MB, as before.
- **Why not in the class library.** It was first done there: a patch to
  Gervill (SoftInstrument made its performers on first use, switched on
  through Gervill's large mode). It worked, but it changed the machine of
  Java's own sounds: Doom RPG with Sound "on" played other sound from frame
  1375 of 1800 (the pictures and lag the same). Any change to the class
  library's java.desktop module did that, an unused private method added
  to SoftInstrument too; the JDK built again from scratch without a change
  gave the same lib/modules byte for byte and the same run. Which Java code
  costs more or less with another class library was not traced. So the
  class library is left as it is, and so are the jars a machine with
  Java's sounds has: `gs.jar` is a third jar, on the class path only with
  Sound "generaluser". (`frontend.jar` gains nothing for the same reason.)
- **Old projects are the machine of before.** The core of 07bf467 and this
  one, Sound "on" and Repaint on MIDP Display setCurrent off (what a
  project made before has): the test MIDlet for 600 frames with keys, a
  tone and a beep, and Doom RPG for 1800 frames with its sound question
  answered and its music, gave the same pictures, sound and lag at every
  report; only the Java heap's digest differs (addresses of the core's own
  memory, as in earlier sections).
- **Measured** on jaffanator01 (busy with other jobs), the test MIDlet
  unless said:

  | | Java's own sounds | GeneralUser GS |
  |---|---|---|
  | the first frame, from the start of the process | 5.4 s | 8.9 s |
  | the Java heap | 64 MB | 128 MB |
  | the heap in use after loading and a tune (natively, GC log) | - | about 46 MB |
  | a savestate after 600 frames | 31 MB | 63 MB |
  | the host process, 600 frames | 368 MB | 581 MB |
  | the tune heard from frame | 3 | 7 |

  Doom RPG with GeneralUser GS for 1980 frames: a savestate of 60 MB. The
  tune starts 4 frames later as its instrument is made when its first note
  comes. The tempo MIDlet plays its notes 0.50 and 0.30 s apart with
  GeneralUser GS too.
- **The package** grows from 35,095,322 bytes to 64,339,224 bytes: the soundfont
  is 32.3 MB, 29.2 MB compressed, in the core's pack, out of every
  savestate (the samples Java reads from it are in the heap).
- **Tests.** New: `package:sound` (the three values, the default, their
  labels, and the soundfont in the runtime is the one
  `generaluser-gs.sha256` names); `j2me:generaluser` (left at its default,
  the tune plays with GeneralUser GS, another sound than with "on", no
  silent frame once it starts, the same saved and loaded around every
  frame); `states:generaluser` (the tempo MIDlet's second tune, Num 3 at
  frame 200, plays an organ and drums the first never used; saved at
  frame 150, before they are made, and loaded into a new host, and saved
  and loaded around every frame, the run is the straight run, its sound
  included); `j2me:large-soundfont` (GeneralUser GS as a project's own
  soundfont plays). Extended: `j2me:tempo` also with Java's own sounds,
  `engine:old-project` also records Sound "on". Changed: `memory:heap`
  finds the 128 MB heap of the default; `j2me:lag` asks for at least 224
  lag frames at Frame Limit 15 (224 measured: 75 pictures and one at the
  start). Broken on purpose, each failed: `package:sound` given another
  sha256; `j2me:generaluser` with the default run given Java's sounds;
  `states:generaluser` with the run moved to a new host pressing Num 3 a
  frame later ("differs from report 200"); `j2me:large-soundfont` with
  Sound "on" (OutOfMemoryError, no report); the new `j2me:tempo` run on
  the core before 2026-12-07 (0.45 and 0.27 s); `engine:old-project` with
  a Sound value the core does not take (refused). Nothing in a machine
  with Java's sounds keeps an instrument outside the Java heap, so
  `states:generaluser` could not be broken by a change that loses one.
- **Tested** on these files before the commit, with the package in a
  Chimera checkout and the five commercial games: the test script passed
  76 of 77; `source:patched` failed as the new submodule's pin was not
  committed yet (it compares the submodules with the committed pins; run
  after the commit, it passed). The window test passed 3 of 3 (Doom RPG
  included, now with GeneralUser GS), Chimera's package checks and
  `check-core-texts.py` (129 keys) passed. Not tried: aarch64 (CI's arm64
  job is the check), Windows and macOS; a game whose music changes
  instruments often (the cost of each first use was measured only in the
  test MIDlets and Doom RPG); a soundfont other than GeneralUser GS made on
  first use.

## 2026-11-28 - libffi leaves x18 alone on aarch64

x18 is not the guest's (miniBox's MACHINE-SPEC, "aarch64"): Windows keeps
the thread's TEB in it and macOS zeroes it when it likes, so the core is
built with `-ffixed-x18`. libffi's assembly does not care about compiler
flags: on aarch64 its Go closures pass their static chain in x18, so
`ffi_call_SYSV` wrote it (1 instruction) and `ffi_go_closure_SYSV` read it
(2). Found by scanning the aarch64 nightly of 2026-11-28 for instructions
that touch x18; that `ffi_call_SYSV` runs on every native call the VM makes
is what made it matter.

- **libffi patch 0001** turns Go closures off on aarch64, which is what
  libffi already does on Apple systems and Windows, for the same reason ("iOS
  and Windows reserve x18 for the system"). HotSpot's Zero never makes a Go
  closure (OpenJDK turns them off itself on Apple systems), and the layout of
  `ffi_cif` does not depend on them, so nothing else changes. x86-64 uses
  another file and is not touched.
- **`build-guest.sh` builds libffi with its patches.** It built libffi from
  the submodule's commit alone, and kept a built libffi forever; now it lays
  `patches/libffi` over the commit and builds again when either changes
  (what was built is named in `libffi/.built-from`).
- **Measured**: libffi built for the guest as `build-guest.sh` builds it,
  without the patch: `ffi_go_closure_SYSV` 2 and `ffi_call_SYSV` 1
  instructions using x18, as in the nightly; with it: none, and no Go
  closure symbols. miniBox's `check-wbx.sh` fails an aarch64 core that
  touches x18 (chimera-common-minibox#15); with that change in, it would have
  failed this core's nightly on exactly these three, beside libgcc's
  `__multf3` and `__divtf3`, which that change fixes.
- **The patch was skipped at first, and nothing said so.** `build/` is
  inside this repository, and `git apply` run in a folder of a repository
  takes the patch's paths from the repository's top and skips every file
  outside that folder without an error: the first core built had libffi
  unpatched. miniBox's new check failed it (`ffi_go_closure_SYSV` 2,
  `ffi_call_SYSV` 1). `build-guest.sh` now keeps git from looking above the
  copy (`GIT_CEILING_DIRECTORIES`) and stops when a patch applies to nothing.
- **libffi installs into `lib` on any distribution.** Its library went to
  `lib/../$(gcc -print-multi-os-directory)`, which is `lib64` on Fedora, and
  the link, which reads `libffi/lib`, did not find it.
  `--disable-multi-os-directory` keeps it in `lib`; on Ubuntu, which says
  `../lib`, nothing changes. libffi is also built again when this script
  changes (its configure options), not only its commit or patches.
- **The core**, built on Fedora Asahi (Apple M1, aarch64) against miniBox
  with chimera-common-minibox#15: `check-wbx.sh` finds no x18 and the test
  script passed 39, failed 0 and skipped 5 (the games, which are not on
  this machine).
- **Not tried**: Windows on aarch64 and an Apple silicon Mac; a commercial
  game.

## 2026-12-09 - what chimera#326's boxes were (chimera#735)

chimera#735 asked again whether GBK and Big5 are needed: upstream
FreeJ2ME-Plus shows the Nokia N73 and Sony Ericsson K790c builds of the game
of chimera#326 (Journey to the West, Platinum Edition, by MIG; CRC32
8aca46ea and 4a2a9426) with ISO_8859_1, the default encoding. The game is
not here, so this was measured with a new test MIDlet of our own
(`tests/midlet/src/TextMIDlet.java`, `test-text.jar`): a Chinese sentence
(see the last point) got the ways a game gets text - in its
classes, from a UTF-8 file, with `readUTF`, through a `Reader`, and GBK and
Big5 bytes read with the default encoding - and, for each, whether it is the
right text and how many of its characters draw as the box Java draws for a
character no font has.

- **chimera#326's picture shows the text read right.** Most of its sentence
  is the right Chinese characters; the boxes are only where a Simplified
  character is not in IPAex Gothic, the Japanese font. The core had no GBK
  then, so the game ran with ISO_8859_1. Text read with the wrong encoding
  comes out as other letters, not boxes: GBK bytes read as ISO_8859_1 are
  Latin-1 letters (with no box among them).
- **The boxes were the fonts.** The core without Droid Sans Fallback, as it
  was when chimera#326 was reported, draws the sentence with 4 boxes out of
  38 characters with ISO_8859_1, and still 4 with GBK. Upstream
  FreeJ2ME-Plus (1.53, the commit this core builds, and devel 86a996d6, its
  newest), run without a window with ISO_8859_1 and a machine's fonts
  limited to DejaVu and IPAex Gothic, draws the same 4 boxes; with DejaVu
  only, 38; with DejaVu and Droid Sans Fallback, or all the fonts the build
  container has, none. Upstream draws with Java's logical fonts, which take
  any font installed on the computer, so on a computer with a Chinese font
  it shows the text. The core has its own fonts, and Droid Sans Fallback
  (80db8b0) is what fixed chimera#326.
- **The core today** draws the sentence with no box with ISO_8859_1 (and
  "auto"), every way but the GBK and Big5 bytes read with the default
  encoding. GBK and Big5 change nothing for text kept as Unicode.
- **Bytes kept in a String** (as games keep levels or saves), 256 bytes, one
  of each value, made a String and back: with ISO_8859_1 the same 256
  bytes; with GBK a String of 193 characters and other bytes, Big5 211,
  EUC_KR 211, Shift_JIS 236, and a loop reading the String a character a
  byte throws StringIndexOutOfBoundsException with each of these four. A
  game made for a phone whose encoding was ISO_8859_1 that does this would
  fail with any of them. The same happens in upstream with its Shift_JIS
  and EUC_KR.
- New test `j2me:chinese-unicode`: the text MIDlet with the default
  encoding; its square is green when the Unicode text is right and every
  character has a picture. Broken on purpose once: with Droid Sans Fallback
  left out of the font table it was red (4 boxes a line), and the test
  failed.
- GBK and Big5 were left as they were in this round; the owner decided
  after it (next section).
- Not tried: the game itself, which is not here.
- The numbers above were measured with a line of the game's dialogue,
  typed from chimera#326's picture. So that no game's text is in the
  repository, the MIDlet's sentence is now a made-up one of 28 characters
  (same day). With it, the core without Droid Sans Fallback draws 12 boxes
  with ISO_8859_1 and with GBK, and the core today none; the round trips
  are as above. `j2me:chinese-unicode` passed with it, failed with Droid
  Sans Fallback left out of the font table, and passed again with it put
  back.

## 2026-12-09 - GBK and Big5 removed (user-decided, 2026-12-09, chimera#735)

The owner decided to remove the GBK and Big5 text encodings completely,
after the section above showed that Chinese text never needed them and that
they change what a game gets back from bytes kept in a String, which can
crash a game made for a phone whose encoding was ISO_8859_1.

- **What changed.** Text Encoding offers `auto`, `ISO_8859_1`,
  `Shift_JIS` and `EUC_KR`, as FreeJ2ME-Plus does. Patch 0003 (the two
  encodings in FreeJ2ME-Plus) is gone. The setting's description, in all 26
  languages, says Chinese games use `auto` and their text shows with the
  core's Chinese font. Any other value a project holds is refused as an
  unknown value (`error.setting_value`), as other settings' are.
- **Projects that chose GBK or Big5 are refused**, with a message of their
  own (`error.text_encoding_removed`, in all 26 languages): GBK and Big5
  were removed because Chinese text never needed them and they could make
  games crash; make a new project with Text Encoding "auto"; this project's
  movie cannot be played with this core any more. They are not started with
  another encoding instead, because then the machine would not be the one
  the movie was recorded on, and nobody would know. The consequence, which
  the owner accepted: such a project cannot be opened with this core any
  more, and its movie cannot be played. Chimera cannot change it either:
  File > Project Settings needs the project's machine running (Chimera's
  `source/ui/qt/Main.qml`, the action is enabled only while a machine is
  open), and a project whose core refuses to start is closed with "Cannot
  open the project" (`session_vm.cpp`, `session.machine_not_opened`).
- **Tests.** `refused:gbk` and `refused:big5`: a project of the test MIDlet
  that recorded the encoding is refused with that message.
  `engine:removed-encoding`: the same projects in Chimera's headless runner
  do not open, and it shows the message in words.
  `package:text-encodings`: the setting's values are the four, and every
  language has the refusal's text and a description naming neither
  encoding. `j2me:big5` (Big5 starts) is gone, and `j2me:chinese` now
  checks only that the test MIDlet's GBK bytes read with the default are
  Latin-1 letters. `j2me:chinese-unicode` is unchanged.

## 2026-12-11 - Chimera's turbo states check

Chimera's Turbo seek runs frames without drawing them
(`SetRenderingEnabled(0)`) and stores states on the way; each must be the
same bytes as a state stored after the same frames drawn (the owner decided
on 2026-12-10 that every core's test script checks this). This core passes
as it is: the picture and the turned picture are on the invisible heap
(`alloc_invisible`), and the drawing switch `g_render` is written and never
read, so the compiler leaves it out. The test script now runs the check as
`engine:turbo-states` (`chimera-run --check-turbo-states 100,150,200` on
the test MIDlet's project, whose picture changes at frames 60 and 70), and
CI asks for it by name.

## 2026-12-23 - Class.forName on com.sprintpcs.* (user-decided, 2026-12-23, chimera#867)

A user reported that Demon Slayer 4 cannot start a new game on the core:
the sound question answers and the title screen appears, but pressing Fire
or 5 on New Game does nothing (chimera#867). The same bug was reported
against upstream FreeJ2ME-Plus 1.53 (TASEmulators/freej2me-plus#336):
the game runs an anti-emulator check when starting a new game that calls
`Class.forName("com.sprintpcs.util.System")` and refuses to start if the
class resolves. Emulators that lack `com.sprintpcs.*` throw
`ClassNotFoundException` and pass the check; FreeJ2ME-Plus implements
Sprint PCS classes, so 1.53 returned the class.

Upstream fixed this the day after 1.53 in commits `e7e02305` and
`f4e04d7b` (for 1.54): `MIDletLoader` instruments single-argument
`Class.forName(String)` calls to run `MIDletEnhancements.checkClassName`
before the lookup, throwing `ClassNotFoundException` for any name starting
with `com.sprintpcs.` while leaving direct references to `com.sprintpcs.*`
and normal `Class.forName` calls (including the MIDlet's own classes)
intact.

- **The owner's decision** (user-decided, 2026-12-23): backport upstream
  commits `e7e02305` and `f4e04d7b` as a patch on top of FreeJ2ME-Plus
  1.53 (`patches/freej2me-plus/0003-bypass-sprintpcs-drm-check.patch`),
  keeping `extern/freej2me-plus` pinned at release 1.53 (`52b25f75`)
  rather than pulling in unreleased post-1.53 commits. The patch can be
  dropped when the core moves to 1.54.
- **Test.** New `tests/midlet/src/ClassCheckMIDlet.java`
  (`test-classcheck.jar`) and test `j2me:class-lookup` in
  `waterbox/run-gate.sh` (also checked by name in CI). It verifies five
  cases: `Class.forName("com.sprintpcs.util.System")` and a runtime-built
  `Class.forName("com.sprintpcs.media.Clip")` both throw
  `ClassNotFoundException`; `Class.forName("java.lang.String")` and
  `Class.forName("ClassCheckMIDlet")` still resolve; and a direct call to
  `com.sprintpcs.util.System.getSystemState("probe")` still succeeds.
  Run on the unpatched 1.53 core before applying patch 0003,
  `j2me:class-lookup` failed (`red/red/red/green/green/green`, both
  `com.sprintpcs.*` lookups loaded instead of throwing); with patch 0003
  applied, it passed (`green/green/green/green/green/green`).
- **Measured** on Linux x86-64 against Chimera `acc41af`: `run-gate.sh`
  passed 78, failed 0, skipped 5 (the commercial games, not in
  `tests/games-local`); `tests/run-frontend.sh` passed 2, failed 0,
  skipped 1 (Doom RPG); `test-packages` passed 28, failed 0.
- **Not tried locally:** Demon Slayer 4 itself (not in the repository),
  and Windows, macOS, and aarch64 (CI builds and tests Linux x86-64 and
  Linux aarch64).

## Not done

- **Games** were run to their menus and a little further (above); none
  was played through.
- **DoJa (i-appli)** games: not tried, for want of one. Their scratchpad
  (DoJa's save data) is not in the export yet.
- At start-up something in the JDK asks for a socket (IPv4, stream), which
  the sandbox refuses and says so once; not traced yet.
- FreeJ2ME's speed settings and its M3G fog setting are not offered.
  (Its rotation is, since 2026-11-29, and its other M3G settings, its
  backlight and its fonts since 2026-12-03.)
