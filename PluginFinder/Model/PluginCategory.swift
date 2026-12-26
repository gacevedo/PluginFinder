import Foundation

/// What a plugin does. A plugin can be in several categories (a channel strip is also an EQ).
nonisolated enum PluginCategory: String, Codable, CaseIterable, Sendable, Identifiable {
    case eq, filter, compressor, limiter, gate, deEsser, transient
    case saturation, preamp, enhancer, channelStrip, amp
    case reverb, delay, modulation, pitch, stereo
    case restoration, analyzer, utility
    case synth, sampler, drums, instrument

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .eq: "EQ"
        case .filter: "Filter"
        case .compressor: "Compressor"
        case .limiter: "Limiter & Clipper"
        case .gate: "Gate & Expander"
        case .deEsser: "De-esser"
        case .transient: "Transient Shaper"
        case .saturation: "Saturation & Color"
        case .preamp: "Preamp"
        case .enhancer: "Exciter & Enhancer"
        case .channelStrip: "Channel Strip & Suite"
        case .amp: "Amp & Cab"
        case .reverb: "Reverb"
        case .delay: "Delay"
        case .modulation: "Modulation"
        case .pitch: "Pitch & Tuning"
        case .stereo: "Stereo & Spatial"
        case .restoration: "Restoration"
        case .analyzer: "Analyzer & Meter"
        case .utility: "Utility"
        case .synth: "Synth"
        case .sampler: "Sampler"
        case .drums: "Drums"
        case .instrument: "Instrument"
        }
    }

    /// One-word label for tight spaces such as result rows.
    var shortName: String {
        switch self {
        case .limiter: "Limiter"
        case .gate: "Gate"
        case .transient: "Transient"
        case .saturation: "Saturation"
        case .enhancer: "Exciter"
        case .channelStrip: "Channel Strip"
        case .amp: "Amp"
        case .pitch: "Pitch"
        case .stereo: "Stereo"
        case .analyzer: "Analyzer"
        default: displayName
        }
    }

    var symbol: String {
        switch self {
        case .eq: "slider.vertical.3"
        case .filter: "line.3.horizontal.decrease"
        case .compressor: "arrow.down.right.and.arrow.up.left"
        case .limiter: "arrow.down.to.line"
        case .gate: "door.left.hand.open"
        case .deEsser: "mouth"
        case .transient: "waveform.path.ecg"
        case .saturation: "flame"
        case .preamp: "dial.medium"
        case .enhancer: "sparkles"
        case .channelStrip: "slider.horizontal.3"
        case .amp: "hifispeaker"
        case .reverb: "dot.radiowaves.left.and.right"
        case .delay: "repeat"
        case .modulation: "waveform.path"
        case .pitch: "tuningfork"
        case .stereo: "arrow.left.and.right"
        case .restoration: "bandage"
        case .analyzer: "chart.bar.xaxis"
        case .utility: "wrench.and.screwdriver"
        case .synth: "pianokeys"
        case .sampler: "square.grid.3x3"
        case .drums: "metronome"
        case .instrument: "music.note"
        }
    }

    /// Words a search query can use for this category ("comp", "verb", "de-ess").
    var searchTerms: [String] {
        switch self {
        case .eq: ["eq", "equalizer", "equaliser"]
        case .filter: ["filter"]
        case .compressor: ["compressor", "compression", "dynamics"]
        case .limiter: ["limiter", "clipper", "maximizer", "dynamics"]
        case .gate: ["gate", "expander", "dynamics"]
        case .deEsser: ["deesser", "de-esser", "sibilance"]
        case .transient: ["transient", "shaper"]
        case .saturation: ["saturation", "distortion", "color", "colour", "drive"]
        case .preamp: ["preamp", "pre-amp"]
        case .enhancer: ["exciter", "enhancer"]
        case .channelStrip: ["channel", "strip", "suite"]
        case .amp: ["amp", "amplifier", "cabinet", "guitar"]
        case .reverb: ["reverb", "verb"]
        case .delay: ["delay", "echo"]
        case .modulation: ["modulation", "chorus", "flanger", "phaser"]
        case .pitch: ["pitch", "tuning", "tune"]
        case .stereo: ["stereo", "spatial", "imager", "width"]
        case .restoration: ["restoration", "denoise", "repair"]
        case .analyzer: ["analyzer", "analyser", "meter"]
        case .utility: ["utility", "tool"]
        case .synth: ["synth", "synthesizer"]
        case .sampler: ["sampler"]
        case .drums: ["drums", "percussion"]
        case .instrument: ["instrument"]
        }
    }

    /// Categories that describe instruments rather than effects.
    var isInstrument: Bool {
        switch self {
        case .synth, .sampler, .drums, .instrument: true
        default: false
        }
    }
}

/// How a plugin sounds or how it is built: the "vintage" in "vintage compressor".
nonisolated enum PluginCharacter: String, Codable, CaseIterable, Sendable, Identifiable {
    // Overall sound
    case vintage, modern, clean, colored, warm, bright, smooth, punchy, aggressive, lofi, creative
    // Technology and circuit
    case analog, digital, tape, tube, fet, opto, vca, variMu, diodeBridge, transformer, passive, console
    // Space
    case plate, spring, hall, room, chamber, shimmer
    // Design
    case linearPhase, dynamic, multiband

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .clean: "Clean"
        case .lofi: "Lo-fi"
        case .fet: "FET"
        case .opto: "Opto"
        case .vca: "VCA"
        case .variMu: "Vari-mu"
        case .diodeBridge: "Diode bridge"
        case .linearPhase: "Linear phase"
        case .dynamic: "Dynamic"
        default: rawValue.prefix(1).uppercased() + rawValue.dropFirst()
        }
    }

    /// Words a search query can use for this character.
    var searchTerms: [String] {
        switch self {
        case .clean: ["clean", "transparent"]
        case .colored: ["colored", "coloured", "color", "colour"]
        case .lofi: ["lofi", "lo-fi"]
        case .tube: ["tube", "valve"]
        case .opto: ["opto", "optical"]
        case .variMu: ["varimu", "vari-mu"]
        case .diodeBridge: ["diode"]
        case .linearPhase: ["linear"]
        default: [rawValue.lowercased()]
        }
    }

    enum Group: String, CaseIterable {
        case sound = "Sound", technology = "Technology", space = "Space", design = "Design"
    }

    var group: Group {
        switch self {
        case .vintage, .modern, .clean, .colored, .warm, .bright, .smooth, .punchy, .aggressive, .lofi, .creative:
            .sound
        case .analog, .digital, .tape, .tube, .fet, .opto, .vca, .variMu, .diodeBridge, .transformer, .passive, .console:
            .technology
        case .plate, .spring, .hall, .room, .chamber, .shimmer:
            .space
        case .linearPhase, .dynamic, .multiband:
            .design
        }
    }
}
