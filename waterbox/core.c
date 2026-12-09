/* core.c - FreeJ2ME-Plus as a Chimera core: the functions Chimera calls.
 *
 * FreeJ2ME-Plus is written in Java. The core is a Java VM (OpenJDK's Zero,
 * the interpreter-only HotSpot, linked in whole) running FreeJ2ME and a
 * small front end of ours (java/chimera/Frontend.java), driven a frame at a
 * time by driver.c. This file reads the project (the game, the settings),
 * starts the VM with the options the machine needs, turns Chimera's
 * controls into FreeJ2ME's keys and touches, and hands back the picture and
 * the sound.
 *
 * The same file is compiled for the sandbox (CHIMERA_GUEST) and for the
 * native runner, which links the host's own Zero VM.
 * SPDX-License-Identifier: MIT
 */
#include <errno.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <sys/stat.h>

#include <emulibc.h>
#include <waterbox_settings.h>
#include <waterbox_slots.h>

#include "driver.h"

/* this core's windows in Chimera's Emulator menu: miniBox's ready-made Export
 * Save Data, built on its exports (Chimera has no tool of its own for a core,
 * Chimera issue 610) */
#define WBX_WINDOWS_IMPLEMENTATION
#include <waterbox_windows.h>

#ifdef CHIMERA_GUEST
#include "memfs.h"
/* spec 3: the machine's own clock and timed waits (miniBox MACHINE-SPEC) */
__attribute__((visibility("default"))) __attribute__((used)) const uint32_t __wbx_machine_spec = 3;
/* the pack of the runtime's files, built in by pack.S */
extern const unsigned char chimera_pack[], chimera_pack_end[];
#define CORE_HOME "/jdk"
#define CORE_CLASSPATH "/chimera/freej2me.jar:/chimera/frontend.jar"
#define CORE_GSJAR "/chimera/gs.jar"
#endif
/* the native runner names its own (run-native.c's build) */
#ifndef CORE_HOME
#error CORE_HOME: where the Java runtime is
#endif

/* A text a person reads is a key of languages/en.json, each of its
 * arguments after a TEXT_ARG (chimera docs/translations.md). TEXT_ARG is a
 * string of its own so the byte after it is never read as more of its hex. */
#define TEXT_ARG "\x1f"

static char g_loadError[1024];

/* ---- the controls -------------------------------------------------------
 * A phone's keys, in the order Chimera shows them, each with the index
 * FreeJ2ME gives it (Mobile.getMobileKey; the Phone Keys setting turns
 * those into each maker's key codes), and the touch screen. */
static const struct { const char *name; int fj; } kKeys[] = {
	{ "Up", 0 }, { "Down", 1 }, { "Left", 2 }, { "Right", 3 }, { "Fire", 7 },
	{ "Left Soft", 9 }, { "Right Soft", 8 },
	{ "Num 1", 10 }, { "Num 2", 14 }, { "Num 3", 11 }, { "Num 4", 15 }, { "Num 5", 18 },
	{ "Num 6", 16 }, { "Num 7", 5 }, { "Num 8", 17 }, { "Num 9", 4 },
	{ "Star", 12 }, { "Num 0", 6 }, { "Pound", 13 }, { "Clear", 19 },
};
#define KEY_COUNT ((int)(sizeof kKeys / sizeof kKeys[0]))
#define BUTTON_TOUCH KEY_COUNT
/* Send, the call key, comes after Touch so that every button a movie or a
 * project made before knows keeps its place (a movie's entry is read by
 * position). It is not one of the keys frame() takes: the driver tells the
 * game of it in a call of its own, on the frame it changes only. */
#define BUTTON_SEND (KEY_COUNT + 1)
/* MIDP FG/BG (chimera#721): FreeJ2ME-Plus's "Move App to BG/FG", which
 * sends the game to the background and brings it back, a press each. It
 * comes last, after Send, for the same reason, and the driver tells
 * FreeJ2ME of it in a call of its own, on the frame it is pressed only. */
#define BUTTON_FGBG (KEY_COUNT + 2)
#define BUTTON_COUNT (KEY_COUNT + 3)
static int g_held[BUTTON_COUNT];

