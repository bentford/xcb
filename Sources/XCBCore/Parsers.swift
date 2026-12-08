import Foundation

/// Parsers for the output of xcodebuild, simctl, and devicectl.
enum Parsers {
    /// Reads `xcodebuild -showBuildSettings` output and returns the product name and
    /// BUILT_PRODUCTS_DIR for the first target whose product name ends in .app.
    /// Each target block lists BUILT_PRODUCTS_DIR before FULL_PRODUCT_NAME, so we
    /// remember the most recent dir and return on the first matching .app name.
    static func appProduct(inBuildSettings output: String) -> (name: String, directory: String)? {
        var lastDir = ""
        for line in lines(output) {
            if let dir = buildSetting("BUILT_PRODUCTS_DIR", in: line) {
                lastDir = dir
            }
            if let name = buildSetting("FULL_PRODUCT_NAME", in: line), name.hasSuffix(".app") {
                return (name, lastDir)
            }
        }
        return nil
    }

    /// Value of an indented `    KEY = value` line, or nil if the line is a different key.
    private static func buildSetting(_ key: String, in line: Substring) -> String? {
        let trimmed = line.drop(while: \.isWhitespace)
        guard trimmed.startIndex != line.startIndex, trimmed.hasPrefix(key) else { return nil }
        let afterKey = trimmed.dropFirst(key.count).drop(while: \.isWhitespace)
        guard afterKey.first == "=" else { return nil }
        return String(afterKey.dropFirst().drop(while: \.isWhitespace))
    }

    /// Scheme names from `xcodebuild -list`: the indented lines following "Schemes:".
    static func schemes(inList output: String) -> [String] {
        var schemes: [String] = []
        var inSchemes = false
        for line in lines(output) {
            if inSchemes {
                if line.isEmpty { break }
                schemes.append(String(line.drop(while: \.isWhitespace)))
            } else if line.contains("Schemes:") {
                inSchemes = true
            }
        }
        return schemes
    }

    struct Simulator: Equatable {
        let name: String
        let id: String
        let os: String
    }

    /// iOS simulators from `xcrun simctl list devices available`.
    /// Section headers look like: "-- iOS 26.2 --"
    /// Device lines look like:   "    iPhone 17 (UUID) (Booted)"
    static func simulators(inSimctl output: String) -> [Simulator] {
        var simulators: [Simulator] = []
        var currentOS: String?
        for line in lines(output) {
            if let header = line.wholeMatch(of: #/-- iOS (.+) --/#) {
                currentOS = String(header.1)
            } else if line.hasPrefix("--") {
                currentOS = nil
            } else if let os = currentOS, let device = line.prefixMatch(of: #/\s+(.+) \(([A-F0-9-]{36})\)/#) {
                simulators.append(Simulator(name: String(device.1), id: String(device.2), os: os))
            }
        }
        return simulators
    }

    /// Newest iOS version first, then by name in natural order ("iPhone 9" before "iPhone 17").
    /// Versions compare numerically, so 18.10 sorts above 18.2. Ties fall back to the ID,
    /// so list numbers stay the same from run to run.
    static func sorted(_ simulators: [Simulator]) -> [Simulator] {
        simulators.sorted { a, b in
            let order = compareVersions(a.os, b.os)
            if order != .orderedSame { return order == .orderedDescending }
            let name = a.name.localizedStandardCompare(b.name)
            if name != .orderedSame { return name == .orderedAscending }
            return a.id < b.id
        }
    }

    /// By name in natural order, then newest iOS version first, then by model and ID,
    /// so list numbers stay the same from run to run.
    static func sorted(_ devices: [Device]) -> [Device] {
        devices.sorted { a, b in
            let name = a.name.localizedStandardCompare(b.name)
            if name != .orderedSame { return name == .orderedAscending }
            let os = compareVersions(a.os, b.os)
            if os != .orderedSame { return os == .orderedDescending }
            let model = a.model.localizedStandardCompare(b.model)
            if model != .orderedSame { return model == .orderedAscending }
            return a.id < b.id
        }
    }

    /// Compares dotted version strings part by part; missing parts count as 0.
    static func compareVersions(_ a: String, _ b: String) -> ComparisonResult {
        let left = a.split(separator: ".").map { Int($0) ?? 0 }
        let right = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(left.count, right.count) {
            let l = i < left.count ? left[i] : 0
            let r = i < right.count ? right[i] : 0
            if l != r { return l < r ? .orderedAscending : .orderedDescending }
        }
        return .orderedSame
    }

