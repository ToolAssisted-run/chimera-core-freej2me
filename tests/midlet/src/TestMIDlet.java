import java.io.ByteArrayInputStream;
import java.util.Timer;
import java.util.TimerTask;
import javax.microedition.lcdui.*;
import javax.microedition.lcdui.game.GameCanvas;
import javax.microedition.m3g.Appearance;
import javax.microedition.m3g.Background;
import javax.microedition.m3g.Camera;
import javax.microedition.m3g.Graphics3D;
import javax.microedition.m3g.Image2D;
import javax.microedition.m3g.IndexBuffer;
import javax.microedition.m3g.PolygonMode;
import javax.microedition.m3g.Texture2D;
import javax.microedition.m3g.Transform;
import javax.microedition.m3g.TriangleStripArray;
import javax.microedition.m3g.VertexArray;
import javax.microedition.m3g.VertexBuffer;
import javax.microedition.media.Manager;
import javax.microedition.media.Player;
import javax.microedition.midlet.MIDlet;
import javax.microedition.rms.RecordStore;

/* The test MIDlet of the FreeJ2ME core: a square moved by the keys, a timer
 * ticking every 50 ms, text, a score saved to a record store every 30
 * frames, a touch that leaves a mark, Japanese text (the core's fallback
 * font), Chinese text read in the machine's encoding, and sound - a MIDI tune that loops,
 * a tone on Fire and a beep (a WAV made here) on 5, and squares that say
 * which code the Send key gave. Bars as wide as the text font is high and
 * as a word is wide; squares that say it was sent to the background and
 * brought back (MIDP FG/BG); and from the moment 3 is pressed a 3D (M3G)
 * scene. Everything it draws and plays depends on the keys and the machine's clock, nothing on the host.
 * SPDX-License-Identifier: MIT */
public class TestMIDlet extends MIDlet {
    /* the four characters of "Chinese test", in GBK, read with the machine's text
     * encoding, which has no GBK since chimera#735: other characters, never Chinese */
    static final byte[] CHINESE = { (byte) 0xd6, (byte) 0xd0, (byte) 0xce, (byte) 0xc4, (byte) 0xb2, (byte) 0xe2, (byte) 0xca, (byte) 0xd4 };

    private Game game;

    protected void startApp() {
        if (game == null) {
            game = new Game();
            Display.getDisplay(this).setCurrent(game);
            new Thread(game).start();
        } else {
            game.resumed++;
        }
    }

    protected void pauseApp() {
        if (game != null) game.paused++;
    }

    protected void destroyApp(boolean unconditional) { }

    /* a MIDI file: one track, middle C to the octave and back, a note every
     * quarter of a second */
    static byte[] tune() {
        int[] notes = { 60, 62, 64, 65, 67, 69, 71, 72, 71, 69, 67, 65, 64, 62 };
        java.io.ByteArrayOutputStream t = new java.io.ByteArrayOutputStream();
        t.write(0); t.write(0xc0); t.write(80);                 // program: square lead
        for (int i = 0; i < notes.length; i++) {
            t.write(0); t.write(0x90); t.write(notes[i]); t.write(100);
            t.write(48); t.write(0x80); t.write(notes[i]); t.write(0);
        }
        t.write(0); t.write(0xff); t.write(0x2f); t.write(0);   // end of track
        byte[] track = t.toByteArray();
        byte[] head = { 'M', 'T', 'h', 'd', 0, 0, 0, 6, 0, 0, 0, 1, 0, 96,
                        'M', 'T', 'r', 'k', 0, 0, (byte)(track.length >> 8), (byte)track.length };
        byte[] all = new byte[head.length + track.length];
        System.arraycopy(head, 0, all, 0, head.length);
        System.arraycopy(track, 0, all, head.length, track.length);
        return all;
    }

    /* a WAV file: 0.1 s of a 1 kHz square wave, 8 kHz, 8-bit mono */
    static byte[] beep() {
        int n = 800;
        byte[] w = new byte[44 + n];
        String riff = "RIFF....WAVEfmt ";
        for (int i = 0; i < 16; i++) w[i] = (byte)riff.charAt(i);
        int[] le = { 4, 36 + n, 16, 16, 20, 1 | (1 << 16), 24, 8000, 28, 8000, 32, 1 | (8 << 16), 40, n };
        for (int i = 0; i < le.length; i += 2)
            for (int b = 0; b < 4; b++) w[le[i] + b] = (byte)(le[i + 1] >> (8 * b));
        String data = "data";
        for (int i = 0; i < 4; i++) w[36 + i] = (byte)data.charAt(i);
        for (int i = 0; i < n; i++) w[44 + i] = (byte)((i / 4) % 2 == 0 ? 0xc0 : 0x40);
        return w;
    }

