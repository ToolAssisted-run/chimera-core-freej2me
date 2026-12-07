/*
	Java's synthesizer (Gervill), with a soundfont's instruments made only
	when a note asks for them (chimera#735). GPL-3.0-or-later.

	Gervill makes every instrument of a soundfont when the soundfont is
	loaded: with GeneralUser GS in FreeJ2ME's four synthesizers that was
	about 550 MB of Java heap and minutes in the core's interpreter. Here
	loadAllInstruments only takes note of the soundfont. Every program
	change and every note is seen on its way in - through the receiver the
	sequencer plays into, and through the channels FreeJ2ME plays tones on
	- and the instrument Gervill will look for is made just before, on the
	thread that sends it (the sequencer's, the game's), not on the thread
	that renders the sound. Gervill looks it up as SoftSynthesizer's
	findInstrument does, and so does this: by the channel's bank and
	program, channel 10 for drums, with the same fallbacks, an instrument
	of the soundfont first and one already loaded (Java's own) else.

	Everything happens on the machine's one clock, so where an instrument is
	made is the same in every run, and what was made is in the Java heap,
	which a savestate carries.
*/
package chimera.gs;

import java.util.ArrayList;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;

import javax.sound.midi.Instrument;
import javax.sound.midi.MidiChannel;
import javax.sound.midi.MidiMessage;
import javax.sound.midi.MidiUnavailableException;
import javax.sound.midi.Patch;
import javax.sound.midi.Receiver;
import javax.sound.midi.ShortMessage;
import javax.sound.midi.Soundbank;
import javax.sound.midi.Synthesizer;
import javax.sound.midi.Transmitter;
import javax.sound.midi.VoiceStatus;

import com.sun.media.sound.ModelPatch;

final class LazySynthesizer implements Synthesizer
{
	private final Synthesizer inner;
	/* each channel's bank and program, as Gervill's SoftChannel keeps them */
	private final int[] bank = new int[16], program = new int[16];
	/* the soundfont whose instruments are made on first use, by Gervill's key */
	private Soundbank soundfont;
	private final Map<String, Instrument> font = new HashMap<String, Instrument>();
	/* the keys of the instruments loaded otherwise (Java's own sounds) */
	private final Set<String> others = new HashSet<String>();
	private final Set<String> made = new HashSet<String>();
	private final List<Receiver> receivers = new ArrayList<Receiver>();
	private MidiChannel[] channels;

	LazySynthesizer(Synthesizer inner) { this.inner = inner; }

	/* SoftSynthesizer.patchToString */
	private static String key(Patch p)
	{
		final boolean drums = p instanceof ModelPatch && ((ModelPatch) p).isPercussion();
		return (drums ? "p." : "") + p.getProgram() + "." + p.getBank();
	}

	/* the keys SoftSynthesizer.findInstrument tries, in its order */
	private static String[] tried(int program, int bank, int channel)
	{
		if (bank >> 7 == 0x78 || bank >> 7 == 0x79)
		{
			final String p = bank >> 7 == 0x78 ? "p." : "";
			return new String[] { program + "." + bank, p + program + "." + ((bank & 128) << 7),
				p + program + "." + (bank & 128), p + program + ".0", p + program + "0.0" };
		}
		final String p = channel == 9 ? "p." : "";
		return new String[] { p + program + "." + bank, p + program + ".0", p + "0.0" };
	}

	/* makes the instrument a note on this channel will be played with, if it
	   is the soundfont's and not made yet */
	private synchronized void ensure(int channel)
	{
		if (soundfont == null || channel < 0 || channel > 15) { return; }
		for (String k : tried(program[channel], bank[channel], channel))
		{
			final Instrument i = font.get(k);
			if (i != null)
			{
				if (made.add(k)) { inner.loadInstrument(i); }
				return;
			}
			if (others.contains(k)) { return; }
		}
	}

	/* what a message changes of a channel's bank and program, and the
	   instrument it needs (SoftChannel: controller 0 sets the bank's high
	   7 bits and clears the low ones, controller 32 sets the low ones) */
	private synchronized void seen(int command, int channel, int data1, int data2)
	{
		if (channel < 0 || channel > 15) { return; }
		switch (command)
		{
			case ShortMessage.CONTROL_CHANGE:
				if (data1 == 0) { bank[channel] = data2 << 7; }
				else if (data1 == 32) { bank[channel] = (bank[channel] & (127 << 7)) + data2; }
				break;
			case ShortMessage.PROGRAM_CHANGE:
				program[channel] = data1;
				ensure(channel);
				break;
			case ShortMessage.NOTE_ON:
				if (data2 > 0) { ensure(channel); }
				break;
			default:
				break;
		}
	}

	private final class Lazy implements Receiver
	{
		private final Receiver to;
		Lazy(Receiver to) { this.to = to; }

		public void send(MidiMessage m, long timeStamp)
		{
			if (m instanceof ShortMessage)
			{
				final ShortMessage s = (ShortMessage) m;
				if (s.getStatus() == ShortMessage.SYSTEM_RESET)
				{
					synchronized (LazySynthesizer.this)
					{
						java.util.Arrays.fill(bank, 0);
						java.util.Arrays.fill(program, 0);
					}
				}
				else { seen(s.getCommand(), s.getChannel(), s.getData1(), s.getData2()); }
			}
			to.send(m, timeStamp);
		}

		public void close()
		{
			synchronized (receivers) { receivers.remove(this); }
			to.close();
		}
	}

	private final class Channel implements MidiChannel
	{
		private final MidiChannel to;
		private final int n;
		Channel(MidiChannel to, int n) { this.to = to; this.n = n; }

