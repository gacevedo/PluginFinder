#if DEBUG
import Foundation

/// Questions with known good answers, asked about a made-up set of plugins, so a knowledge-base,
/// ranking or prompt change that makes answers worse shows up. `AskEvalTests` grades what code
/// picks; `make ask-eval` grades the on-device model, which unit tests can't run.
///
/// Expectations say what an engineer would accept, not what Ask answers today: when one fails,
/// fix the answer, and change the expectation only if it was wrong.
nonisolated enum AskEval {
    struct Case: Sendable {
        var question: String
        var inventory = Inventory.studio
        /// Good first answers: one of these must lead.
        var first: Set<String>
        /// Must be somewhere in the list.
        var includes: Set<String> = []
        /// Must not be in the list.
        var excludes: Set<String> = []

        /// What is wrong with an answer, best first; empty when it passes.
        func problems(with answer: [String]) -> [String] {
            guard let top = answer.first else { return ["no answer"] }
            var problems: [String] = []
            if !first.contains(top) { problems.append("\(top) is first, not \(Self.list(first, " or "))") }
            let missing = includes.subtracting(answer)
            if !missing.isEmpty { problems.append("missing \(Self.list(missing))") }
            let wrong = excludes.intersection(answer)
            if !wrong.isEmpty { problems.append("shows \(Self.list(wrong))") }
            return problems
        }

        private static func list(_ names: Set<String>, _ separator: String = ", ") -> String {
            names.sorted().joined(separator: separator)
        }
    }

    /// A chain question, with the plugins that would do for each step, in signal order.
    struct ChainCase: Sendable {
        var question: String
        var inventory = Inventory.studio
        var steps: [Set<String>]
    }

    // MARK: - Plugins

    enum Inventory: String, Sendable {
        /// A well-stocked studio: several good choices for most jobs, and tempting wrong ones.
        case studio
        /// Apple's Audio Units and a few free plugins.
        case starter

        /// Named as a scan reports them, and classified with the real knowledge base.
        var plugins: [Plugin] {
            let vendors = switch self {
            case .studio: AskEval.apple + AskEval.studio
            case .starter: AskEval.apple + AskEval.free
            }
            return vendors.flatMap { vendor, names in
                names.map { name in
                    let plugin = Plugin(id: "\(vendor) \(name)", name: name, vendor: vendor, version: nil, formats: [.au, .vst3],
                                        tags: [], kind: nil, locations: [])
                    return PluginClassifier.classify(plugin, knowledge: .bundled)
                }
            }
        }
    }

    private static let apple: [(String, [String])] = [
        ("Apple", ["AUBandpass", "AUDelay", "AUDistortion", "AUDynamicsProcessor", "AUFilter", "AUGraphicEQ", "AUHighShelfFilter",
                   "AUHipass", "AULowpass", "AULowShelfFilter", "AUMatrixReverb", "AUMultibandCompressor", "AUNBandEQ",
                   "AUNewPitch", "AUParametricEQ", "AUPeakLimiter", "AUPitch", "AUReverb", "AUSampleDelay", "AUSoundIsolation"]),
    ]

    private static let free: [(String, [String])] = [
        ("Tokyo Dawn Labs", ["TDR Kotelnikov", "TDR Nova"]),
        ("Valhalla DSP", ["ValhallaSupermassive"]),
    ]

    private static let studio: [(String, [String])] = [
        ("Antares", ["Auto-Tune Pro"]),
        ("Arturia", ["Chorus JUN-6", "Delay TAPE-201", "Mini V4", "Rev SPRING-636"]),
        ("FabFilter", ["Pro-C 2", "Pro-DS", "Pro-G", "Pro-L 2", "Pro-MB", "Pro-Q 4", "Pro-R 2", "Saturn 2", "Timeless 3"]),
        ("iZotope", ["Nectar 5 Voices", "Neutron 5 Transient Shaper", "Ozone 12 Imager", "Ozone 12 Low End Focus", "Ozone 12 Maximizer",
                     "Ozone 12 Unlimiter", "RX 12 De-hum", "RX 12 Dialogue Isolate", "RX 12 Mouth De-click", "RX 12 Voice De-noise"]),
        ("Neural DSP", ["Archetype Plini X", "Tone King Imperial MKII"]),
        ("oeksound", ["soothe3", "spiff"]),
        ("Soundtoys", ["Decapitator", "EchoBoy", "Little AlterBoy", "MicroShift", "PhaseMistress", "Tremolator"]),
        ("Universal Audio", ["UAD Ampeg SVTVR", "UAD Electro-Harmonix Big Muff", "UAD Neve 1073", "UAD Studer A800", "UAD Teletronix LA-2A"]),
        ("Universal Audio (UADx)", ["UADx Capitol Chambers", "UADx Pure Plate Reverb", "UADx Studer A800 Tape Recorder"]),
        ("Valhalla DSP", ["ValhallaRoom", "ValhallaShimmer", "ValhallaVintageVerb"]),
        ("Waves", ["CLA-2A", "CLA-76", "PuigChild 670", "PuigTec EQP-1A", "Scheps Omni Channel 2", "SSL G-Master Buss Compressor",
                   "Vocal Rider"]),
        ("Xfer Records", ["OTT", "Serum 2"]),
    ]

    private static let amps: Set = ["Archetype Plini X", "Tone King Imperial MKII", "UAD Ampeg SVTVR"]
    private static let optos: Set = ["CLA-2A", "UAD Teletronix LA-2A"]
    private static let tapes: Set = ["UAD Studer A800", "UADx Studer A800 Tape Recorder"]
    private static let cleanEQs: Set = ["Pro-Q 4", "soothe3"]

    // MARK: - Questions

    static let cases = [
        // Fixing a problem
        Case(question: "fix a muddy vocal", first: cleanEQs, includes: ["Pro-Q 4"], excludes: amps.union(["PuigTec EQP-1A"])),
        Case(question: "tame harsh resonances", first: ["soothe3"], includes: ["Pro-Q 4"]),
        Case(question: "tame harsh cymbals", first: cleanEQs, includes: cleanEQs),
        Case(question: "tame sibilance on a vocal", first: ["Pro-DS"]),
        Case(question: "too much ess in the vocal", first: ["Pro-DS"]),
        Case(question: "de-ess a vocal", first: ["Pro-DS"]),
        Case(question: "remove noise from dialogue", first: ["RX 12 Dialogue Isolate", "RX 12 Voice De-noise"],
             includes: ["RX 12 Dialogue Isolate", "RX 12 Voice De-noise"]),
        Case(question: "get rid of mains hum", first: ["RX 12 De-hum"]),
        Case(question: "remove mouth clicks", first: ["RX 12 Mouth De-click"]),
        Case(question: "tighten the low end", first: ["Ozone 12 Low End Focus"], excludes: amps),
        Case(question: "restore punch to an over-compressed mix", first: ["Ozone 12 Unlimiter"], excludes: ["Ozone 12 Maximizer"]),

        // Reaching a goal
        Case(question: "even out the level of a vocal", first: optos.union(["Vocal Rider"]), includes: ["Vocal Rider"], excludes: ["OTT"]),
        Case(question: "glue the drum bus", first: ["SSL G-Master Buss Compressor"]),
        Case(question: "add air to a vocal", first: ["PuigTec EQP-1A", "UAD Neve 1073"], includes: ["PuigTec EQP-1A"]),
        Case(question: "make the master louder", first: ["Ozone 12 Maximizer", "Pro-L 2"], includes: ["Ozone 12 Maximizer", "Pro-L 2"]),
        Case(question: "more snap on the snare", first: ["Neutron 5 Transient Shaper", "spiff"]),
        Case(question: "make the synths wider", first: ["MicroShift", "Ozone 12 Imager"], includes: ["MicroShift", "Ozone 12 Imager"]),
        Case(question: "vocal harmonies", first: ["Nectar 5 Voices"]),
        Case(question: "tune a vocal", first: ["Auto-Tune Pro"]),
        Case(question: "wide chorus for guitar", first: ["Chorus JUN-6", "MicroShift"], includes: ["Chorus JUN-6"], excludes: amps),
        Case(question: "stop drum bleed between hits", first: ["Pro-G"]),

        // A kind of plugin with a sound
        Case(question: "compress vocal with vintage color", first: ["CLA-2A", "CLA-76", "PuigChild 670", "UAD Teletronix LA-2A"],
             excludes: ["Pro-C 2", "OTT"]),
        Case(question: "transparent compressor", first: ["Pro-C 2"], excludes: ["CLA-76"]),
        Case(question: "vintage tube EQ", first: ["PuigTec EQP-1A"], excludes: ["Pro-Q 4"]),
        Case(question: "warm tape saturation", first: tapes, excludes: ["AUDistortion"]),
        Case(question: "small room for drums", first: ["ValhallaRoom"]),
        Case(question: "plate reverb for a vocal", first: ["UADx Pure Plate Reverb"]),
        Case(question: "spring reverb", first: ["Rev SPRING-636"]),
        Case(question: "tape echo", first: ["Delay TAPE-201", "EchoBoy"], includes: ["Delay TAPE-201", "EchoBoy"], excludes: tapes),
        Case(question: "clean guitar amp", first: ["Tone King Imperial MKII"]),
        Case(question: "analog synth bass", first: ["Mini V4"], excludes: amps),

        Case(question: "vintage preamp", first: ["UAD Neve 1073"], excludes: amps),
        Case(question: "mic pre for a vocal", first: ["UAD Neve 1073"], excludes: amps),
        Case(question: "clean up a vocal recording", first: ["RX 12 Dialogue Isolate", "RX 12 Mouth De-click", "RX 12 Voice De-noise"]),

        // Mastering: one kind of plugin is a list, not a chain
        Case(question: "mastering EQ", first: ["Pro-Q 4"], excludes: ["AUGraphicEQ"]),
        Case(question: "mastering compressor", first: ["PuigChild 670", "Pro-C 2", "Pro-MB", "SSL G-Master Buss Compressor"],
             includes: ["Pro-C 2", "SSL G-Master Buss Compressor"], excludes: ["OTT"]),
        Case(question: "mastering limiter", first: ["Ozone 12 Maximizer", "Pro-L 2"], includes: ["Ozone 12 Maximizer", "Pro-L 2"]),
        Case(question: "stereo widening for mastering", first: ["MicroShift", "Ozone 12 Imager"], includes: ["Ozone 12 Imager"]),
        Case(question: "glue the mix", first: ["SSL G-Master Buss Compressor"]),

        // Naming gear
        Case(question: "1176", first: ["CLA-76"], excludes: optos),
        Case(question: "LA-2A", first: optos, includes: ["CLA-2A"]),
        Case(question: "Pultec", first: ["PuigTec EQP-1A"]),
        Case(question: "Big Muff", first: ["UAD Electro-Harmonix Big Muff"]),
        Case(question: "fabfilter compressor", first: ["Pro-C 2"], includes: ["Pro-MB"]),

        // Little installed: the best of what there is
        Case(question: "fix a muddy vocal", inventory: .starter, first: ["TDR Nova"]),
        Case(question: "compress a vocal", inventory: .starter, first: ["TDR Kotelnikov"]),
        Case(question: "reverb for a vocal", inventory: .starter, first: ["AUMatrixReverb", "AUReverb", "ValhallaSupermassive"]),
        Case(question: "make the master louder", inventory: .starter, first: ["AUPeakLimiter"]),
        Case(question: "remove noise from dialogue", inventory: .starter, first: ["AUSoundIsolation"]),
    ]

    static let chains = [
        ChainCase(question: "modern vocal chain", steps: [
            cleanEQs, ["Pro-C 2"], ["Pro-DS"], tapes.union(["Decapitator", "Saturn 2"]), ["Pro-R 2"],
        ]),
        ChainCase(question: "vintage vocal chain", steps: [
            ["UAD Neve 1073"], cleanEQs, optos.union(["CLA-76", "PuigChild 670"]), ["Pro-DS"], tapes, ["UADx Capitol Chambers", "UADx Pure Plate Reverb"],
        ]),
        ChainCase(question: "vocal recording", steps: recordingSteps),
        ChainCase(question: "vocal recording chain", steps: recordingSteps),
        ChainCase(question: "vintage vocal recording", steps: recordingSteps),
        ChainCase(question: "vintage vocal recording chain", steps: recordingSteps),
        ChainCase(question: "best plugins for recording vocals", steps: recordingSteps),
        ChainCase(question: "record a vocal with an 1176", steps: [["UAD Neve 1073"], ["PuigTec EQP-1A"], ["CLA-76"], tapes]),
        ChainCase(question: "modern vocal recording", steps: [
            ["UAD Neve 1073"], ["Pro-Q 4"], ["Pro-C 2"], tapes.union(["Decapitator", "Saturn 2"]),
        ]),
        ChainCase(question: "bass guitar", steps: [["Ozone 12 Low End Focus", "Pro-Q 4"], ["CLA-76"], tapes]),
        ChainCase(question: "vocal", steps: vocalSteps),
        ChainCase(question: "drum bus chain", steps: [
            ["Pro-Q 4"], ["Neutron 5 Transient Shaper", "spiff"], ["SSL G-Master Buss Compressor"], tapes.union(["Decapitator"]),
        ]),
        ChainCase(question: "master chain", steps: masterSteps),
        ChainCase(question: "mastering chain", steps: masterSteps),
        ChainCase(question: "loud mastering chain", steps: masterSteps),
        ChainCase(question: "mix bus chain", steps: masterSteps),
        ChainCase(question: "2-bus chain", steps: masterSteps),
        // No chain asked for, but nothing else it could mean
        ChainCase(question: "best plugins for mastering", steps: masterSteps),
        ChainCase(question: "what should I put on my master?", steps: masterSteps),
        ChainCase(question: "how do I master my song", steps: masterSteps),
        // What is being mastered doesn't change the chain
        ChainCase(question: "mastering chain for a guitar track", steps: masterSteps),
        ChainCase(question: "mastering chain for an acoustic song", steps: masterSteps),
        ChainCase(question: "mastering chain for drum and bass", steps: masterSteps),
        ChainCase(question: "vintage mastering chain", steps: [["Pro-Q 4"], ["PuigChild 670"], tapes, loudness]),
        ChainCase(question: "transparent mastering chain", steps: [["Pro-Q 4"], ["Pro-C 2"], loudness]),
        ChainCase(question: "fabfilter mastering chain", steps: [["Pro-Q 4"], ["Pro-C 2"], ["Saturn 2"], ["Pro-L 2"]]),
        ChainCase(question: "mastering chain with a pultec", steps: [["PuigTec EQP-1A"], ["SSL G-Master Buss Compressor"], tapes, loudness]),
        ChainCase(question: "mastering chain without a limiter", steps: Array(masterSteps.dropLast())),
        // No distortion where warmth was meant
        ChainCase(question: "mastering chain", inventory: .starter, steps: [["TDR Nova"], ["TDR Kotelnikov"], ["AUPeakLimiter"]]),

        ChainCase(question: "vocal mix chain", steps: vocalSteps),
        ChainCase(question: "rap vocal chain", steps: vocalSteps),
        ChainCase(question: "vocal bus chain", steps: vocalSteps),
        ChainCase(question: "vocal chain without reverb", steps: Array(vocalSteps.dropLast())),
        ChainCase(question: "dry vocal chain", steps: Array(vocalSteps.dropLast())),
        ChainCase(question: "vocal chain without reverb or a de-esser with an 1176", steps: [cleanEQs, ["CLA-76"], tapes]),
        ChainCase(question: "aggressive vocal chain", steps: [cleanEQs, ["CLA-76"], ["Pro-DS"], ["Decapitator"], ["UADx Pure Plate Reverb"]]),
        ChainCase(question: "guitar chain", steps: [
            ["Archetype Plini X", "Tone King Imperial MKII"], ["Pro-Q 4"], ["Delay TAPE-201", "EchoBoy"], ["Rev SPRING-636"],
        ]),
        ChainCase(question: "voice over chain", steps: dialogueSteps),
        ChainCase(question: "podcast chain", steps: dialogueSteps),
        ChainCase(question: "vocal chain with an 1176", steps: [
            cleanEQs, ["CLA-76"], ["Pro-DS"], tapes, ["UADx Pure Plate Reverb"],
        ]),
    ]

    private static let loudness: Set = ["Ozone 12 Maximizer", "Pro-L 2"]
    private static let masterSteps: [Set<String>] = [["Pro-Q 4"], ["SSL G-Master Buss Compressor"], tapes, loudness]
    private static let vocalSteps: [Set<String>] = [
        cleanEQs, optos.union(["Vocal Rider"]), ["Pro-DS"], tapes, ["UADx Pure Plate Reverb"],
    ]
    private static let dialogueSteps: [Set<String>] = [
        ["RX 12 Dialogue Isolate", "RX 12 Voice De-noise"], cleanEQs, optos.union(["Vocal Rider"]), ["Pro-DS"], loudness,
    ]
    private static let recordingSteps: [Set<String>] = [
        ["UAD Neve 1073"], ["PuigTec EQP-1A"], optos.union(["CLA-76", "PuigChild 670"]), tapes,
    ]

    /// Questions about a source that name an effect, a problem or a product: never a chain.
    static let notChains = [
        "remove noise from a vocal recording", "clean up a vocal recording", "muddy vocal recording", "compressor for vocal recording",
        "vintage preamp for vocals", "Vocal Rider", "1176 on vocals", "tape recorder", "drums", "sidechain vocals", "make the mix warm",
        "make the master warm", "make the master louder", "mastering EQ", "mastering compressor", "glue the mix", "SSL mix bus", "mix",
    ]

    /// Alternatives come from code alone. `first` lists every good first answer.
    static let alternatives = [
        Case(question: "alternatives to CLA-2A", first: ["UAD Teletronix LA-2A"], excludes: ["CLA-2A"]),
        Case(question: "something like an LA-2A", first: optos),
        Case(question: "alternatives to Pro-Q 4", first: ["soothe3", "PuigTec EQP-1A", "UAD Neve 1073"], excludes: amps.union(["Pro-Q 4", "Pro-C 2"])),
        Case(question: "a vintage alternative to Pro-C 2", first: ["CLA-2A", "CLA-76", "PuigChild 670", "UAD Teletronix LA-2A", "SSL G-Master Buss Compressor"],
             excludes: ["Pro-C 2", "OTT"]),
        Case(question: "ValhallaVintageVerb alternatives", first: ["UADx Capitol Chambers", "UADx Pure Plate Reverb", "Pro-R 2", "ValhallaRoom"],
             excludes: ["ValhallaVintageVerb", "EchoBoy"]),
        Case(question: "alternatives to Pro-L 2", first: ["Ozone 12 Maximizer"], excludes: ["Pro-L 2"]),
        // Not installed there: compared by what the knowledge base says.
        Case(question: "similar to Pro-C 2", inventory: .starter, first: ["TDR Kotelnikov"]),
    ]

    // MARK: - Asking

    /// The list Ask shows when the model adds nothing: the code's ranking, plugins known for the job first.
    static func codeAnswer(_ question: String, catalog: PluginCatalog) -> [String] {
        let plan = AskEngine.plan(for: question, catalog: catalog)
        let known = AskEngine.leading([], known: plan.known, catalog: catalog)
        return AskEngine.filled(known, ranked: plan.ranked, catalog: catalog).map(\.plugin.name)
    }

    static let runs = 3

    /// Handles `--ask-eval <path>`: starts the report, which ends the process, and returns true.
    @MainActor
    static func runFromCommandLine(_ arguments: [String] = CommandLine.arguments) -> Bool {
        guard let flag = arguments.firstIndex(of: "--ask-eval") else { return false }
        guard arguments.indices.contains(flag + 1) else {
            print("Usage: PluginFinder --ask-eval <path>")
            exit(2)
        }
        let url = URL(fileURLWithPath: arguments[flag + 1])
        if case .unavailable(let reason) = AskAvailability.current {
            print(reason)
            exit(1)
        }
        Task {
            let report = await report()
            do {
                try report.markdown.write(to: url, atomically: true, encoding: .utf8)
                print("\(report.summary) Report: \(url.path)")
                exit(0)
            } catch {
                print("Could not write \(url.path): \(error.localizedDescription)")
                exit(1)
            }
        }
        dispatchMain()
    }

    /// Asks the on-device model every question `runs` times, since its answers vary.
    private static func report() async -> (summary: String, markdown: String) {
        var passed = 0
        var lines: [String] = []
        for item in cases {
            let catalog = PluginCatalog(plugins: item.inventory.plugins)
            var answers: [String] = []
            var passes = 0
            for _ in 1...runs {
                do {
                    var last: [AskSuggestion] = []
                    for try await suggestions in AppleProvider().answer(item.question, catalog: catalog) { last = suggestions }
                    let names = last.map(\.plugin.name)
                    let problems = item.problems(with: names)
                    if problems.isEmpty { passes += 1 }
                    answers.append((problems.isEmpty ? "- pass: " : "- FAIL (\(problems.joined(separator: "; "))): ") + names.joined(separator: ", "))
                } catch {
                    answers.append("- FAIL: \(AskEngine.message(for: error))")
                }
            }
            passed += passes
            let codePasses = item.problems(with: codeAnswer(item.question, catalog: catalog)).isEmpty
            lines += ["", "## \(item.question) (\(item.inventory.rawValue)): \(passes)/\(runs)" + (codePasses ? "" : ", code alone fails")]
            lines += answers
        }
        let summary = "\(passed) of \(cases.count * runs) answers pass."
        return (summary, (["# Ask evals on the on-device model", "", summary] + lines).joined(separator: "\n") + "\n")
    }
}
#endif
