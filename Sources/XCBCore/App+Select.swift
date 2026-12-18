import Foundation

/// `select` and `setup`: pick defaults interactively and save them to `.xcbrc`.
extension App {
    func select(_ target: SelectTarget) throws {
        switch target {
        case .workspace: try selectWorkspace()
        case .scheme: try selectScheme()
        case .destination: try selectDestination()
        case .simulator: try selectSimulator()
        case .device: try selectDevice()
        case .subsystem: try selectSubsystem()
        }
    }

    /// Prompt for a 1-based choice; returns a 0-based index.
    private func pick(_ prompt: String, count: Int) throws -> Int {
        echo("\(cyan)\(prompt) [1-\(count)]:\(reset) ", terminator: "")
        guard let choice = readChoice(), choice.allSatisfy(\.isNumber), let number = Int(choice), (1...count).contains(number) else {
            echo("\(red)Invalid selection\(reset)")
            throw ExitCode(1)
        }
        return number - 1
    }

    /// Pick by number or by typing part of a label. In a terminal the list filters as you
    /// type; otherwise (piped input, tests) each line either picks or narrows the list.
    /// Returns a 0-based index into `labels`.
    private func pickFiltered(_ prompt: String, labels: [String], current: Int?, noun: String) throws -> Int {
        if InteractivePicker.isAvailable {
            echo("")
            do {
                guard let picked = try InteractivePicker(prompt: prompt, labels: labels, current: current).run() else {
                    echo("\(yellow)No \(noun) selected\(reset)")
                    throw ExitCode(1)
                }
                return picked
            } catch is InteractivePicker.TerminalUnavailable {
                // Fall through to line input
            }
        }

        func list(_ indices: [Int], title: String) {
            listChoices(indices, labels: labels, current: [current].compactMap { $0 }, title: title)
        }

        list(Array(labels.indices), title: "Available \(noun)s:")
        while true {
            echo("\(cyan)\(prompt) [1-\(labels.count) or name]:\(reset) ", terminator: "")
            guard let entered = readChoice() else {
                echo("")
                echo("\(red)Invalid selection\(reset)")
                throw ExitCode(1)
            }
            // A blank line shows the list again rather than picking, even with one item
            if entered.isEmpty {
                list(Array(labels.indices), title: "Available \(noun)s:")
                continue
            }
            switch PickerMatch.resolve(entered, in: labels) {
            case .picked(let index):
                return index
            case .ambiguous(let indices):
                list(indices, title: "\(noun.capitalized)s matching '\(entered)':")
                if let number = PickerMatch.number(entered, count: labels.count) {
                    echo("\(yellow)'\(entered)' is row \(number + 1) and also part of a name. Pick a number above, or type #\(number + 1) for row \(number + 1).\(reset)")
                }
            case .noMatch:
                echo("\(yellow)No \(noun) matches '\(entered)'\(reset)")
            }
        }
    }

    /// Line-mode list of `labels` at `indices`, numbered from 1, with `current` marked.
    private func listChoices(_ indices: [Int], labels: [String], current: [Int], title: String) {
        echo("")
        echo("\(bold)\(title)\(reset)")
        for index in indices {
            if current.contains(index) {
                echo("  \(green)\(index + 1)) \(labels[index]) (current)\(reset)")
            } else {
                echo("  \(index + 1)) \(labels[index])")
            }
        }
        echo("")
    }

    /// Pick several, like `pickFiltered`. In a terminal, Tab marks items and Enter picks
    /// them; otherwise each line is a comma-separated list of numbers or names, each of
    /// which must pick one item. `current` items start marked.
    /// Returns 0-based indices into `labels`, in list order.
    private func pickFilteredMultiple(_ prompt: String, labels: [String], current: [Int], noun: String) throws -> [Int] {
        if InteractivePicker.isAvailable {
            echo("")
            do {
                let picker = InteractivePicker(prompt: prompt, labels: labels, current: nil, marked: Set(current))
                guard let picked = try picker.runMultiple() else {
                    echo("\(yellow)No \(noun)s selected\(reset)")
                    throw ExitCode(1)
                }
                return picked
            } catch is InteractivePicker.TerminalUnavailable {
                // Fall through to line input
            }
        }

        let all = Array(labels.indices)
        listChoices(all, labels: labels, current: current, title: "Available \(noun)s:")
        while true {
            echo("\(cyan)\(prompt) [numbers or names, comma-separated]:\(reset) ", terminator: "")
            guard let entered = readChoice() else {
                echo("")
                echo("\(red)Invalid selection\(reset)")
                throw ExitCode(1)
            }
            let entries = entered.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            if entries.isEmpty {
                listChoices(all, labels: labels, current: current, title: "Available \(noun)s:")
                continue
            }
            var picked: Set<Int> = []
            var resolved = true
            for entry in entries {
                switch PickerMatch.resolve(entry, in: labels) {
                case .picked(let index):
                    picked.insert(index)
                case .ambiguous(let indices):
                    resolved = false
                    listChoices(indices, labels: labels, current: current, title: "\(noun.capitalized)s matching '\(entry)':")
                    if let number = PickerMatch.number(entry, count: labels.count) {
                        echo("\(yellow)'\(entry)' is row \(number + 1) and also part of a name. Type #\(number + 1) for row \(number + 1).\(reset)")
                    }
                case .noMatch:
                    resolved = false
                    echo("\(yellow)No \(noun) matches '\(entry)'\(reset)")
                }
            }
            if resolved {
                return picked.sorted()
            }
            echo("\(yellow)Enter the whole list again\(reset)")
        }
    }