    /// Whether the simulator with `id` is booted, from `xcrun simctl list devices`.
    static func simulatorIsBooted(_ id: String, inSimctl output: String) -> Bool {
        lines(output).contains { $0.contains("(\(id))") && $0.contains("(Booted)") }
    }

    struct Device: Equatable {
        let name: String
        let id: String
        let model: String
        let os: String
        /// CoreDevice identifier (UUID), which devicectl and xcodebuild also accept.
        var coreDeviceID = ""
        /// Architecture apps are built for, such as `arm64`. Empty if devicectl didn't say.
        var architecture = ""

        /// The ID to save: the UDID, or the CoreDevice identifier if devicectl gave no UDID.
        var savedID: String {
            id.or(coreDeviceID)
        }

        /// Whether `id` names this device, by UDID or CoreDevice identifier, ignoring case.
        func matches(_ id: String) -> Bool {
            [self.id, coreDeviceID].contains { !$0.isEmpty && $0.caseInsensitiveCompare(id) == .orderedSame }
        }
    }

    /// Connected physical iOS devices from `xcrun devicectl list devices --json-output`.
    static func devices(inDevicectlJSON data: Data) throws -> [Device] {
        let list = try JSONDecoder().decode(DeviceList.self, from: data)
        return list.result.devices.compactMap { entry in
            guard entry.hardwareProperties?.platform == "iOS",
                  entry.hardwareProperties?.reality != "simulated",
                  entry.connectionProperties?.transportType != nil else { return nil }
            let hardware = entry.hardwareProperties
            return Device(
                name: entry.deviceProperties?.name ?? "",
                id: hardware?.udid ?? "",
                model: hardware?.marketingName ?? hardware?.productType ?? "",
                os: entry.deviceProperties?.osVersionNumber ?? "",
                coreDeviceID: entry.identifier ?? "",
                architecture: buildArchitecture(
                    cpuType: hardware?.cpuType?.name,
                    supported: hardware?.supportedCPUTypes?.compactMap(\.name) ?? []
                )
            )
        }
    }

    /// The architecture an app is built for to run on a device. Devices report `arm64e`
    /// but also run `arm64`, which is what apps are built for, so any `arm64` variant
    /// counts as `arm64`.
    static func buildArchitecture(cpuType: String?, supported: [String]) -> String {
        let names = supported + [cpuType].compactMap { $0 }
        if names.contains(where: { $0.hasPrefix("arm64") }) { return "arm64" }
        return cpuType ?? ""
    }

    /// Architecture of each simulator by UDID, from `xcrun simctl list -j devices` and
    /// `xcrun simctl list -j runtimes`. A simulator runs as `host` (the Mac's architecture)
    /// when its runtime supports it, and otherwise as the runtime's first architecture
    /// (e.g. x86_64 under Rosetta). Simulators whose runtime isn't listed are left out.
    static func simulatorArchitectures(devicesJSON: Data, runtimesJSON: Data, host: String) -> [String: String] {
        struct Devices: Decodable {
            struct Entry: Decodable { let udid: String }
            let devices: [String: [Entry]]
        }
        struct Runtimes: Decodable {
            struct Entry: Decodable {
                let identifier: String
                let supportedArchitectures: [String]?
            }
            let runtimes: [Entry]
        }
        guard let devices = try? JSONDecoder().decode(Devices.self, from: devicesJSON),
              let runtimes = try? JSONDecoder().decode(Runtimes.self, from: runtimesJSON) else { return [:] }
        var architectureByRuntime: [String: String] = [:]
        for runtime in runtimes.runtimes {
            let supported = runtime.supportedArchitectures ?? []
            if let architecture = supported.contains(host) ? host : supported.first {
                architectureByRuntime[runtime.identifier] = architecture
            }
        }
        var result: [String: String] = [:]
        for (runtime, entries) in devices.devices {
            guard let architecture = architectureByRuntime[runtime] else { continue }
            for entry in entries {
                result[entry.udid] = architecture
            }
        }
        return result
    }

    private struct DeviceList: Decodable {
        struct Result: Decodable {
            let devices: [Entry]
        }
        struct Entry: Decodable {
            struct CPUType: Decodable {
                let name: String?
            }
            struct Hardware: Decodable {
                let platform: String?
                let cpuType: CPUType?
                let supportedCPUTypes: [CPUType]?
                let udid: String?
                let marketingName: String?
                let productType: String?
                let reality: String?
            }
            struct Properties: Decodable {
                let name: String?
                let osVersionNumber: String?
            }
            struct Connection: Decodable {
                let transportType: String?
            }
            let identifier: String?
            let hardwareProperties: Hardware?
            let deviceProperties: Properties?
            let connectionProperties: Connection?
        }
        let result: Result
    }
}
