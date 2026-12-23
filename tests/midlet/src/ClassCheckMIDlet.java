import javax.microedition.lcdui.Canvas;
import javax.microedition.lcdui.Display;
import javax.microedition.lcdui.Font;
import javax.microedition.lcdui.Graphics;
import javax.microedition.midlet.MIDlet;

/* The class-lookup MIDlet of the FreeJ2ME core (chimera#867): checks how
 * Class.forName handles Sprint PCS classes and normal classes. Some games
 * (such as Demon Slayer 4, upstream freej2me-plus#336) probe
 * Class.forName("com.sprintpcs.util.System") as an anti-emulator check and
 * refuse to start a new game if it succeeds. FreeJ2ME-Plus rejects
 * Class.forName calls for com.sprintpcs.* with ClassNotFoundException while
 * leaving normal Class.forName calls (JDK classes and the MIDlet's own
 * classes) and direct references to com.sprintpcs.* working.
 *
 * Five 16x16 squares down the right edge show each check (green pass, red
 * fail), and the top-right square summarizes all five:
 *   1. Class.forName("com.sprintpcs.util.System") throws ClassNotFoundException
 *   2. Class.forName("com.sprintpcs.media.Clip") (built at runtime) throws
 *      ClassNotFoundException
 *   3. Class.forName("java.lang.String") returns String.class
 *   4. Class.forName("ClassCheckMIDlet") returns ClassCheckMIDlet.class
 *   5. Direct call to com.sprintpcs.util.System.getSystemState("probe") works
 * SPDX-License-Identifier: MIT */
public class ClassCheckMIDlet extends MIDlet {
    protected void startApp() {
        final Screen screen = new Screen();
        Display.getDisplay(this).setCurrent(screen);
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

    static class Screen extends Canvas {
        final Font font = Font.getFont(Font.FACE_SYSTEM, Font.STYLE_PLAIN, Font.SIZE_SMALL);
        final String[] labels = {
            "forName sprint System",
            "forName sprint Clip",
            "forName java String",
            "forName self",
            "direct sprint call"
        };
        final boolean[] ok = new boolean[5];
        final String[] detail = new String[5];

        Screen() {
            setFullScreenMode(true);

            // 1. Literal Class.forName for com.sprintpcs.util.System must throw ClassNotFoundException
            try {
                Class c = Class.forName("com.sprintpcs.util.System");
                ok[0] = false;
                detail[0] = "loaded " + c.getName();
            } catch (ClassNotFoundException e) {
                ok[0] = true;
                detail[0] = "blocked";
            } catch (Throwable t) {
                ok[0] = false;
                detail[0] = t.getClass().getName();
            }

            // 2. Runtime-constructed com.sprintpcs.* name must also throw ClassNotFoundException
            String clipName = new StringBuffer("com.sprintpcs.").append("media.Clip").toString();
            try {
                Class c = Class.forName(clipName);
                ok[1] = false;
                detail[1] = "loaded " + c.getName();
            } catch (ClassNotFoundException e) {
                ok[1] = true;
                detail[1] = "blocked";
            } catch (Throwable t) {
                ok[1] = false;
                detail[1] = t.getClass().getName();
            }

            // 3. Standard library Class.forName must still work
            try {
                Class c = Class.forName("java.lang.String");
                ok[2] = (c == String.class);
                detail[2] = ok[2] ? "ok" : c.getName();
            } catch (Throwable t) {
                ok[2] = false;
                detail[2] = t.getClass().getName();
            }

            // 4. MIDlet's own class via Class.forName must still resolve through MIDletLoader
            try {
                Class c = Class.forName("ClassCheckMIDlet");
                ok[3] = (c == ClassCheckMIDlet.class);
                detail[3] = ok[3] ? "ok" : c.getName();
            } catch (Throwable t) {
                ok[3] = false;
                detail[3] = t.getClass().getName();
            }

            // 5. Direct reference to com.sprintpcs.util.System (not Class.forName) must still work
            try {
                String state = com.sprintpcs.util.System.getSystemState("probe");
                ok[4] = (state != null);
                detail[4] = ok[4] ? "ok" : "null";
            } catch (Throwable t) {
                ok[4] = false;
                detail[4] = t.getClass().getName();
            }
        }

        protected void paint(Graphics g) {
            int w = getWidth();
            g.setColor(0x000000);
            g.fillRect(0, 0, w, getHeight());
            g.setFont(font);
            boolean allOk = true;
            for (int i = 0; i < ok.length; i++) {
                if (!ok[i]) allOk = false;
                int y = 22 + i * 20;
                g.setColor(ok[i] ? 0x00ff00 : 0xff0000);
                g.fillRect(w - 18, y, 16, 16);
                g.drawString(labels[i] + ": " + detail[i], 2, y + 2, Graphics.TOP | Graphics.LEFT);
            }
            g.setColor(allOk ? 0x00ff00 : 0xff0000);
            g.fillRect(w - 18, 2, 16, 16);
        }
    }
}