    /// The selected item to build for: the current primary if it's still picked, else the first.
    private func primaryIndex(_ picked: [Int], current: Int?) -> Int {
        current.flatMap { picked.contains($0) ? $0 : nil } ?? picked[0]
    }

    private func save(_ key: String, _ value: String) throws {
        try config.set(key, value)
    }

    func selectWorkspace() throws {
        let entries = (try? FileManager.default.contentsOfDirectory(atPath: ".")) ?? []
        let workspaces = entries.filter { $0.hasSuffix(".xcworkspace") && isDirectory($0) }.sorted()

        if workspaces.isEmpty {
            echo("\(red)Error: No .xcworkspace found in current directory\(reset)")
            throw ExitCode(1)
        }

        echo("")
        echo("\(bold)Available workspaces:\(reset)")
        for (index, workspace) in workspaces.enumerated() {
            if workspace == options.workspace {
                echo("  \(green)\(index + 1)) \(workspace) (current)\(reset)")
            } else {
                echo("  \(index + 1)) \(workspace)")
            }
        }
        echo("")

        let selected = workspaces[try pick("Pick a workspace", count: workspaces.count)]
        try save("WORKSPACE", selected)
        options.workspace = selected
        echo("\(green)Default workspace set to: \(bold)\(selected)\(reset)")
    }

    func selectScheme() throws {
        if options.workspace.isEmpty {
            echo("\(red)Error: Workspace is not set\(reset)")
            echo("\(yellow)Tip: Run 'xcb select workspace' first\(reset)")
            throw ExitCode(1)
        }
        echo("\(blue)Fetching schemes from \(options.workspace) (resolving packages)...\(reset)")
        let listOutput = Shell.capture(["xcodebuild", "-workspace", options.workspace, "-list"]).output
        var schemes = Parsers.schemes(inList: listOutput)

        if !options.filter.isEmpty {
            schemes = schemes.filter { $0.localizedCaseInsensitiveContains(options.filter) }
            if schemes.isEmpty {
                echo("\(red)Error: No schemes matching '\(options.filter)' found in \(options.workspace)\(reset)")
                throw ExitCode(1)
            }
            echo("\(cyan)Filtered by:\(reset) \(options.filter)")
        } else if schemes.isEmpty {
            echo("\(red)Error: No schemes found in \(options.workspace)\(reset)")
            throw ExitCode(1)
        }

        echo("")
        echo("\(bold)Available schemes:\(reset)")
        for (index, scheme) in schemes.enumerated() {
            if scheme == options.scheme {
                echo("  \(green)\(index + 1)) \(scheme) (current)\(reset)")
            } else {
                echo("  \(index + 1)) \(scheme)")
            }
        }
        echo("")

        let selected = schemes[try pick("Pick a scheme", count: schemes.count)]
        try save("SCHEME", selected)
        options.scheme = selected
        echo("\(green)Default scheme set to: \(bold)\(selected)\(reset)")
    }

    func selectDestination() throws {
        echo("")
        echo("\(bold)Select build destination:\(reset)")
        let current = " \(green)(current)\(reset)"
        echo("  1) Simulator\(options.destinationType == "simulator" ? current : "")")
        echo("  2) Device\(options.destinationType == "device" ? current : "")")
        echo("")

        // The chained picker saves DESTINATION_TYPE along with its pick, so cancelling it
        // leaves the previous destination in place
        if try pick("Pick a destination", count: 2) == 0 {
            try selectSimulator()
        } else {
            try selectDevice()
        }
    }

    func selectDevice() throws {
        echo("\(blue)Fetching available devices...\(reset)")
        guard let devices = connectedDevices() else {
            echo("\(red)Error: Could not list devices with 'xcrun devicectl'\(reset)")
            echo("\(yellow)Tip: devicectl needs Xcode 15 or later; check 'xcode-select -p'\(reset)")
            throw ExitCode(1)
        }

        if devices.isEmpty {
            echo("\(red)Error: No connected iOS devices found\(reset)")
            echo("\(yellow)Tip: Connect a device via USB and enable Developer Mode\(reset)")
            throw ExitCode(1)
        }

        let sorted = Parsers.sorted(devices)
        let labels = PickerMatch.distinct(sorted.map { "\($0.name) — \($0.model) (iOS \($0.os))" }, ids: sorted.map(\.id))
        let current = sorted.firstIndex { $0.matches(options.deviceID) }
        guard options.multiple else {
            let selected = sorted[try pickFiltered("Pick a device", labels: labels, current: current, noun: "device")]
            try saveDevices(primary: selected, extras: [])
            echo("\(green)Default device set to: \(bold)\(selected.name)\(reset) \(green)(\(selected.model), iOS \(selected.os))\(reset)")
            return
        }

        let selectedIDs = [options.deviceID] + options.extraDeviceIDs
        let marked = sorted.indices.filter { index in selectedIDs.contains { sorted[index].matches($0) } }
        let picked = try pickFilteredMultiple("Pick devices", labels: labels, current: marked, noun: "device")
        try requireSameArchitecture(picked.map { (labels[$0], sorted[$0].architecture) }, noun: "device")
        let primary = primaryIndex(picked, current: current)
        try saveDevices(primary: sorted[primary], extras: picked.filter { $0 != primary }.map { sorted[$0] })
        showSelected(picked, primary: primary, labels: labels, noun: "devices")
    }

