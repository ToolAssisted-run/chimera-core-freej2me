import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import javax.microedition.lcdui.*;
import javax.microedition.lcdui.game.GameCanvas;
import javax.microedition.media.Manager;
import javax.microedition.media.Player;
import javax.microedition.midlet.MIDlet;

/* The tempo MIDlet of the FreeJ2ME core's tests (chimera#730): it plays a
 * MIDI file whose tempo changes half way through, in a loop, and keeps the
 * machine busy while it does, as a game that draws as fast as it can does.
 *
 * The file: 96 ticks a beat, a short note on every beat. The first eight
 * beats at 120 beats a minute (a note every 0.5 s), then a tempo change to
 * 200 (a note every 0.3 s) for eight more, 6.4 s in all. The test finds the
 * notes in the sound the core gives and checks the time between them.
 *
 * The busy part: a thread that draws and does arithmetic without ever
 * sleeping, only yielding. Pressing 1 stops it (the machine is then idle
 * but for the music); the screen says which it is.
 *
 * Num 3 plays a second tune once, with instruments the first does not use:
 * an organ on channel 2 and drums on channel 10 (chimera#735, where an
 * instrument is made the first time a note asks for it).
 *
 * A red square at the bottom right once the phone has called paint(), which
 * this MIDlet never asks for: FreeJ2ME does when the screen is brought
 * forward and Repaint on MIDP Display setCurrent is on (chimera#735).
 * SPDX-License-Identifier: MIT */
public class TempoMIDlet extends MIDlet {
    private Busy busy;

    protected void startApp() {
        if (busy != null) return;
        busy = new Busy();
        Display.getDisplay(this).setCurrent(busy);
        try {
            Player music = Manager.createPlayer(new ByteArrayInputStream(tune()), "audio/midi");
            music.setLoopCount(-1);
            music.start();
        } catch (Exception e) {
            busy.audio = "no sound: " + e;
        }
        new Thread(busy).start();
    }

    protected void pauseApp() { }
    protected void destroyApp(boolean unconditional) { }

    static void delta(ByteArrayOutputStream t, int ticks) {
        // a variable-length quantity
        if (ticks >= 128) t.write(0x80 | (ticks >> 7));
        t.write(ticks & 0x7f);
    }

    static void tempo(ByteArrayOutputStream t, int micros) {
        t.write(0xff); t.write(0x51); t.write(3);
        t.write(micros >> 16); t.write(micros >> 8); t.write(micros);
    }

    /* eight notes a beat apart at 120 beats a minute, then eight at 200 */
    /* the second tune: four bars of an organ chord and drums, 120 beats a minute */
    static byte[] second() {
        ByteArrayOutputStream t = new ByteArrayOutputStream();
        delta(t, 0); t.write(0xc1); t.write(19);                 // channel 2: church organ
        for (int i = 0; i < 16; i++) {
            delta(t, i == 0 ? 0 : 72);
            t.write(0x91); t.write(60 + (i % 4) * 2); t.write(100);
            delta(t, 0); t.write(0x99); t.write(i % 2 == 0 ? 36 : 38); t.write(110);   // bass drum, snare
            delta(t, 0); t.write(0x99); t.write(42); t.write(90);                       // closed hi-hat
            delta(t, 24); t.write(0x81); t.write(60 + (i % 4) * 2); t.write(0);
            delta(t, 0); t.write(0x89); t.write(i % 2 == 0 ? 36 : 38); t.write(0);
            delta(t, 0); t.write(0x89); t.write(42); t.write(0);
        }
        delta(t, 72); t.write(0xff); t.write(0x2f); t.write(0);
        return file(t.toByteArray());
    }

    static byte[] file(byte[] track) {
        byte[] head = { 'M', 'T', 'h', 'd', 0, 0, 0, 6, 0, 0, 0, 1, 0, 96,
                        'M', 'T', 'r', 'k', 0, 0, (byte)(track.length >> 8), (byte)track.length };
        byte[] all = new byte[head.length + track.length];
        System.arraycopy(head, 0, all, 0, head.length);
        System.arraycopy(track, 0, all, head.length, track.length);
        return all;
    }

    static byte[] tune() {
        ByteArrayOutputStream t = new ByteArrayOutputStream();
        delta(t, 0); tempo(t, 500000);
        delta(t, 0); t.write(0xc0); t.write(80);                 // program: square lead
        for (int i = 0; i < 16; i++) {
            delta(t, i == 0 ? 0 : 72);
            if (i == 8) { tempo(t, 300000); delta(t, 0); }
            t.write(0x90); t.write(i < 8 ? 72 : 79); t.write(120);
            delta(t, 24); t.write(0x80); t.write(i < 8 ? 72 : 79); t.write(0);
        }
        delta(t, 72); t.write(0xff); t.write(0x2f); t.write(0);   // end of track, on the beat
        byte[] track = t.toByteArray();
        byte[] head = { 'M', 'T', 'h', 'd', 0, 0, 0, 6, 0, 0, 0, 1, 0, 96,
                        'M', 'T', 'r', 'k', 0, 0, (byte)(track.length >> 8), (byte)track.length };
        byte[] all = new byte[head.length + track.length];
        System.arraycopy(head, 0, all, 0, head.length);
        System.arraycopy(track, 0, all, head.length, track.length);
        return all;
    }

    static class Busy extends GameCanvas implements Runnable {
        volatile boolean idle;
        Player second;
        volatile int painted;
        String audio = "music";
        int frames;

        Busy() { super(false); }

        public void paint(Graphics g) {
            painted++;
            super.paint(g);
        }

        public void keyPressed(int code) {
            if (code == KEY_NUM1) idle = true;
            if (code == KEY_NUM3 && second == null) {
                try {
                    second = Manager.createPlayer(new ByteArrayInputStream(second()), "audio/midi");
                    second.start();
                } catch (Exception e) {
                    audio = "no second tune: " + e;
                }
            }
        }

        public void run() {
            Graphics g = getGraphics();
            int x = 0;
            for (;;) {
                if (idle) {
                    try { Thread.sleep(100); } catch (InterruptedException e) { }
                } else {
                    for (int i = 0; i < 20000; i++) x = x * 31 + i;
                }
                g.setColor(0x203040);
                g.fillRect(0, 0, getWidth(), getHeight());
                g.setColor(0xffffff);
                g.drawString((idle ? "idle " : "busy ") + frames + " " + (x & 0xff), 2, 2, Graphics.TOP | Graphics.LEFT);
                g.drawString(audio, 2, 20, Graphics.TOP | Graphics.LEFT);
                if (painted > 0) { g.setColor(0xff0000); g.fillRect(200, 280, 16, 16); }
                flushGraphics();
                frames++;
                Thread.yield();
            }
        }
    }
}
