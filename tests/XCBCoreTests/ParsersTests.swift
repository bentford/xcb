import Foundation
import Testing
@testable import XCBCore

@Suite struct SimctlParsingTests {
    typealias Simulator = Parsers.Simulator

    @Test func parsesStandardDeviceLine() {
        let result = Parsers.simulators(inSimctl: """
            -- iOS 18.0 --
                iPhone 16 (AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE) (Shutdown)
            """)
        #expect(result == [Simulator(name: "iPhone 16", id: "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE", os: "18.0")])
    }

    @Test func parsesBootedSimulator() {
        let result = Parsers.simulators(inSimctl: """
            -- iOS 18.0 --
                iPhone 16 Pro Max (AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE) (Booted)
            """)
        #expect(result == [Simulator(name: "iPhone 16 Pro Max", id: "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE", os: "18.0")])
    }

    @Test func detectsBootedSimulatorByID() {
        let output = """
            -- iOS 18.0 --
                iPhone 16 (AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE) (Shutdown)
                iPhone 16 Pro (FFFFFFFF-1111-2222-3333-444444444444) (Booted)
            """
        #expect(Parsers.simulatorIsBooted("FFFFFFFF-1111-2222-3333-444444444444", inSimctl: output))
        #expect(!Parsers.simulatorIsBooted("AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE", inSimctl: output))
        #expect(!Parsers.simulatorIsBooted("00000000-0000-0000-0000-000000000000", inSimctl: output))
    }

    @Test func parsesMultipleDevicesAcrossOSVersions() {
        let result = Parsers.simulators(inSimctl: """
            -- iOS 17.5 --
                iPhone 15 (11111111-2222-3333-4444-555555555555) (Shutdown)
            -- iOS 18.0 --
                iPhone 16 (AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE) (Shutdown)
                iPhone 16 Pro (FFFFFFFF-1111-2222-3333-444444444444) (Booted)
            """)
        #expect(result == [
            Simulator(name: "iPhone 15", id: "11111111-2222-3333-4444-555555555555", os: "17.5"),
            Simulator(name: "iPhone 16", id: "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE", os: "18.0"),
            Simulator(name: "iPhone 16 Pro", id: "FFFFFFFF-1111-2222-3333-444444444444", os: "18.0"),
        ])
    }

    @Test func parsesParenthesesInName() {
        let result = Parsers.simulators(inSimctl: """
            -- iOS 18.0 --
                iPad Pro (13-inch) (M4) (AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE) (Shutdown)
            """)
        #expect(result == [Simulator(name: "iPad Pro (13-inch) (M4)", id: "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE", os: "18.0")])
    }

    @Test func skipsNonIOSSections() {
        let result = Parsers.simulators(inSimctl: """
            == Devices ==
            -- iOS 18.0 --
                iPhone 16 (AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE) (Shutdown)
            -- tvOS 18.0 --
                Apple TV (FFFFFFFF-1111-2222-3333-444444444444) (Shutdown)
            """)
        #expect(result.map(\.name) == ["iPhone 16"])
    }

    @Test func handlesNoDevices() {
        #expect(Parsers.simulators(inSimctl: "== Devices ==\n").isEmpty)
    }
}

@Suite struct SimulatorSortingTests {
    typealias Simulator = Parsers.Simulator

    private func sim(_ name: String, _ os: String) -> Simulator {
        Simulator(name: name, id: "\(name)-\(os)", os: os)
    }

    @Test func sortsNewestOSFirstThenByName() {
        let sorted = Parsers.sorted([
            sim("iPhone 16", "18.0"),
            sim("iPhone 17 Pro", "26.2"),
            sim("iPad Air", "26.2"),
            sim("iPhone 15", "17.5"),
            sim("iPhone 17", "26.2"),
        ])
        #expect(sorted.map { "\($0.name) \($0.os)" } == [
            "iPad Air 26.2",
            "iPhone 17 26.2",
            "iPhone 17 Pro 26.2",
            "iPhone 16 18.0",
            "iPhone 15 17.5",
        ])
    }

    @Test func comparesVersionsNumerically() {
        let sorted = Parsers.sorted([sim("A", "18.2"), sim("B", "18.10"), sim("C", "9.3"), sim("D", "18")])
        #expect(sorted.map(\.os) == ["18.10", "18.2", "18", "9.3"])
    }

    @Test func sortsNamesInNaturalOrder() {
        let sorted = Parsers.sorted([sim("iPhone 17", "26.0"), sim("iPhone 9", "26.0"), sim("iphone 10", "26.0")])
        #expect(sorted.map(\.name) == ["iPhone 9", "iphone 10", "iPhone 17"])
    }

    @Test func breaksSimulatorTiesByID() {
        let a = Parsers.Simulator(name: "iPhone 17", id: "AAAA", os: "26.2")
        let b = Parsers.Simulator(name: "iPhone 17", id: "BBBB", os: "26.2")
        #expect(Parsers.sorted([b, a]) == [a, b])
        #expect(Parsers.sorted([a, b]) == [a, b])
    }

    @Test func versionComparison() {
        #expect(Parsers.compareVersions("18.0", "18") == .orderedSame)
        #expect(Parsers.compareVersions("18.10", "18.2") == .orderedDescending)
        #expect(Parsers.compareVersions("17.5", "18.0") == .orderedAscending)
    }
}