    private func saveDevices(primary: Parsers.Device, extras: [Parsers.Device]) throws {
        try save("DESTINATION_TYPE", "device")
        try save("DEVICE_ID", primary.savedID)
        try save("DEVICE_NAME", primary.name)
        try save("DEVICE_IDS", extras.map(\.savedID).joined(separator: ","))
        options.destinationType = "device"
        options.deviceID = primary.savedID
        options.deviceName = primary.name
        options.extraDeviceIDs = extras.map(\.savedID)
    }

    /// Confirms a multi-select, marking the one xcb builds for.
    private func showSelected(_ picked: [Int], primary: Int, labels: [String], noun: String) {
        echo("\(green)Default \(noun) set to:\(reset)")
        for index in [primary] + picked.filter({ $0 != primary }) {
            let note = index == primary ? " \(green)(builds for this one)\(reset)" : ""
            echo("  \(bold)\(labels[index])\(reset)\(note)")
        }
    }

    /// Free-text prompt: an os_log subsystem can't be listed, so there's nothing to pick from.
    /// Leaving it blank removes the saved value, so `log` follows the current scheme's bundle ID.
    func selectSubsystem() throws {
        echo("")
        echo("\(bold)Log subsystem\(reset) (current: \(options.subsystem.or("app's bundle ID")))")
        echo("Leave blank to use the app's bundle ID.")
        echo("\(cyan)Subsystem:\(reset) ", terminator: "")
        // EOF (Ctrl+D, non-interactive stdin) is not a blank answer: leave the saved value alone
        guard let entered = readChoice() else {
            echo("")
            echo("\(red)No subsystem entered\(reset)")
            throw ExitCode(1)
        }
        try save("LOG_SUBSYSTEM", entered)
        options.subsystem = entered
        if entered.isEmpty {
            echo("\(green)Default subsystem set to: \(bold)app's bundle ID\(reset)")
        } else {
            echo("\(green)Default subsystem set to: \(bold)\(entered)\(reset)")
        }
    }

    func selectSimulator() throws {
        echo("\(blue)Fetching available simulators...\(reset)")
        let simctlOutput = Shell.capture(["xcrun", "simctl", "list", "devices", "available"]).output
        let simulators = Parsers.sorted(Parsers.simulators(inSimctl: simctlOutput))

        if simulators.isEmpty {
            echo("\(red)Error: No simulators found\(reset)")
            throw ExitCode(1)
        }

        let labels = PickerMatch.distinct(simulators.map { "\($0.name) (iOS \($0.os))" }, ids: simulators.map(\.id))
        let current = simulators.firstIndex { $0.id == options.simulatorID }
        guard options.multiple else {
            let selected = simulators[try pickFiltered("Pick a simulator", labels: labels, current: current, noun: "simulator")]
            try saveSimulators(primary: selected, extras: [])
            echo("\(green)Default simulator set to: \(bold)\(selected.name)\(reset) \(green)(iOS \(selected.os))\(reset)")
            return
        }

        let selectedIDs = [options.simulatorID] + options.extraSimulatorIDs
        let marked = simulators.indices.filter { selectedIDs.contains(simulators[$0].id) }
        let picked = try pickFilteredMultiple("Pick simulators", labels: labels, current: marked, noun: "simulator")
        let architectures = simulatorArchitectures()
        try requireSameArchitecture(picked.map { (labels[$0], architectures[simulators[$0].id] ?? "") }, noun: "simulator")
        let primary = primaryIndex(picked, current: current)
        try saveSimulators(primary: simulators[primary], extras: picked.filter { $0 != primary }.map { simulators[$0] })
        showSelected(picked, primary: primary, labels: labels, noun: "simulators")
    }

    private func saveSimulators(primary: Parsers.Simulator, extras: [Parsers.Simulator]) throws {
        try save("DESTINATION_TYPE", "simulator")
        try save("SIMULATOR_NAME", primary.name)
        try save("SIMULATOR_ID", primary.id)
        try save("SIMULATOR_OS", primary.os)
        try save("SIMULATOR_IDS", extras.map(\.id).joined(separator: ","))
        // Remove legacy keys
        try save("IPHONE_NAME", "")
        try save("OS_VERSION", "")
        options.destinationType = "simulator"
        options.simulatorName = primary.name
        options.simulatorID = primary.id
        options.simulatorOS = primary.os
        options.extraSimulatorIDs = extras.map(\.id)
    }
}
