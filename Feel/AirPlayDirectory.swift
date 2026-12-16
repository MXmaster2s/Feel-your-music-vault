import Foundation
import Network
import Observation

/// The AirPlay devices on the local network, from their Bonjour adverts (`_airplay._tcp`):
/// each one's name and model. iOS names an AirPlay output only "AirPlay"; this tells Feel
/// which device it is (an Apple TV, a HomePod mini…), so the last card can name it.
@MainActor
@Observable
final class AirPlayDirectory {
    static let shared = AirPlayDirectory()

    struct Device: Equatable {
        let name: String
        let model: String
        /// Identifiers from the advert (device ID, pairing IDs, group ID), lowercased.
        let ids: [String]
        /// Something is playing to it right now: the advert's status flags say so (bit 0x20000,
        /// "receiver session is active").
        var receiving = false
    }

    private(set) var devices: [Device] = []
    /// An Apple TV is on this Wi-Fi (whether or not Feel TV is on it).
    var appleTVNearby: Bool { devices.contains { $0.model.lowercased().hasPrefix("appletv") } }
    /// When each device began receiving, by name: tells which one this iPhone just started.
    @ObservationIgnored private var receivingSince: [String: Date] = [:]
    @ObservationIgnored var onChange: (() -> Void)?
    @ObservationIgnored private var browser: NWBrowser?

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
                let flagText = (txt["flags"] ?? txt["sf"] ?? "").lowercased().replacingOccurrences(of: "0x", with: "")
                let flags = UInt64(flagText, radix: 16) ?? 0
                return Device(name: name, model: txt["model"] ?? "", ids: ids, receiving: flags & 0x20000 != 0)
            }
            MainActor.assumeIsolated {
                guard list != self.devices else { return }
                let now = Date()
                for d in list where d.receiving && self.receivingSince[d.name] == nil { self.receivingSince[d.name] = now }
                for name in self.receivingSince.keys where !list.contains(where: { $0.name == name && $0.receiving }) {
                    self.receivingSince[name] = nil
                }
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

    /// The device this iPhone's AirPlay sound is on. iOS names the output only "AirPlay", with
    /// an identifier no advert carries, so when the name and identifiers do not settle it: the
    /// only device that is receiving, or of several the one that began nearest to `since`
    /// (when the iPhone's sound moved to AirPlay).
    func playing(portName: String, uid: String, since: Date?) -> Device? {
        if let d = device(portName: portName, uid: uid) { return d }
        let live = devices.filter(\.receiving)
        if live.count == 1 { return live[0] }
        guard let since, live.count > 1 else { return nil }
        func gap(_ d: Device) -> TimeInterval { abs((receivingSince[d.name] ?? .distantPast).timeIntervalSince(since)) }
        guard let best = live.min(by: { gap($0) < gap($1) }), gap(best) < 20 else { return nil }
        return best
    }

    /// The symbol for a device, from its model (falling back to its name).
    static func symbol(model: String, name: String) -> String {
        let m = model.lowercased(), n = name.lowercased()
        if m.hasPrefix("appletv") { return "appletv.fill" }
        if m.hasPrefix("audioaccessory5") { return "homepod.mini.fill" }
        if m.hasPrefix("audioaccessory") { return "homepod.fill" }
        if m.hasPrefix("macbook") { return "laptopcomputer" }
        if m.hasPrefix("macmini") { return "macmini.fill" }
        // Mac Studio (Mac13,1 and 13,2; Mac14,13 and 14,14; Mac15,14; Mac16,9).
        if ["mac13,1", "mac13,2", "mac14,13", "mac14,14", "mac15,14", "mac16,9"].contains(m) { return "macstudio.fill" }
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