@Suite struct BuildSettingsParsingTests {
    @Test func picksAppWhenFrameworkTargetAppearsFirst() throws {
        let app = try #require(Parsers.appProduct(inBuildSettings: """
            Build settings for action build and target "MyKit":
                BUILT_PRODUCTS_DIR = /WRONG/framework/dir
                FULL_PRODUCT_NAME = MyKit.framework

            Build settings for action build and target "MyApp":
                BUILT_PRODUCTS_DIR = /Users/me/Build Products/Debug-iphonesimulator
                FULL_PRODUCT_NAME = MyApp.app
                PRODUCT_BUNDLE_IDENTIFIER = com.example.MyApp
            """))
        #expect(app.name == "MyApp.app")
        #expect(app.directory == "/Users/me/Build Products/Debug-iphonesimulator")
    }

    @Test func ignoresSimilarlyNamedSettings() throws {
        let app = try #require(Parsers.appProduct(inBuildSettings: """
                BUILT_PRODUCTS_DIR = /right
                BUILT_PRODUCTS_DIR_SUFFIX = /wrong
                FULL_PRODUCT_NAME = MyApp.app
            """))
        #expect(app.directory == "/right")
    }

    @Test func returnsNilWithoutAppTarget() {
        #expect(Parsers.appProduct(inBuildSettings: """
                BUILT_PRODUCTS_DIR = /tmp/Build
                FULL_PRODUCT_NAME = MyKitTests.xctest
            """) == nil)
    }
}

@Suite struct SchemeListParsingTests {
    @Test func parsesSchemesSection() {
        let output = """
            Information about workspace "MyApp":
                Schemes:
                    MyApp
                    MyKit
                    My App Tests

            Some other section:
                Unrelated
            """
        #expect(Parsers.schemes(inList: output) == ["MyApp", "MyKit", "My App Tests"])
    }

    @Test func returnsEmptyWithoutSchemes() {
        #expect(Parsers.schemes(inList: "xcodebuild: error: no workspace\n").isEmpty)
    }
}

@Suite struct DevicectlParsingTests {
    @Test func returnsOnlyConnectedPhysicalIOSDevices() throws {
        let json = """
            {"result": {"devices": [
              {"identifier": "CORE-1",
               "hardwareProperties": {"platform": "iOS", "udid": "UDID-1", "marketingName": "iPhone 16 Pro", "productType": "iPhone17,1"},
               "deviceProperties": {"name": "Ben's iPhone", "osVersionNumber": "26.0"},
               "connectionProperties": {"transportType": "wired"}},
              {"hardwareProperties": {"platform": "iOS", "udid": "UDID-2", "productType": "iPad16,3"},
               "deviceProperties": {"name": "Old iPad", "osVersionNumber": "18.1"},
               "connectionProperties": {"transportType": "localNetwork"}},
              {"hardwareProperties": {"platform": "iOS", "udid": "UDID-3"},
               "deviceProperties": {"name": "Disconnected"},
               "connectionProperties": {}},
              {"hardwareProperties": {"platform": "watchOS", "udid": "UDID-4"},
               "deviceProperties": {"name": "Watch"},
               "connectionProperties": {"transportType": "wired"}},
              {"hardwareProperties": {"platform": "iOS", "udid": "UDID-5", "reality": "simulated"},
               "deviceProperties": {"name": "iPhone 18 Pro"},
               "connectionProperties": {"transportType": "localNetwork"}}
            ]}}
            """
        let devices = try Parsers.devices(inDevicectlJSON: Data(json.utf8))
        #expect(devices == [
            Parsers.Device(name: "Ben's iPhone", id: "UDID-1", model: "iPhone 16 Pro", os: "26.0", coreDeviceID: "CORE-1"),
            Parsers.Device(name: "Old iPad", id: "UDID-2", model: "iPad16,3", os: "18.1"),
        ])
    }

    @Test func sortsDevicesByNameThenNewestOS() {
        func device(_ name: String, _ os: String) -> Parsers.Device {
            Parsers.Device(name: name, id: "\(name)-\(os)", model: "", os: os)
        }
        let sorted = Parsers.sorted([
            device("Test iPhone 10", "18.1"),
            device("iPad", "17.5"),
            device("Test iPhone 9", "26.0"),
            device("iPad", "26.0"),
        ])
        #expect(sorted.map { "\($0.name) \($0.os)" } == [
            "iPad 26.0",
            "iPad 17.5",
            "Test iPhone 9 26.0",
            "Test iPhone 10 18.1",
        ])
    }

    @Test func breaksDeviceTiesByModelThenID() {
        let a = Parsers.Device(name: "QA", id: "B", model: "iPhone 15", os: "26.1")
        let b = Parsers.Device(name: "QA", id: "A", model: "iPhone 16", os: "26.1")
        let c = Parsers.Device(name: "QA", id: "C", model: "iPhone 16", os: "26.1")
        #expect(Parsers.sorted([c, b, a]) == [a, b, c])
        #expect(Parsers.sorted([a, c, b]) == [a, b, c])
    }

    @Test func readsTheBuildArchitecture() throws {
        let json = """
            {"result": {"devices": [
              {"hardwareProperties": {"platform": "iOS", "udid": "UDID-1",
                 "cpuType": {"name": "arm64e"}, "supportedCPUTypes": [{"name": "arm64e"}, {"name": "arm64"}]},
               "deviceProperties": {"name": "New"}, "connectionProperties": {"transportType": "wired"}},
              {"hardwareProperties": {"platform": "iOS", "udid": "UDID-2"},
               "deviceProperties": {"name": "Unknown"}, "connectionProperties": {"transportType": "wired"}}
            ]}}
            """
        let devices = try Parsers.devices(inDevicectlJSON: Data(json.utf8))
        #expect(devices.map(\.architecture) == ["arm64", ""])
    }

    @Test func countsArm64VariantsAsArm64() {
        #expect(Parsers.buildArchitecture(cpuType: "arm64e", supported: []) == "arm64")
        #expect(Parsers.buildArchitecture(cpuType: "arm64", supported: ["arm64"]) == "arm64")
        #expect(Parsers.buildArchitecture(cpuType: "armv7", supported: ["armv7"]) == "armv7")
        #expect(Parsers.buildArchitecture(cpuType: nil, supported: []) == "")
    }

    @Test func savesTheUDIDOrElseTheCoreDeviceID() {
        #expect(Parsers.Device(name: "", id: "UDID", model: "", os: "", coreDeviceID: "CORE").savedID == "UDID")
        #expect(Parsers.Device(name: "", id: "", model: "", os: "", coreDeviceID: "CORE").savedID == "CORE")
    }

    @Test func matchesByUDIDOrCoreDeviceIDIgnoringCase() {
        let device = Parsers.Device(name: "iPhone", id: "00008140-ABC", model: "", os: "", coreDeviceID: "C49DC271-D63D")
        #expect(device.matches("00008140-abc"))
        #expect(device.matches("c49dc271-d63d"))
        #expect(!device.matches("OTHER"))
        #expect(!Parsers.Device(name: "", id: "", model: "", os: "").matches(""))
    }
}

@Suite struct SimulatorArchitectureTests {
    let devices = """
        {"devices": {
          "com.apple.CoreSimulator.SimRuntime.iOS-27-2": [{"udid": "NEW-1", "name": "iPhone 18 Pro"}],
          "com.apple.CoreSimulator.SimRuntime.iOS-13-7": [{"udid": "OLD-1", "name": "iPhone 8"}],
          "com.apple.CoreSimulator.SimRuntime.iOS-18-4": [{"udid": "GONE-1", "name": "iPhone 16"}]
        }}
        """
    let runtimes = """
        {"runtimes": [
          {"identifier": "com.apple.CoreSimulator.SimRuntime.iOS-27-2", "supportedArchitectures": ["arm64"]},
          {"identifier": "com.apple.CoreSimulator.SimRuntime.iOS-13-7", "supportedArchitectures": ["x86_64"]}
        ]}
        """

    @Test func usesTheHostArchitectureWhenTheRuntimeSupportsIt() {
        let architectures = Parsers.simulatorArchitectures(devicesJSON: Data(devices.utf8), runtimesJSON: Data(runtimes.utf8), host: "arm64")
        #expect(architectures == ["NEW-1": "arm64", "OLD-1": "x86_64"])
    }

    @Test func returnsNothingForUnreadableJSON() {
        #expect(Parsers.simulatorArchitectures(devicesJSON: Data("-- iOS 26.2 --".utf8), runtimesJSON: Data(runtimes.utf8), host: "arm64").isEmpty)
    }
}