		public void noteOn(int note, int velocity) { if (velocity > 0) { ensure(n); } to.noteOn(note, velocity); }
		public void noteOff(int note, int velocity) { to.noteOff(note, velocity); }
		public void noteOff(int note) { to.noteOff(note); }
		public void setPolyPressure(int note, int pressure) { to.setPolyPressure(note, pressure); }
		public int getPolyPressure(int note) { return to.getPolyPressure(note); }
		public void setChannelPressure(int pressure) { to.setChannelPressure(pressure); }
		public int getChannelPressure() { return to.getChannelPressure(); }
		public void controlChange(int controller, int value) { seen(ShortMessage.CONTROL_CHANGE, n, controller, value); to.controlChange(controller, value); }
		public int getController(int controller) { return to.getController(controller); }
		public void programChange(int p) { seen(ShortMessage.PROGRAM_CHANGE, n, p & 127, 0); to.programChange(p); }
		public void programChange(int b, int p)
		{
			synchronized (LazySynthesizer.this)
			{
				bank[n] = Math.max(0, Math.min(b, 16383));
				program[n] = Math.max(0, Math.min(p, 127));
				ensure(n);
			}
			to.programChange(b, p);
		}
		public int getProgram() { return to.getProgram(); }
		public void setPitchBend(int bend) { to.setPitchBend(bend); }
		public int getPitchBend() { return to.getPitchBend(); }
		public void resetAllControllers() { to.resetAllControllers(); }
		public void allNotesOff() { to.allNotesOff(); }
		public void allSoundOff() { to.allSoundOff(); }
		public boolean localControl(boolean on) { return to.localControl(on); }
		public void setMono(boolean on) { to.setMono(on); }
		public boolean getMono() { return to.getMono(); }
		public void setOmni(boolean on) { to.setOmni(on); }
		public boolean getOmni() { return to.getOmni(); }
		public void setMute(boolean mute) { to.setMute(mute); }
		public boolean getMute() { return to.getMute(); }
		public void setSolo(boolean solo) { to.setSolo(solo); }
		public boolean getSolo() { return to.getSolo(); }
	}

	/* ---- the soundfont: taken note of, its instruments made on first use ---- */

	public synchronized boolean loadAllInstruments(Soundbank sb)
	{
		if (sb == null || sb == inner.getDefaultSoundbank()) { return inner.loadAllInstruments(sb); }
		if (!inner.isSoundbankSupported(sb)) { return false; }
		soundfont = sb;
		font.clear();
		made.clear();
		others.clear();
		for (Instrument i : sb.getInstruments()) { font.put(key(i.getPatch()), i); }
		for (Instrument i : inner.getLoadedInstruments()) { others.add(key(i.getPatch())); }
		return true;
	}

	public synchronized void unloadAllInstruments(Soundbank sb)
	{
		if (sb != null && sb == soundfont)
		{
			soundfont = null;
			font.clear();
			made.clear();
		}
		inner.unloadAllInstruments(sb);
	}

	/* ---- the rest is Gervill's ---- */

	public MidiChannel[] getChannels()
	{
		synchronized (this)
		{
			if (channels == null)
			{
				final MidiChannel[] c = inner.getChannels();
				channels = new MidiChannel[c.length];
				for (int i = 0; i < c.length; i++) { channels[i] = c[i] == null ? null : new Channel(c[i], i); }
			}
			return channels.clone();
		}
	}

	public Receiver getReceiver() throws MidiUnavailableException
	{
		final Receiver r = new Lazy(inner.getReceiver());
		synchronized (receivers) { receivers.add(r); }
		return r;
	}

	public List<Receiver> getReceivers() { synchronized (receivers) { return new ArrayList<Receiver>(receivers); } }
	public Info getDeviceInfo() { return LazySynthesizerProvider.INFO; }
	public void open() throws MidiUnavailableException { inner.open(); }
	public void close() { inner.close(); }
	public boolean isOpen() { return inner.isOpen(); }
	public long getMicrosecondPosition() { return inner.getMicrosecondPosition(); }
	public int getMaxReceivers() { return inner.getMaxReceivers(); }
	public int getMaxTransmitters() { return inner.getMaxTransmitters(); }
	public Transmitter getTransmitter() throws MidiUnavailableException { return inner.getTransmitter(); }
	public List<Transmitter> getTransmitters() { return inner.getTransmitters(); }
	public int getMaxPolyphony() { return inner.getMaxPolyphony(); }
	public long getLatency() { return inner.getLatency(); }
	public VoiceStatus[] getVoiceStatus() { return inner.getVoiceStatus(); }
	public boolean isSoundbankSupported(Soundbank sb) { return inner.isSoundbankSupported(sb); }
	public boolean loadInstrument(Instrument i) { return inner.loadInstrument(i); }
	public void unloadInstrument(Instrument i) { inner.unloadInstrument(i); }
	public boolean remapInstrument(Instrument from, Instrument to) { return inner.remapInstrument(from, to); }
	public Soundbank getDefaultSoundbank() { return inner.getDefaultSoundbank(); }
	public Instrument[] getAvailableInstruments() { return inner.getAvailableInstruments(); }
	public Instrument[] getLoadedInstruments() { return inner.getLoadedInstruments(); }
	public boolean loadInstruments(Soundbank sb, Patch[] list) { return inner.loadInstruments(sb, list); }
	public void unloadInstruments(Soundbank sb, Patch[] list) { inner.unloadInstruments(sb, list); }
}
