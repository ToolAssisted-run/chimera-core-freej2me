import java.io.ByteArrayOutputStream;
import java.io.DataInputStream;
import java.io.InputStream;
import java.io.InputStreamReader;
import javax.microedition.lcdui.Canvas;
import javax.microedition.lcdui.Display;
import javax.microedition.lcdui.Font;
import javax.microedition.lcdui.Graphics;
import javax.microedition.lcdui.Image;
import javax.microedition.midlet.MIDlet;

/* The text MIDlet of the FreeJ2ME core (chimera#735): Chinese text got the
 * ways a game gets it, and what each way gives with the machine's text
 * encoding. For each way, one row: its name, whether the text is the
 * sentence it should be ("=" yes, "X" no), how many of its characters the
 * fonts have no picture for (drawn as the box Java draws for those), and the
 * start of the text as drawn. Then the round trips a game makes with bytes
 * kept in a String. A square at the top right sums it up: green when the
 * text written into the MIDlet (in its classes, in UTF-8, with writeUTF and
 * through a Reader) is right and every character has a picture, red when
 * not. The round trips: 256 bytes, one of each value, made a String and
 * back (same or not, then the String's length / the bytes' length), the
 * String read a character a byte (an exception's name if it fails), the
 * characters 0 to 255 made bytes and back, and the machine's
 * microedition.encoding.
 *
 * The sentence is made up for this test ("Little Long was reading by the
 * river; hearing the wind, he ran home and told his mother there are many
 * fish here"), in Simplified Chinese: a Japanese font has some of its
 * characters and not others.
 * SPDX-License-Identifier: MIT */
public class TextMIDlet extends MIDlet {
    static final String SENTENCE = "小龙在河边读书，听见风声就跑回家，对妈妈说这里的鱼很多。";
    /* the same in Traditional characters, for Big5 */
    static final String TRADITIONAL = "小龍在河邊讀書，聽見風聲就跑回家。";

    protected void startApp() {
        final Screen screen = new Screen();
        Display.getDisplay(this).setCurrent(screen);
        // drawn again and again, so that it shows whether or not the
        // machine draws a screen when it is set
        new Thread() {
            public void run() {
                while (true) {
                    screen.repaint();
                    try { Thread.sleep(100); } catch (InterruptedException e) { }
                }
            }
        }.start();
    }

    protected void pauseApp() { }

    protected void destroyApp(boolean unconditional) { }

    static byte[] resource(String name) {
        try {
            InputStream in = TextMIDlet.class.getResourceAsStream(name);
            ByteArrayOutputStream out = new ByteArrayOutputStream();
            int c;
            while ((c = in.read()) >= 0) out.write(c);
            in.close();
            return out.toByteArray();
        } catch (Exception e) {
            return new byte[0];
        }
    }

    static class Screen extends Canvas {
        final Font font = Font.getFont(Font.FACE_SYSTEM, Font.STYLE_PLAIN, Font.SIZE_SMALL);
        final String[] names = new String[16];
        final String[] texts = new String[16];
        final String[] expected = new String[16];
        int n;
        final String[] trips = new String[8];
        int nTrips;
        int[] box;
        final int[] boxes = new int[16];

