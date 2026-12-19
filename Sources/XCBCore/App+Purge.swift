import Foundation

/// `purge`: remove the files xcb leaves in /tmp: coverage results from `test coverage`
/// and traces from `trace`.
extension App {
    func purge() throws {
        let groups = Purge.groups(for: options.purgeTarget)
        let found = groups.filter { !$0.paths.isEmpty }

        if found.isEmpty {
            echo("\(green)✓ Nothing to remove: \(groups.map(\.emptyMessage).joined(separator: ", "))\(reset)")
            return
        }

        echo(rule)
        echo("\(bold)🗑  PURGE \(groups.map(\.name).joined(separator: " and ")) from /tmp\(reset)")
        echo(rule)

        for group in found {
            echo("")
            echo("  \(bold)\(group.heading)\(reset)")
            for path in group.paths {
                let size = Shell.capture(["du", "-sh", path]).output.split(whereSeparator: \.isWhitespace).first ?? "?"
                echo("  \(yellow)→\(reset) \(basename(path))  \(cyan)(\(size))\(reset)")
            }
        }

        echo("")
        echo("  Found \(found.map { "\(bold)\($0.count)\(reset)" }.joined(separator: " and "))")
        echo("")

        if !options.force {
            echo("\(yellow)Remove all of the above? [y/N]\(reset) ", terminator: "")
            let confirm = readChoice()
            if confirm != "y" && confirm != "Y" {
                echo("\(yellow)Cancelled.\(reset)")
                return
            }
        }

        var removed: [String] = []
        for group in found {
            var count = 0
            for path in group.paths {
                do {
                    try FileManager.default.removeItem(atPath: path)
                    count += 1
                } catch {
                    echo("\(red)✗ Failed to remove: \(path)\(reset)")
                }
            }
            removed.append(Purge.counted(count, group.noun))
        }

        echo("\(green)✅ Removed \(removed.joined(separator: " and "))\(reset)")
        echo(rule)
    }
}

/// What `purge` finds to remove.
enum Purge {
    struct Group {
        /// For the title: "coverage results"
        let name: String
        /// Over the list: "Coverage results in /tmp"
        let heading: String
        /// Singular and plural, for counts: ("coverage result", "coverage results")
        let noun: (String, String)
        let emptyMessage: String
        let paths: [String]

        var count: String { Purge.counted(paths.count, noun) }
    }

    /// The groups for `target`, or both when it's nil. The directories are parameters for tests.
    static func groups(for target: PurgeTarget?, coverageDirectory: String = "/tmp",
                       traceDirectory: String = App.traceDirectory) -> [Group] {
        var groups: [Group] = []
        if target != .traces {
            groups.append(Group(name: "coverage results", heading: "Coverage results in \(coverageDirectory)",
                                noun: ("coverage result", "coverage results"),
                                emptyMessage: "no coverage results in \(coverageDirectory)",
                                paths: bundles(in: coverageDirectory, ending: ".xcresult")))
        }
        if target != .coverage {
            groups.append(Group(name: "traces", heading: "Traces in \(traceDirectory)",
                                noun: ("trace", "traces"),
                                emptyMessage: "no traces in \(traceDirectory)",
                                paths: bundles(in: traceDirectory, ending: ".trace")))
        }
        return groups
    }

    /// Bundles (directories) directly inside `directory` whose names end with `suffix`, sorted.
    static func bundles(in directory: String, ending suffix: String) -> [String] {
        let entries = (try? FileManager.default.contentsOfDirectory(atPath: directory)) ?? []
        return entries
            .filter { $0.hasSuffix(suffix) }
            .map { "\(directory)/\($0)" }
            .filter(isDirectory)
            .sorted()
    }

    /// `1 trace`, `3 traces`.
    static func counted(_ count: Int, _ noun: (String, String)) -> String {
        "\(count) \(count == 1 ? noun.0 : noun.1)"
    }
}
