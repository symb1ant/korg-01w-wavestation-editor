// SPDX-License-Identifier: GPL-3.0-or-later
/// Names the 01/W's panel shows for numbers in a program or drum kit. Transcribed from the owner's manual's last page
/// (printed p. 218, "Wave Shaping List" and "Drum Sound"). Unverified against the synth's own
/// screen (the developer's LCD cannot be read); the scan is clear, so a typo here is a transcription slip.
/// Multisound names come from a different source, see `MultisoundNames`.
public enum WaveShapingNames {
    /// Table numbers 0…59.
    public static let all: [String] = [
        "Sine", "2 Cycle", "Frequency3", "Frequency7", "10 Cycle", "Cacoon", "DoubleSine", "Phase", "20 Cycle", "Attack Up",
        "Symmetry", "Frequency8", "Resonant 1", "Resonant 2", "Zinger", "GeoGraphic", "Reptile", "SyncSter", "Profile", "Star",
        "Take 1", "Vitalsings", "Forest", "Zigzag", "High Pass", "LineSine 1", "WS Bass", "Soft Curve", "Smoothy", "LogSine 1",
        "Take 2", "Take 3", "Take 4", "Take 5", "Experiment", "Real Steep", "Pulse 5", "BowwBass", "Pulse Oct.", "Inverter 1",
        "Integers", "Super Sqr", "LineSine 2", "Comb", "Snake", "Rezzo", "Super Res.", "Acordion", "Triangles", "Inverter 2",
        "7th Res.", "Waves", "Take 6", "Exciter", "Booster", "Claver", "Soft Road", "Rubber", "Parabola", "Wurly",
    ]
}

public enum DrumSoundNames {
    /// The internal drum sounds, numbered 0…118 in the manual's list. A drum kit's instrument number (Table 4, `01~77h`) is
    /// this number plus one; `00` is Off and `78h` and up are PCM card sounds.
    public static let all: [String] = [
        "Fat Kick", "Rock Kick", "Ambi.Kick", "Crisp Kick", "Punch Kick", "Real Kick", "Dance Kick", "Gated Kick", "ProcesKick",
        "Metal Kick", "Syn Kick 1", "Syn Kick 2", "Snare 1", "Snare 2", "PicloSnare", "Soft Snare", "TightSnare",
        "Ambi.Snare", "Rev Snare", "RollSnare1", "RollSnare2", "Rock Snare", "GatedSnare", "HouseSnare", "Syn Snare1",
        "Syn Snare2", "Fist", "Side Stick", "Syn Rim", "CrshCymbal", "Tite HH", "Close HH", "Open HH", "Pedal HH",
        "CloseSynHH", "Open SynHH", "Ride Edge", "Ride Cup", "Tom", "ProcessTom", "Syn Tom 1", "Syn Tom 2", "Agogo",
        "Lo Bongo", "Hi Bongo", "Slap Bongo", "Claves", "Syn Claves", "Open Conga", "Slap Conga", "Palm Conga",
        "Mute Conga", "Maracas", "L-Shaker", "S-Shaker", "Cabasa", "MuteTriang", "OpenTriang", "Tambourine", "Cowbell",
        "R-Timbal", "Hi Timbal", "Lo Timbal", "WoodBlockH", "WoodBlockM", "WoodBlockL", "Hand Claps", "Zap 1",
        "Zap 2", "Stick Hit", "Scratch Hi", "Scratch Lo", "ScratchDbl", "Castanet", "FingerSnap", "Industry", "Rev Thing",
        "Kalimba", "Marimba 1", "Marimba 2", "Marimba 3", "Log Drum 1", "Log Drum 2", "Digi.Bell", "BrightBell",
        "MetalBell1", "MetalBell2", "Gamelan 1", "Gamelan 2", "Pole", "TubulBel 1", "TubulBel 2", "Gong", "Wind Gong",
        "Alia Bass", "Spectrum 1", "Spectrum2a", "Spectrum2b", "Noise", "Stadium", "Thing", "Belltree",
        "Tri Roll", "Yo vox", "Flutter", "Timpani", "Orch Crash", "Music Box1", "Music Box2", "Tron Up", "Clicker 1",
        "Clicker 2", "Clicker 3", "Crickets", "Crash 2", "Orch Hit", "Wind Bell", "Metronome1", "Metronome2",
    ]
}

