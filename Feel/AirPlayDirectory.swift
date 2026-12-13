import Foundation
import Network

/// The AirPlay devices on the local network, from their Bonjour adverts (`_airplay._tcp`):
/// each one's name and model. iOS names an AirPlay output only "AirPlay"; this tells Feel
/// which device it is (an Apple TV, a HomePod mini…), so the last card can name it.
@MainActor
final class AirPlayDirectory {
    static let shared = AirPlayDirectory()

    struct Device: Equatable {
        let name: String
        let model: String
        /// Identifiers from the advert (device ID, pairing IDs, group ID), lowercased.
        let ids: [String]
    }

    private(set) var devices: [Device] = []
    var onChange: (() -> Void)?
    private var browser: NWBrowser?

    /// Starts looking (iOS asks once for local network access).
    func start() {
        guard browser == nil else { return }
        let b = NWBrowser(for: .bonjourWithTXTRecord(type: "_airplay._tcp", domain: nil), using: .tcp)
        b.browseResultsChangedHandler = { results, _ in
            let list: [Device] = results.compactMap { r in
                guard case let .service(name, _, _, _) = r.endpoint else { return nil }
                var txt: [String: String] = [:]
                if case let .bonjour(record) = r.metadata { txt = record.dictionary }
                let ids = ["deviceid", "pi", "psi", "gid"].compactMap { txt[$0]?.lowercased() }.filter { !$0.isEmpty }
                return Device(name: name, model: txt["model"] ?? "", ids: ids)
            }
            MainActor.assumeIsolated {
                guard list != self.devices else { return }
                self.devices = list
                self.onChange?()
            }
        }
        b.start(queue: .main)
        browser = b
    }

    /// The advertised device for one of iOS's AirPlay outputs: by name, else by identifier.
    func device(portName: String, uid: String) -> Device? {
        if let d = devices.first(where: { $0.name == portName }) { return d }
        let u = uid.lowercased()
        return devices.first { d in d.ids.contains { u.contains($0) || $0.contains(u) } }
    }

    /// The symbol for a device, from its model (falling back to its name).
    static func symbol(model: String, name: String) -> String {
        let m = model.lowercased(), n = name.lowercased()
        if m.hasPrefix("appletv") { return "appletv.fill" }
        if m.hasPrefix("audioaccessory5") { return "homepod.mini.fill" }
        if m.hasPrefix("audioaccessory") { return "homepod.fill" }
        if m.hasPrefix("macbook") { return "laptopcomputer" }
        if m.hasPrefix("mac") || m.hasPrefix("imac") { return "desktopcomputer" }
        if n.contains("homepod mini") { return "homepod.mini.fill" }
        if n.contains("homepod") { return "homepod.fill" }
        if n.contains("apple tv") { return "appletv.fill" }
        // TVs with AirPlay built in (Samsung, LG, Hisense…) advertise their own model numbers.
        if n.contains("tv") || n.contains("television") { return "tv.fill" }
        if !m.isEmpty { return "hifispeaker.fill" }
        return "airplayaudio"
    }
}