    /* A 3D (M3G) scene: a checkered floor going into the distance, twice
     * side by side. The left one asks for nothing; the right one asks for
     * anti-aliasing and dithering (its render hints) and for bilinear
     * filtering and linear mipmaps (its texture's filters). So each of the
     * core's M3G settings changes the left one when it forces a thing on and
     * the right one when it forces it off. */
    static class Scene {
        final Graphics3D g3d = Graphics3D.getInstance();
        final Camera camera = new Camera();
        final Transform cameraAt = new Transform(), at = new Transform();
        final Background background = new Background();
        final VertexBuffer floor = new VertexBuffer();
        final IndexBuffer strip = new TriangleStripArray(0, new int[] { 4 });
        final Appearance plain = new Appearance(), asking = new Appearance();

        Scene() {
            VertexArray pos = new VertexArray(4, 3, 2);
            pos.set(0, 4, new short[] { -10, 0, -60, 10, 0, -60, -10, 0, 0, 10, 0, 0 });
            VertexArray tex = new VertexArray(4, 2, 2);
            tex.set(0, 4, new short[] { 0, 0, 8, 0, 0, 24, 8, 24 });
            floor.setPositions(pos, 1.0f, null);
            floor.setTexCoords(0, tex, 1.0f, null);
            floor.setDefaultColor(0xffffffff);
            // 32x32 texels: squares of 4x4 in two colours
            byte[] px = new byte[32 * 32 * 3];
            for (int i = 0; i < 32 * 32; i++) {
                boolean a = ((i % 32) / 4 + (i / 32) / 4) % 2 == 0;
                px[i * 3] = (byte) (a ? 0xe0 : 0x30);
                px[i * 3 + 1] = (byte) (a ? 0xa0 : 0x60);
                px[i * 3 + 2] = (byte) (a ? 0x40 : 0xc0);
            }
            Image2D image = new Image2D(Image2D.RGB, 32, 32, px);
            Texture2D base = new Texture2D(image); // asks for the base level, nearest texel
            base.setBlending(Texture2D.FUNC_REPLACE);
            Texture2D smooth = new Texture2D(image);
            smooth.setFiltering(Texture2D.FILTER_LINEAR, Texture2D.FILTER_LINEAR);
            smooth.setBlending(Texture2D.FUNC_REPLACE);
            PolygonMode mode = new PolygonMode();
            mode.setCulling(PolygonMode.CULL_NONE);
            mode.setPerspectiveCorrectionEnable(true);
            plain.setTexture(0, base);
            plain.setPolygonMode(mode);
            asking.setTexture(0, smooth);
            asking.setPolygonMode(mode);
            camera.setPerspective(60.0f, 120.0f / 88.0f, 0.5f, 100.0f);
            cameraAt.postTranslate(0.0f, 2.0f, 0.0f);
            cameraAt.postRotate(-20.0f, 1.0f, 0.0f, 0.0f);
            background.setColor(0xff203060);
        }

        void draw(Graphics g, int y) {
            draw(g, 0, y, 0, plain);
            draw(g, 120, y, Graphics3D.ANTIALIAS | Graphics3D.DITHER, asking);
        }

        void draw(Graphics g, int x, int y, int hints, Appearance a) {
            g3d.bindTarget(g, true, hints);
            try {
                g3d.setViewport(x, y, 120, 88);
                g3d.clear(background);
                g3d.setCamera(camera, cameraAt);
                g3d.render(floor, strip, a, at);
            } finally {
                g3d.releaseTarget();
            }
        }
    }

    static class Game extends GameCanvas implements Runnable {
        int sent, sentReleased, sentAction, sentSkt, x = 100, y = 100, frames, ticks, saved, loaded = -1, tx = -1, ty = -1;
        /* MIDP FG/BG: hideNotify, showNotify after it, pauseApp, startApp after the first */
        int hides, shows, paused, resumed;
        volatile boolean hidden, want3d;
        Scene scene;
        int[] trail = new int[64];
        Player music, sound;
        String audio = "";

        Game() {
            super(false);
            // the score a saved game left (the core's save data slot)
            try {
                RecordStore rs = RecordStore.openRecordStore("score", false);
                loaded = Integer.parseInt(new String(rs.getRecord(1)));
                rs.closeRecordStore();
            } catch (Exception e) {
                loaded = -1;
            }
            new Timer().schedule(new TimerTask() {
                public void run() { ticks++; }
            }, 0, 50);
            try {
                music = Manager.createPlayer(new ByteArrayInputStream(tune()), "audio/midi");
                music.setLoopCount(-1);
                music.start();
                sound = Manager.createPlayer(new ByteArrayInputStream(beep()), "audio/x-wav");
                sound.realize();
                sound.prefetch();
                audio = "sound";
            } catch (Exception e) {
                audio = "no sound: " + e;
            }
        }

        /* sent to the background, the MIDlet stops drawing until it is back,
         * as a game does */
        public void hideNotify() { hides++; hidden = true; }
        public void showNotify() { if (hides > 0) shows++; hidden = false; }

        public void pointerPressed(int px, int py) { tx = px; ty = py; }
        public void pointerDragged(int px, int py) { tx = px; ty = py; }