/* where the screen is touched, a fraction of the picture from 0 to 65535 */
enum { kTouchX, kTouchY, kAxes };
static const char *const kAxisNames[kAxes] = { "Touch X", "Touch Y" };
static int g_axis[kAxes] = { 32768, 32768 };

/* ---- the picture and the sound ---- */
#define MAX_PIXELS (1024 * 1024)
static uint32_t *g_picture;
/* Screen Rotation (chimera#684): the phone's screen turned a quarter turn at
 * a time, clockwise, as FreeJ2ME's own "rotate" does when it shows the
 * screen. The game is not told; it draws for the screen it was given, and
 * the picture is turned here, into g_rotated. 0 leaves everything as it was
 * before the setting existed. */
static int g_rotation;
static uint32_t *g_rotated;
static int g_render = 1;
static int g_running;
static int16_t g_silence[DRIVER_AUDIO_FRAMES * 2];

/* the memory domain (below) */
static void find_heap(void);

/* the Java heap with Sound "generaluser" (64 MB otherwise, driver.c) */
#define SOUNDFONT_HEAP "128m"

/* ---- the settings ------------------------------------------------------- */
static void setting(const char *name, const char *otherwise, char *out, int size)
{
	if (wbx_setting_str(name, out, size) <= 0)
		snprintf(out, (size_t)size, "%s", otherwise);
}

/* the setting's value is one of the values it has (a project made by hand
 * can hold anything); else the load error says which */
static int one_of(const char *name, const char *value, const char *const *values)
{
	for (; *values; values++)
		if (!strcmp(value, *values))
			return 1;
	snprintf(g_loadError, sizeof g_loadError, "error.setting_value" TEXT_ARG "%s" TEXT_ARG "%s", name, value);
	return 0;
}

static int ends_with(const char *s, const char *tail)
{
	const size_t n = strlen(s), t = strlen(tail);
	return n >= t && strcasecmp(s + n - t, tail) == 0;
}

#ifndef CHIMERA_GUEST
/* the native runner's files are the work folder's: a copy where the guest
 * has memfs_import */
static int copy_file(const char *from, const char *to)
{
	FILE *in = fopen(from, "rb");
	if (!in)
		return 0;
	FILE *out = fopen(to, "wb");
	int ok = out != NULL;
	char buf[65536];
	size_t n;
	while (ok && (n = fread(buf, 1, sizeof buf, in)) > 0)
		ok = fwrite(buf, 1, n, out) == n;
	fclose(in);
	if (out && fclose(out) != 0)
		ok = 0;
	return ok;
}
#endif

/* ---- Chimera's calls ---------------------------------------------------- */
ECL_EXPORT const char *GetLoadError(void) { return g_loadError; }
ECL_EXPORT const char *SuggestSettings(void) { return "{\"values\":{},\"note\":\"\",\"firmware\":[]}"; }
ECL_EXPORT const char *DescribeDips(void) { return ""; }