        Screen() {
            setFullScreenMode(true);
            add("literal", SENTENCE, SENTENCE);
            add("utf8 as UTF-8", decode(resource("/zh-utf8.txt"), "UTF-8"), SENTENCE);
            String utf = "?";
            try { utf = new DataInputStream(TextMIDlet.class.getResourceAsStream("/zh-writeutf.bin")).readUTF(); }
            catch (Exception e) { utf = e.getClass().getName(); }
            add("readUTF", utf, SENTENCE);
            String reader = "?";
            try {
                InputStreamReader r = new InputStreamReader(TextMIDlet.class.getResourceAsStream("/zh-utf8.txt"), "UTF-8");
                StringBuffer b = new StringBuffer();
                int c;
                while ((c = r.read()) >= 0) b.append((char) c);
                reader = b.toString();
            } catch (Exception e) { reader = e.getClass().getName(); }
            add("Reader UTF-8", reader, SENTENCE);
            add("utf8 default", new String(resource("/zh-utf8.txt")), SENTENCE);
            add("gbk default", new String(resource("/zh-gbk.txt")), SENTENCE);
            add("gbk as GBK", decode(resource("/zh-gbk.txt"), "GBK"), SENTENCE);
            add("big5 default", new String(resource("/zh-big5.txt")), TRADITIONAL);

            // bytes kept in a String, as games keep a level or a save:
            // every byte value, there and back
            byte[] all = new byte[256];
            for (int i = 0; i < 256; i++) all[i] = (byte) i;
            String s = new String(all);
            byte[] back = s.getBytes();
            trips[nTrips++] = "bytes>text>bytes: " + (same(all, back) ? "same" : "DIFFERENT") + " " + s.length() + "/" + back.length;
            // reading them a character a byte, as a game that counts on it does
            String charAt = "ok";
            try { int sum = 0; for (int i = 0; i < all.length; i++) sum += s.charAt(i); }
            catch (Exception e) { charAt = e.getClass().getName().substring(e.getClass().getName().lastIndexOf('.') + 1); }
            trips[nTrips++] = "charAt: " + charAt;
            // every character from 0 to 255, there and back
            char[] chars = new char[256];
            for (int i = 0; i < 256; i++) chars[i] = (char) i;
            String c = new String(chars);
            trips[nTrips++] = "text>bytes>text: " + (c.equals(new String(c.getBytes())) ? "same" : "DIFFERENT");
            String enc = System.getProperty("microedition.encoding");
            trips[nTrips++] = "encoding: " + enc;
            for (int i = 0; i < n; i++) boxes[i] = missing(texts[i]);
        }

        static String decode(byte[] b, String encoding) {
            try { return new String(b, encoding); }
            catch (Exception e) { return e.getClass().getName(); }
        }

        static boolean same(byte[] a, byte[] b) {
            if (a.length != b.length) return false;
            for (int i = 0; i < a.length; i++) if (a[i] != b[i]) return false;
            return true;
        }

        void add(String name, String text, String want) {
            names[n] = name; texts[n] = text; expected[n] = want; n++;
        }

        /* the pixels of one character, drawn black on white */
        int[] glyph(char c) {
            int s = font.getHeight() + 4;
            Image img = Image.createImage(s, s);
            Graphics g = img.getGraphics();
            g.setColor(0xffffff);
            g.fillRect(0, 0, s, s);
            g.setColor(0x000000);
            g.setFont(font);
            g.drawChar(c, 1, 1, Graphics.TOP | Graphics.LEFT);
            int[] px = new int[s * s];
            img.getRGB(px, 0, s, 0, 0, s, s);
            return px;
        }

        static boolean same(int[] a, int[] b) {
            for (int i = 0; i < a.length; i++) if (a[i] != b[i]) return false;
            return true;
        }

        /* how many characters of a text the fonts have no picture for: they
         * draw as a character no font has does (U+FFFF is no character) */
        int missing(String text) {
            if (box == null) box = glyph('￿');
            int m = 0;
            for (int i = 0; i < text.length(); i++)
                if (text.charAt(i) > 0x7f && same(glyph(text.charAt(i)), box)) m++;
            return m;
        }

        protected void paint(Graphics g) {
            int w = getWidth();
            g.setColor(0x000000);
            g.fillRect(0, 0, w, getHeight());
            g.setFont(font);
            int fh = font.getHeight();
            int y = 2;
            boolean good = true;
            for (int i = 0; i < n; i++) {
                boolean right = texts[i].equals(expected[i]);
                int m = boxes[i];
                if (i < 4 && (!right || m > 0)) good = false;
                g.setColor(right ? 0x80ff80 : 0xff8080);
                g.drawString(names[i] + " " + (right ? "=" : "X") + " box " + m, 2, y, Graphics.TOP | Graphics.LEFT);
                y += fh;
                g.setColor(0xffffff);
                g.drawString(texts[i].length() > 14 ? texts[i].substring(0, 14) : texts[i], 2, y, Graphics.TOP | Graphics.LEFT);
                y += fh;
            }
            g.setColor(0xffff80);
            for (int i = 0; i < nTrips; i++) {
                g.drawString(trips[i], 2, y, Graphics.TOP | Graphics.LEFT);
                y += fh;
            }
            g.setColor(good ? 0x00ff00 : 0xff0000);
            g.fillRect(w - 18, 2, 16, 16);
        }
    }
}