        /* the Send key (the phone's call key, code -10 on a Nokia): squares
         * at the right of the screen say that keyPressed and keyReleased
         * were given -10 (green and cyan), that Canvas.getGameAction(-10)
         * was not 0 (red: it must be 0, Send is no game action) and that
         * keyPressed was given 190, an SKT phone's call key (magenta) */
        public void keyReleased(int code) {
            if (code == -10) sentReleased++;
        }

        /* SKT phones call the key 190 (Canvas.KEY_CALL) */
        private void skt(int code) {
            if (code == 190) sentSkt++;
        }

        public void keyPressed(int code) {
            skt(code);
            if (code == KEY_NUM3) want3d = true;
            if (code == -10) { sent++; if (getGameAction(code) != 0) sentAction++; }
            try {
                if (code == FIRE || getGameAction(code) == FIRE) Manager.playTone(72 + (frames % 12), 100, 80);
                if (code == KEY_NUM5) { sound.stop(); sound.setMediaTime(0); sound.start(); }
            } catch (Exception e) {
                audio = "no tone: " + e;
            }
        }

        public void run() {
            Graphics g = getGraphics();
            for (;;) {
                if (hidden) {
                    try { Thread.sleep(33); } catch (InterruptedException e) { }
                    continue;
                }
                int k = getKeyStates();
                if ((k & LEFT_PRESSED) != 0) x -= 3;
                if ((k & RIGHT_PRESSED) != 0) x += 3;
                if ((k & UP_PRESSED) != 0) y -= 3;
                if ((k & DOWN_PRESSED) != 0) y += 3;
                if ((k & FIRE_PRESSED) != 0) trail[frames & 63] = x * 1000 + y;
                g.setColor(0x102040);
                g.fillRect(0, 0, getWidth(), getHeight());
                g.setColor(0xffcc00);
                g.fillRect(x, y, 16, 16);
                g.setColor(0xffffff);
                g.drawString("frame " + frames + " tick " + ticks, 2, 2, Graphics.TOP | Graphics.LEFT);
                g.drawString("saved " + saved, 2, 20, Graphics.TOP | Graphics.LEFT);
                g.drawString(audio, 2, 38, Graphics.TOP | Graphics.LEFT);
                g.drawString("\u65e5\u672c\u8a9e \u30c6\u30b9\u30c8", 2, 56, Graphics.TOP | Graphics.LEFT);
                g.drawString(loaded < 0 ? "nothing loaded" : "loaded " + loaded, 2, 74, Graphics.TOP | Graphics.LEFT);
                g.drawString(new String(CHINESE), 2, 92, Graphics.TOP | Graphics.LEFT);
                for (int i = 0; i < 64; i++)
                    if (trail[i] != 0) g.drawRect(trail[i] / 1000, trail[i] % 1000, 3, 3);
                if (sent > 0) { g.setColor(0x00ff00); g.fillRect(216, 130, 16, 16); }
                if (sentReleased > 0) { g.setColor(0x00ffff); g.fillRect(216, 150, 16, 16); }
                if (sentAction > 0) { g.setColor(0xff0000); g.fillRect(216, 170, 16, 16); }
                if (sentSkt > 0) { g.setColor(0xff00ff); g.fillRect(216, 190, 16, 16); }
                if (tx >= 0) { g.setColor(0x40ff40); g.fillArc(tx - 5, ty - 5, 10, 10, 0, 360); }
                // MIDP FG/BG: orange, blue, white and grey for hideNotify,
                // showNotify, pauseApp and startApp again
                if (hides > 0) { g.setColor(0xff8000); g.fillRect(192, 130, 16, 16); }
                if (shows > 0) { g.setColor(0x0080ff); g.fillRect(192, 150, 16, 16); }
                if (paused > 0) { g.setColor(0xffffff); g.fillRect(192, 170, 16, 16); }
                if (resumed > 0) { g.setColor(0x808080); g.fillRect(192, 190, 16, 16); }
                // the text font: a bar as wide as it is high, and one as
                // wide as a word
                Font font = Font.getDefaultFont();
                g.setColor(0xffffff);
                g.fillRect(2, 210, font.getHeight(), 4);
                g.fillRect(2, 218, font.stringWidth("Width"), 4);
                if (want3d && scene == null) scene = new Scene();
                if (scene != null) scene.draw(g, 232);
                // not over FreeJ2ME's veil, if it was sent away meanwhile
                if (!hidden) flushGraphics();
                frames++;
                if (frames % 30 == 0) save();
                try { Thread.sleep(33); } catch (InterruptedException e) { }
            }
        }

        void save() {
            try {
                RecordStore rs = RecordStore.openRecordStore("score", true);
                byte[] b = Integer.toString(frames * 7 + x).getBytes();
                if (rs.getNumRecords() == 0) rs.addRecord(b, 0, b.length);
                else rs.setRecord(1, b, 0, b.length);
                saved = Integer.parseInt(new String(rs.getRecord(1)));
                rs.closeRecordStore();
            } catch (Exception e) {
                saved = -1;
            }
        }
    }
}