ECL_EXPORT int Init(void)
{
	g_loadError[0] = '\0';
#ifdef CHIMERA_GUEST
	if (!memfs_mount_image(chimera_pack, (size_t)(chimera_pack_end - chimera_pack))) {
		snprintf(g_loadError, sizeof g_loadError, "error.core_files_damaged");
		return 0;
	}
	/* the settings and the slot map, where the readers below look for them */
	memfs_import("settings", "/settings");
	memfs_import("slots", "/slots");
#endif

	/* the game: every file of the slot, under its own name. A jar is what
	 * runs; a descriptor beside it (.jad) is found by FreeJ2ME itself. */
	static char names[8][256];
	int count = wbx_slot_count("game");
	if (count > 8)
		count = 8;
	for (int i = 0; i < count; i++)
		wbx_slot_name("game", i, names[i], sizeof names[i]);
	if (count == 0) {
		/* a game opened with no project is mounted under its own name */
		FILE *f = fopen("rom.name", "rb");
#ifdef CHIMERA_GUEST
		if (!f && memfs_import("rom.name", "/rom.name"))
			f = fopen("rom.name", "rb");
#endif
		if (f) {
			const size_t got = fread(names[0], 1, sizeof names[0] - 1, f);
			names[0][got] = '\0';
			fclose(f);
			count = names[0][0] ? 1 : 0;
		}
	}
	const char *game = NULL;
	for (int pass = 0; pass < 3 && !game; pass++)
		for (int i = 0; i < count && !game; i++)
			if ((pass == 0 && ends_with(names[i], ".jar")) || (pass == 1 && ends_with(names[i], ".kjx"))
				|| (pass == 2 && ends_with(names[i], ".jad")))
				game = names[i];
	if (!game) {
		snprintf(g_loadError, sizeof g_loadError, count ? "error.no_game_file" : "error.no_game");
		return 0;
	}
#ifdef CHIMERA_GUEST
	for (int i = 0; i < count; i++) {
		char at[300];
		snprintf(at, sizeof at, "/%.256s", names[i]);
		if (!memfs_import(names[i], at)) {
			snprintf(g_loadError, sizeof g_loadError, "error.file_unreadable" TEXT_ARG "%.256s", names[i]);
			return 0;
		}
	}
#endif

	/* the project's save data: FreeJ2ME's record stores, the .zip Export
	 * Save Data writes; the front end puts it in place */
	static char savedata[256];
	savedata[0] = '\0';
	if (wbx_slot_count("savedata") > 0) {
		wbx_slot_name("savedata", 0, savedata, sizeof savedata);
#ifdef CHIMERA_GUEST
		char at[300];
		snprintf(at, sizeof at, "/%.256s", savedata);
		if (!memfs_import(savedata, at)) {
			snprintf(g_loadError, sizeof g_loadError, "error.save_data_unreadable" TEXT_ARG "%.256s", savedata);
			return 0;
		}
#endif
	}

	/* the settings, as FreeJ2ME's own */
	char size[32], phone[32], fps[16], sound[16], synths[8], encoding[16], persp[16], quality[16], doja[16];
	setting("screenSize", "240x320", size, sizeof size);
	setting("phone", "Standard", phone, sizeof phone);
	setting("fpsLimit", "60", fps, sizeof fps);
	/* chimera#735: "generaluser" plays MIDI music with GeneralUser GS, which
	 * the package carries, and is a new project's; "on", Java's own sounds,
	 * is what every project made before it recorded, and keeps */
	setting("sound", "generaluser", sound, sizeof sound);
	setting("midiSynths", "4", synths, sizeof synths);
	setting("textEncoding", "auto", encoding, sizeof encoding);
	setting("m3gPerspectiveCorrection", "app", persp, sizeof persp);
	setting("m3gPerspectiveQuality", "high", quality, sizeof quality);
	setting("dojaVersion", "200", doja, sizeof doja);
	char rotation[8];
	setting("rotation", "0", rotation, sizeof rotation);
	g_rotation = -1;
	for (int r = 0; r < 360; r += 90) {
		char name[8];
		snprintf(name, sizeof name, "%d", r);
		if (!strcmp(rotation, name))
			g_rotation = r;
	}
	if (g_rotation < 0) {
		snprintf(g_loadError, sizeof g_loadError, "error.rotation" TEXT_ARG "%s", rotation);
		return 0;
	}
	const int soundfont = wbx_setting_bool("customSoundfont", 0);
	/* chimera#721: the backlight's color, the font's size and a font of the
	 * project's own, and four more of FreeJ2ME's M3G settings */
	char backlight[16], fontOffset[8], m3gAA[8], m3gBilinear[8], m3gDither[8], m3gMipmap[16];
	setting("backlightColor", "Disabled", backlight, sizeof backlight);
	setting("fontSizeOffset", "0", fontOffset, sizeof fontOffset);
	setting("m3gAntiAliasing", "app", m3gAA, sizeof m3gAA);
	setting("m3gBilinearFiltering", "app", m3gBilinear, sizeof m3gBilinear);
	setting("m3gDithering", "app", m3gDither, sizeof m3gDither);
	setting("m3gMipmapping", "app", m3gMipmap, sizeof m3gMipmap);
	const int textfont = wbx_setting_bool("customTextFont", 0);
	static const char *const kBacklights[] = { "Disabled", "Green", "Cyan", "Orange", "Violet", "Red", NULL };
	static const char *const kOffsets[] = { "-4", "-3", "-2", "-1", "0", "1", "2", "3", "4", NULL };
	static const char *const kModes[] = { "off", "app", "on", NULL };
	static const char *const kMipmaps[] = { "off", "app", "nearest", "linear", NULL };
	static const char *const kSounds[] = { "generaluser", "on", "off", NULL };
	if (!one_of("sound", sound, kSounds) || !one_of("backlightColor", backlight, kBacklights) || !one_of("fontSizeOffset", fontOffset, kOffsets)
		|| !one_of("m3gAntiAliasing", m3gAA, kModes) || !one_of("m3gBilinearFiltering", m3gBilinear, kModes)
		|| !one_of("m3gDithering", m3gDither, kModes) || !one_of("m3gMipmapping", m3gMipmap, kMipmaps))
		return 0;
	if (strcmp(fps, "off")) {
		const int n = atoi(fps);
		if (n < 2 || n > 80) {
			snprintf(g_loadError, sizeof g_loadError, "error.frame_limit" TEXT_ARG "%s", fps);
			return 0;
		}
	}

	/* the soundfont (chimera#301): the firmware, where FreeJ2ME looks for
	 * one, the first .sf2 in freej2me_system/customMIDI */
	if (soundfont) {
		mkdir("freej2me_system", 0755);
		mkdir("freej2me_system/customMIDI", 0755);
#ifdef CHIMERA_GUEST
		if (!memfs_import("soundfont.sf2", "/freej2me_system/customMIDI/soundfont.sf2")) {
#else
		if (!copy_file("soundfont.sf2", "freej2me_system/customMIDI/soundfont.sf2")) {
#endif
			snprintf(g_loadError, sizeof g_loadError, "error.soundfont_missing");
			return 0;
		}
	}
	/* GeneralUser GS (chimera#735): where FreeJ2ME looks for a soundfont, as
	 * the project's own would be; the pack's bytes, nothing copied. A custom
	 * soundfont takes its place. */
	const int generaluser = !strcmp(sound, "generaluser") && !soundfont;
	if (generaluser) {
		mkdir("freej2me_system", 0755);
		mkdir("freej2me_system/customMIDI", 0755);
#ifdef CHIMERA_GUEST
		if (!memfs_link(CORE_HOME "/lib/soundfonts/GeneralUser-GS.sf2", "/freej2me_system/customMIDI/GeneralUser-GS.sf2")) {
#else
		if (!copy_file(CORE_HOME "/lib/soundfonts/GeneralUser-GS.sf2", "freej2me_system/customMIDI/GeneralUser-GS.sf2")) {
#endif
			snprintf(g_loadError, sizeof g_loadError, "error.core_files_damaged");
			return 0;
		}
	}
	/* Sound "generaluser" (chimera#735), with GeneralUser GS or a custom
	 * soundfont: the synthesizers are Java's, wrapped so that a soundfont's
	 * instruments are made the first time a note asks for them, not all of
	 * them when it is loaded (gs.jar, java-gs/), and the Java heap is
	 * larger, as the soundfont's samples are in it. Sound "on", what every
	 * project made before has, is the machine of before: Java's own sounds,
	 * or a custom soundfont made whole, in 64 MB, with the same jars - a
	 * change to the class path or the class library changes that machine. */
	const int lazy = !strcmp(sound, "generaluser");
	if (lazy) {
		driver_add_option("-Xms" SOUNDFONT_HEAP);
		driver_add_option("-Xmx" SOUNDFONT_HEAP);
		driver_add_option("-Djavax.sound.midi.Synthesizer=chimera.gs.LazySynthesizerProvider");
		driver_add_option("--add-exports=java.desktop/com.sun.media.sound=ALL-UNNAMED");
	}
	/* the text font (chimera#721): the firmware, where FreeJ2ME looks for
	 * one, the first .ttf in freej2me_system/customFont. The driver has
	 * Java read it before the game starts: FreeJ2ME would go on with its own
	 * font if it did not load, and the project asked for this one. */
	if (textfont) {
		mkdir("freej2me_system", 0755);
		mkdir("freej2me_system/customFont", 0755);
#ifdef CHIMERA_GUEST
		if (!memfs_import("textfont.ttf", "/freej2me_system/customFont/textfont.ttf")) {
#else
		if (!copy_file("textfont.ttf", "freej2me_system/customFont/textfont.ttf")) {
#endif
			snprintf(g_loadError, sizeof g_loadError, "error.textfont_missing");
			return 0;
		}
		driver_check_font("freej2me_system/customFont/textfont.ttf");
	}
	int width = 240, height = 320;
	if (sscanf(size, "%dx%d", &width, &height) != 2 || width < 16 || height < 16 || width * height > MAX_PIXELS) {
		snprintf(g_loadError, sizeof g_loadError, "error.screen_size" TEXT_ARG "%s", size);
		return 0;
	}
	/* GBK and Big5 (chimera#326) were removed (user-decided, 2026-12-09,
	 * chimera#735): Chinese text never needed them - it is read right with
	 * ISO_8859_1 and drawn with the Chinese font - and they change what a
	 * game gets back from its bytes kept in a String, which can crash it. A
	 * project that recorded one is refused, saying so: started with
	 * another, its movie would not be the one recorded. */
	if (!strcmp(encoding, "GBK") || !strcmp(encoding, "Big5")) {
		snprintf(g_loadError, sizeof g_loadError, "error.text_encoding_removed" TEXT_ARG "%s", encoding);
		return 0;
	}
	static const char *const kEncodings[] = { "auto", "ISO_8859_1", "Shift_JIS", "EUC_KR", NULL };
	if (!one_of("textEncoding", encoding, kEncodings))
		return 0;
	if (!strcmp(encoding, "auto")) {
		/* what FreeJ2ME itself switches to: Korean SKT games (.msd), and
		 * Japanese ones (DoJa's .jam, KDDI's .kjx) */
		snprintf(encoding, sizeof encoding, "ISO_8859_1");
		for (int i = 0; i < count; i++) {
			if (ends_with(names[i], ".msd"))
				snprintf(encoding, sizeof encoding, "EUC_KR");
			if (ends_with(names[i], ".jam") || ends_with(names[i], ".kjx"))
				snprintf(encoding, sizeof encoding, "Shift_JIS");
		}
	}
	static char opt[8][256];
	snprintf(opt[0], sizeof opt[0], "-Dsun.awt.fontconfig=%s/lib/fontconfig.properties", CORE_HOME);
	snprintf(opt[1], sizeof opt[1], "-Dfile.encoding=%s", encoding);
	for (int i = 0; i < 2; i++)
		driver_add_option(opt[i]);
	/* everything the program writes stays among the machine's files */
	driver_add_option("-Duser.home=home");
	driver_add_option("-Djava.io.tmpdir=tmp");
	driver_add_option("-Djava.util.prefs.userRoot=prefs");
	driver_add_option("-Djava.util.prefs.systemRoot=prefs");
	mkdir("home", 0755);
	mkdir("tmp", 0755);

	/* FreeJ2ME's compatibility settings, under its own names (chimera#301) */
	static const struct { const char *ours, *fj; int dflt; } compat[] = {
		{ "compatFantasyZoneFix", "compatfantasyzonefix", 0 },
		{ "compatTranslateToOrigin", "compattranstooriginonreset", 0 },
		{ "compatImmediateRepaints", "compatimmediaterepaints", 0 },
		/* on for a new project since chimera#735; a project made before
		 * recorded it off, and keeps it */
		{ "compatRepaintOnSetCurrent", "compatrepaintonsetcurrent", 1 },
		{ "compatNoTranslateDrawRGB", "compatnotranslatedrawrgb", 0 },
		{ "compatOverridePlatformChecks", "compatoverrideplatchecks", 1 },
		{ "compatSiemensDrawing", "compatsiemensfriendlydrawing", 0 },
		{ "compatIgnoreVolumeChanges", "compatignorevolumechanges", 0 },
		{ "compatMascotV3FovFix", "compatmcv3horizfovfix", 0 },
	};
	enum { NCOMPAT = sizeof compat / sizeof compat[0] };
	static char fj[18 + NCOMPAT][300];
	int nfj = 0;
	snprintf(fj[nfj++], sizeof fj[0], "scrwidth=%d", width);
	snprintf(fj[nfj++], sizeof fj[0], "scrheight=%d", height);
	snprintf(fj[nfj++], sizeof fj[0], "phone=%s", phone);
	snprintf(fj[nfj++], sizeof fj[0], "fps=%s", strcmp(fps, "off") ? fps : "0");
	snprintf(fj[nfj++], sizeof fj[0], "sys.sound=%s", strcmp(sound, "off") ? "on" : "off");
	snprintf(fj[nfj++], sizeof fj[0], "sys.numsynths=%s", synths);
	snprintf(fj[nfj++], sizeof fj[0], "m3gperspcorrmode=%s", persp);
	snprintf(fj[nfj++], sizeof fj[0], "m3gperspcorrsubfactor=%s", quality);
	snprintf(fj[nfj++], sizeof fj[0], "dojaversion=%s", doja);
	snprintf(fj[nfj++], sizeof fj[0], "sys.soundfont=%s", soundfont || generaluser ? "Custom" : "Default");
	for (int i = 0; i < NCOMPAT; i++)
		snprintf(fj[nfj++], sizeof fj[0], "%s=%s", compat[i].fj, wbx_setting_bool(compat[i].ours, compat[i].dflt) ? "on" : "off");
	/* chimera#721's settings are handed to FreeJ2ME only when they are not
	 * its default (its own settings file has the default already): at the
	 * defaults the machine runs not one Java instruction more than before
	 * they existed */
	if (strcmp(backlight, "Disabled"))
		snprintf(fj[nfj++], sizeof fj[0], "backlightcolor=%s", backlight);
	if (strcmp(fontOffset, "0"))
		snprintf(fj[nfj++], sizeof fj[0], "fontoffset=%s", fontOffset);
	if (strcmp(m3gAA, "app"))
		snprintf(fj[nfj++], sizeof fj[0], "m3gantialiasmode=%s", m3gAA);
	if (strcmp(m3gBilinear, "app"))
		snprintf(fj[nfj++], sizeof fj[0], "m3gbilinearmode=%s", m3gBilinear);
	if (strcmp(m3gDither, "app"))
		snprintf(fj[nfj++], sizeof fj[0], "m3gditheringmode=%s", m3gDither);
	if (strcmp(m3gMipmap, "app"))
		snprintf(fj[nfj++], sizeof fj[0], "m3gmipmapmode=%s", m3gMipmap);
	if (textfont)
		snprintf(fj[nfj++], sizeof fj[0], "sys.textfont=Custom");
	if (savedata[0])
		snprintf(fj[nfj++], sizeof fj[0], "chimera.savedata=%.256s", savedata);
	const char *fjs[18 + NCOMPAT];
	for (int i = 0; i < nfj; i++)
		fjs[i] = fj[i];

	g_picture = alloc_invisible(MAX_PIXELS * sizeof(uint32_t));
	/* made at every rotation, 0 too, so that the machine's memory is laid
	 * out the same whatever the rotation */
	g_rotated = alloc_invisible(MAX_PIXELS * sizeof(uint32_t));
	driver_set_video_buffer(g_picture, MAX_PIXELS);
	if (!driver_start(lazy ? CORE_CLASSPATH ":" CORE_GSJAR : CORE_CLASSPATH, game, width, height, fjs, nfj)) {
		snprintf(g_loadError, sizeof g_loadError, "%s", driver_error());
		return 0;
	}
	g_running = 1;
	find_heap();
	return 1;
}

ECL_EXPORT int GetButtonCount(void) { return BUTTON_COUNT; }
ECL_EXPORT const char *GetButtonName(int32_t i)
{
	return i >= 0 && i < KEY_COUNT ? kKeys[i].name : i == BUTTON_TOUCH ? "Touch" : i == BUTTON_SEND ? "Send"
		: i == BUTTON_FGBG ? "MIDP FG/BG" : "";
}
ECL_EXPORT int IsButtonActive(int32_t i) { return i >= 0 && i < BUTTON_COUNT; }
ECL_EXPORT void SetButton(int32_t i, int32_t state)
{
	if (i >= 0 && i < BUTTON_COUNT)
		g_held[i] = state != 0;
}

ECL_EXPORT int GetAxisCount(void) { return kAxes; }
ECL_EXPORT const char *GetAxisName(int32_t i) { return i >= 0 && i < kAxes ? kAxisNames[i] : ""; }
ECL_EXPORT int IsAxisActive(int32_t i) { return i >= 0 && i < kAxes; }
ECL_EXPORT void SetAxis(int32_t i, int32_t value)
{
	if (i >= 0 && i < kAxes)
		g_axis[i] = value;
}

static int clampi(int v, int lo, int hi) { return v < lo ? lo : v > hi ? hi : v; }

ECL_EXPORT void FrameAdvance(uint64_t packed)
{
	(void)packed;
	if (!g_running)
		return;
	int keys = 0;
	for (int i = 0; i < KEY_COUNT; i++)
		if (g_held[i])
			keys |= 1 << kKeys[i].fj;
	int w, h;
	driver_video(&w, &h);
	if (w <= 0 || h <= 0) {
		w = 240;
		h = 320;
	}
	int x, y;
	if (!g_rotation) {
		x = (int)((int64_t)clampi(g_axis[kTouchX], 0, 65535) * w / 65536);
		y = (int)((int64_t)clampi(g_axis[kTouchY], 0, 65535) * h / 65536);
	} else {
		/* the touch is a fraction of the picture as it is seen, turned: the
		 * point of the phone's screen shown there (rotated_pixel's inverse) */
		const int sw = g_rotation == 180 ? w : h, sh = g_rotation == 180 ? h : w;
		const int sx = (int)((int64_t)clampi(g_axis[kTouchX], 0, 65535) * sw / 65536);
		const int sy = (int)((int64_t)clampi(g_axis[kTouchY], 0, 65535) * sh / 65536);
		if (g_rotation == 90) {
			x = sy;
			y = h - 1 - sx;
		} else if (g_rotation == 180) {
			x = w - 1 - sx;
			y = h - 1 - sy;
		} else {
			x = w - 1 - sy;
			y = sx;
		}
	}
	if (!driver_frame(keys, g_held[BUTTON_TOUCH], x, y, g_held[BUTTON_SEND], g_held[BUTTON_FGBG])) {
		/* the program died: the machine stops where it is */
		fprintf(stderr, "freej2me: %s\n", driver_error());
		g_running = 0;
	}
}

/* J2ME games are told of a key as it changes, not asked to look: every
 * frame counts as one that read its input. */
/* A frame is lag when the game gave the phone's screen no new picture in it
 * (chimera#301): FreeJ2ME hands the game's keys over through a queue, so the
 * game never misses a key, but many games draw 12 to 25 pictures a second. */
ECL_EXPORT int InputWasRead(void) { return g_running && driver_new_picture(); }
ECL_EXPORT void SetRenderingEnabled(int on) { g_render = on != 0; }

/* the picture as it is seen: the phone's screen (w x h), turned by Screen
 * Rotation. Turned a quarter, it is h wide and w high. */
static const uint32_t *seen_picture(int *sw, int *sh)
{
	int w, h;
	const uint32_t *in = driver_video(&w, &h);
	if (!g_rotation || !g_rotated || !in || w <= 0 || h <= 0) {
		*sw = w;
		*sh = h;
		return in;
	}
	const int ow = g_rotation == 180 ? w : h, oh = g_rotation == 180 ? h : w;
	for (int oy = 0; oy < oh; oy++) {
		uint32_t *out = g_rotated + (size_t)oy * ow;
		for (int ox = 0; ox < ow; ox++) {
			/* the screen's pixel shown at (ox, oy) */
			int x, y;
			if (g_rotation == 90) {
				x = oy;
				y = h - 1 - ox;
			} else if (g_rotation == 180) {
				x = w - 1 - ox;
				y = h - 1 - oy;
			} else {
				x = w - 1 - oy;
				y = ox;
			}
			out[ox] = in[(size_t)y * w + x];
		}
	}
	*sw = ow;
	*sh = oh;
	return g_rotated;
}
ECL_EXPORT uint32_t *GetVideoBgra(void)
{
	int w, h;
	return (uint32_t *)seen_picture(&w, &h);
}
static void seen_size(int *sw, int *sh)
{
	int w, h;
	driver_video(&w, &h);
	const int turned = g_rotation == 90 || g_rotation == 270;
	*sw = turned ? h : w;
	*sh = turned ? w : h;
}
ECL_EXPORT int GetVideoWidth(void) { int w, h; seen_size(&w, &h); return w; }
ECL_EXPORT int GetVideoHeight(void) { int w, h; seen_size(&w, &h); return h; }
ECL_EXPORT int GetDisplayAspectX(void) { return GetVideoWidth(); }
ECL_EXPORT int GetDisplayAspectY(void) { return GetVideoHeight(); }
ECL_EXPORT int GetVsyncNumerator(void) { return 60; }
ECL_EXPORT int GetVsyncDenominator(void) { return 1; }

ECL_EXPORT int16_t *GetAudio(void) { return g_running ? (int16_t *)driver_audio() : g_silence; }
ECL_EXPORT int GetAudioSampleCount(void) { return DRIVER_AUDIO_FRAMES; }

/* RAM Watch and RAM Search: the Java heap, where the game's objects and its
 * classes' static fields live (heap.cpp finds it). The collector moves
 * objects, so a value found at an address stays there only until the next
 * collection moves it. Guest only: the native runner's heap is the host's. */
static uint8_t *g_heap;
static int64_t g_heapSize;
#ifdef CHIMERA_GUEST
extern int chimera_java_heap(void **base, size_t *bytes);
static void find_heap(void)
{
	void *base;
	size_t bytes;
	if (chimera_java_heap(&base, &bytes)) {
		g_heap = base;
		g_heapSize = (int64_t)bytes;
	}
}
#else
static void find_heap(void) { }
#endif
ECL_EXPORT int GetMemoryDomainCount(void) { return g_heap ? 1 : 0; }
ECL_EXPORT const char *GetMemoryDomainName(int i) { return i == 0 && g_heap ? "Java Heap" : ""; }
ECL_EXPORT uint8_t *GetMemoryDomainPtr(int i) { return i == 0 ? g_heap : NULL; }
ECL_EXPORT int64_t GetMemoryDomainSize(int i) { return i == 0 && g_heap ? g_heapSize : 0; }
ECL_EXPORT int GetMemoryDomainWritable(int i) { return i == 0 && g_heap; }

ECL_EXPORT const int64_t *GetBusRanges(int32_t bus) { (void)bus; return NULL; }
ECL_EXPORT const uint8_t *ReadBus(int32_t bus, int64_t addr, int32_t len) { (void)bus; (void)addr; (void)len; return NULL; }
ECL_EXPORT void PokeBus(int32_t bus, int32_t addr, int32_t value) { (void)bus; (void)addr; (void)value; }

/* Export Save Data: the record stores the game wrote - rms/<suite>/, a
 * description (.rms) and a file for each record - the names the save data
 * slot takes back */
#ifdef CHIMERA_GUEST
static int g_saves[256], g_saveCount;
ECL_EXPORT int32_t GetSaveDataFileCount(void)
{
	g_saveCount = memfs_list("/rms/", g_saves, 256);
	return g_saveCount;
}
static int save_ok(int32_t i) { return i >= 0 && i < g_saveCount; }
ECL_EXPORT const char *GetSaveDataFileName(int32_t i) { return save_ok(i) ? memfs_path(g_saves[i]) + 1 : ""; }
ECL_EXPORT int64_t GetSaveDataFileSize(int32_t i)
{
	size_t n = 0;
	if (save_ok(i))
		memfs_data(g_saves[i], &n);
	return (int64_t)n;
}
ECL_EXPORT const uint8_t *GetSaveDataFileBuffer(int32_t i)
{
	size_t n;
	return save_ok(i) ? memfs_data(g_saves[i], &n) : NULL;
}
#else
/* the native runner's files are the host's: it exports nothing */
ECL_EXPORT int32_t GetSaveDataFileCount(void) { return 0; }
ECL_EXPORT const char *GetSaveDataFileName(int32_t i) { (void)i; return ""; }
ECL_EXPORT int64_t GetSaveDataFileSize(int32_t i) { (void)i; return 0; }
ECL_EXPORT const uint8_t *GetSaveDataFileBuffer(int32_t i) { (void)i; return NULL; }
#endif