/// The 255 preset multisounds (waveforms), numbered 0…254 as the programs store them (a program's oscillator byte is the number
/// itself). Source: Cliff Canyon's 01/W guide, `https://www.indra.com/~cliffcan/01multis.htm` (a fan site; neither the owner's
/// manual nor Korg's Voice Name List has this list). **Checked against the developer's real programs:** the oscillator
/// numbers of A13 "Alto Sax", A57 "Harp", A61 "Clav", A75 "Log Drums", A87 "Air Vox" and A70 "Aliabase" name the matching sounds.
/// "LP" is a looped version. The Pro and Pro X add a 256th, "A.Piano 2", that the 01/W does not have.
public enum MultisoundNames {
    public static let all: [String] = [
        "A. Piano", "E. Piano 1", "E. Piano 1 LP", "E. Piano 2", "E. Piano 2 LP",
        "Hard EP", "Hard EP LP", "Soft EP", "Soft EP LP", "Piano Pad 1",
        "Piano Pad 1 LP", "Piano Pad 2", "Piano Pad 2 LP", "Clav", "Clav LP",
        "Harpsicord", "Harpsicord LP", "Perc Organ 1", "Perc Organ 1 LP", "Perc Organ 2",
        "Perc Organ 2 LP", "Organ 1", "Organ 1 LP", "Organ 2", "Organ 2 LP",
        "Organ 3", "Organ 3 LP", "Rotary", "Pipe Organ 1", "Pipe Organ 1 LP",
        "Pipe Organ 2", "Accordion", "Accordion LP", "G. Guitar", "G. Guitar LP",
        "F. Guitar", "F. Guitar LP", "A. Guitar Harm", "Hard Pick", "E. Guitar",
        "Muted Guitar", "Guitar Harm 1", "Guitar Harm 2", "Distortd Guitar", "Distortd Guitar LP",
        "Banjo", "Harp", "A. Bass 1", "A. Bass 2", "A. Bass 2 LP",
        "A. Bass 3", "A. Bass 3 LP", "Fretless", "Fretless LP", "E. Bass 1",
        "E. Bass 2", "E. Bass 3", "E. Bass 3 LP", "Slap Bass 1", "Slap Bass 1 LP",
        "Slap Bass 2", "Synth Bass 1", "Synth Bass 2", "Tech Bass", "Tech Bass LP",
        "Kalimba", "Music Box", "Wood Box", "Log Drum", "Marimba",
        "Vibe", "Digi. Bell", "Bright Bell", "Bright Bell LP", "Metal Bell",
        "Metal Bell LP", "Tiny Bell", "Gamelan", "Pole", "Pole LP",
        "Tubular", "Gong 1", "Gong 1 LP", "Gong 2", "Gong 2 LP",
        "Split Bell", "Tuned Bell", "Harmonica", "Hard Flute 1", "Hard Flute 2",
        "Tin Flute", "Tin Flute LP", "Pan Flute", "Pan Flute LP", "Bottle",
        "Bassoon", "Oboe", "English Horn", "English Horn LP", "Bassoon-Oboe",
        "Bassoon-Oboe LP", "Clarinet", "Clarinet LP", "Baritone Sax", "Baritone Sax LP",
        "Tenor Sax", "Tenor Sax LP", "Alto Sax", "Alto Sax LP", "Soprano Sax",
        "Soprano Sax LP", "Tuba/FrnchHr", "Tuba/FrnchHr LP", "Trombone 1", "Trombone 2",
        "Muted Trombone", "Trumpet", "Trumpet LP", "Muted Trmpt", "Muted Trmpt LP",
        "Bright Horn", "Brass 1", "Brass 2", "String Ens", "String Ens LP1",
        "String Ens LP2", "String Ens LP3", "Ana Strings", "Analog", "PWM",
        "Violin", "Cello", "Pizzicato", "Voice", "Choir",
        "Soft Choir", "Ahhs", "Air Vox", "Chorello", "Yo Vox",
        "Syn Vox", "Syn Vox LP", "Lub Wave", "Ether Bell", "Ghostly",
        "Alia Bass", "Sync. Wave", "Spectrum 1", "Spectrum 2", "Spectrum 3",
        "Stadium", "Stadium NT", "Thing", "Thing NT", "Belltree",
        "Belltree NT", "Wind Bell", "Wind Bell NT", "Tri-Roll", "Tri-Roll NT",
        "Clicker", "Lore", "Lore NT", "Crickets 1", "Crickets 1 NT",
        "Crickets 2", "Crickets 2 NT", "Magic Bell", "Tron Up", "Tron Up LP",
        "Tron Up NT", "Tooter", "Tooter NT", "Flute FX", "Flute FX LP",
        "Flutter", "Flutter LP", "Tap 1", "Tap 2", "Tap 3",
        "Tap 4", "Tap 5", "Tap 6", "Orchestra Hit", "Snare Cast",
        "Syn Snare", "Rev Snare", "Fist", "Crash Cymbal", "Orchestra Crash",
        "Orchest Crsh LP", "Orchest Crsh NT", "Orchestra Perc", "Hi-Hat", "Hi-Hat NT",
        "Bell Ride", "Ping Ride", "Process Tom", "Timpani", "Timpani LP",
        "Cabasa", "Cabasa NT", "Agogo", "Cowbell", "Low bongo",
        "Claves", "Timbales", "Wood Block 1", "Wood Block 2", "Vibe Hit",
        "Syn Claves", "Syn Tom 1", "Syn Tom 2", "Zap 1", "Zap 2",
        "Industry 1", "Industry 1 NT", "Industry 2", "Industry 2 NT", "Rev Thing",
        "Digital 1", "Digital 2", "Mini 1a", "VS 102", "VS 38",
        "VS 39", "VS 48", "VS 52", "VS 57", "VS 58",
        "VS 71", "VS 72", "VS 88", "VS 89", "13-35",
        "DWGS Clav", "DWGS Organ 1", "DWGS Organ 2", "DWGS E.P. 1", "DWGS E.P. 2",
        "Saw", "Ramp", "Square", "Pulse 25%", "Pulse 16%",
        "Pulse 8%", "Pulse 4%", "Syn Sine 1", "Syn Sine 2", "Syn Sine 3",
        "Syn Sine 4", "Syn Sine 5", "Syn Sine 6", "Syn Sine 7", "Sine",
    ]
}
