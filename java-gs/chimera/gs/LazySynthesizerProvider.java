/*
	The synthesizers of a machine whose Sound is "generaluser" (chimera#735).
	GPL-3.0-or-later, like the rest of the core's Java.

	This jar is on the class path only when Sound is "generaluser", and the
	core names this provider as the one MidiSystem.getSynthesizer() asks
	(javax.sound.midi.Synthesizer). A machine with Java's own sounds runs
	none of it, and its jars and the class library are the ones it had: a
	change to either changes what such a machine does.
*/
package chimera.gs;

import javax.sound.midi.MidiDevice;
import javax.sound.midi.MidiSystem;
import javax.sound.midi.MidiUnavailableException;
import javax.sound.midi.Synthesizer;
import javax.sound.midi.spi.MidiDeviceProvider;

public final class LazySynthesizerProvider extends MidiDeviceProvider
{
	static final MidiDevice.Info INFO = new MidiDevice.Info("Gervill, instruments made on first use",
		"Chimera", "Java's synthesizer, which makes a soundfont's instruments only when a note asks for them", "1") { };

	@Override
	public MidiDevice.Info[] getDeviceInfo() { return new MidiDevice.Info[] { INFO }; }

	@Override
	public MidiDevice getDevice(MidiDevice.Info info)
	{
		if (info != INFO) { throw new IllegalArgumentException("not this provider's device: " + info); }
		try { return new LazySynthesizer(gervill()); }
		catch (MidiUnavailableException e) { throw new IllegalArgumentException(e); }
	}

	/* a new synthesizer of Java's own (Gervill's provider makes one a call) */
	private static Synthesizer gervill() throws MidiUnavailableException
	{
		for (MidiDevice.Info i : MidiSystem.getMidiDeviceInfo())
		{
			if (i != INFO && "Gervill".equals(i.getName()))
			{
				MidiDevice d = MidiSystem.getMidiDevice(i);
				if (d instanceof Synthesizer) { return (Synthesizer) d; }
			}
		}
		throw new MidiUnavailableException("Java's synthesizer (Gervill) was not found");
	}
}
