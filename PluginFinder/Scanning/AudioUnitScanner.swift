import AVFoundation
import AudioToolbox

/// Lists registered Audio Units (v2 and v3) through the system registry.
nonisolated struct AudioUnitScanner: Sendable {
    func scan() -> [DiscoveredPlugin] {
        // An all-zero description is a wildcard that matches every component.
        let components = AVAudioUnitComponentManager.shared()
            .components(matching: AudioComponentDescription())
        return components.compactMap { component in
            guard let kind = Self.kind(for: component.audioComponentDescription.componentType) else {
                return nil
            }
            return DiscoveredPlugin(
                name: component.name,
                vendor: component.manufacturerName.nilIfBlank,
                vendorIsReliable: true,
                version: component.versionString.nilIfBlank,
                format: .au,
                url: Self.bundleURL(of: component),
                tags: component.allTagNames,
                kind: kind,
                hostName: "\(component.manufacturerName): \(component.name)",
                audioUnit: Self.codes(component.audioComponentDescription)
            )
        }
    }

    /// "aumf,FQ4p,FabF". The codes are four bytes each, usually ASCII but sometimes with spaces.
    static func codes(_ description: AudioComponentDescription) -> String {
        [description.componentType, description.componentSubType, description.componentManufacturer]
            .map { code in
                String(String.UnicodeScalarView([24, 16, 8, 0].map { Unicode.Scalar(UInt8(truncatingIfNeeded: code >> $0)) }))
            }
            .joined(separator: ",")
    }

    /// Bundle location for AUv2 components (nil for AUv3 app extensions).
    /// `componentURL` is deprecated without a replacement; KVC avoids the warning.
    static func bundleURL(of component: AVAudioUnitComponent) -> URL? {
        component.value(forKey: "componentURL") as? URL
    }

    /// Maps AU component types to kinds; returns nil for system plumbing
    /// (output, mixer, panner, format converter) that users never insert.
    static func kind(for type: OSType) -> PluginKind? {
        switch type {
        case kAudioUnitType_Effect, kAudioUnitType_MusicEffect, kAudioUnitType_OfflineEffect:
            .effect
        case kAudioUnitType_MusicDevice:
            .instrument
        case kAudioUnitType_MIDIProcessor:
            .midiEffect
        case kAudioUnitType_Generator:
            .other
        default:
            nil
        }
    }
}
