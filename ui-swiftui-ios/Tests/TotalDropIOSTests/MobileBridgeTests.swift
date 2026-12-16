// SPDX-FileCopyrightText: 2026 The TotalDrop Contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Testing
@testable import TotalDropIOS

@Suite("TotalDropIOS Live Rust FFI Bridge")
struct MobileBridgeTests {
    private let bridge = LiveRustMobileBridge()

    @Test("Reports 0.3.0-beta.6 app version and strictly numeric CFBundleVersion")
    func rustVersionInfo() throws {
        let info = try #require(bridge.versionInfo())
        #expect(info.ok)
        #expect(info.appVersion == "0.3.0-beta.6")
        #expect(info.coreVersion == "0.2.0-beta.5")
        #expect(info.bundleVersion == "6")
        let isNumericBuild = info.bundleVersion.allSatisfy(\.isNumber)
        #expect(isNumericBuild)
    }

    @Test("Negotiates 35-language UI bundles including Turkish and RTL Arabic")
    func localizationAndRTL() {
        let en = bridge.loadUIBundle(preferredLanguages: ["en-US"], numericLocale: "en_US")
        #expect(en.locale == "en")
        #expect(!en.isRtl)
        #expect(!en.strings.isEmpty)

        let tr = bridge.loadUIBundle(preferredLanguages: ["tr-TR"], numericLocale: "tr_TR")
        #expect(tr.locale == "tr")
        #expect(!tr.isRtl)

        let ar = bridge.loadUIBundle(preferredLanguages: ["ar-SA"], numericLocale: "ar_SA")
        #expect(ar.locale == "ar")
        #expect(ar.isRtl)
    }

    @Test("Routes Universal Links and rejects new links while busy")
    @MainActor
    func universalLinkFragmentAndBusyGuard() throws {
        let url = try #require(URL(string: "https://totaldrop.app/r#7-harbor-rocket"))
        #expect(IOSAppModel.parseLinkCode(url, bridge: bridge) == "7-harbor-rocket")

        let busy = try #require(
            bridge.handleURL(
                rawURL: "https://totaldrop.app/r#7-harbor-rocket",
                activity: "active_send",
                preferredLanguages: ["en"],
                numericLocale: "en_US"
            )
        )
        #expect(busy.ok)
        #expect(busy.outcome == "busy")
        #expect(busy.message != nil)
    }

    @Test("Extracts clipboard codes and formats VoiceOver pauses via Rust")
    @MainActor
    func clipboardAndVoiceOver() throws {
        let extracted = try #require(
            bridge.extractClipboardCode("Get my files: https://totaldrop.app/r#7-harbor-rocket")
        )
        #expect(extracted.ok)
        #expect(extracted.displayCode == "7-harbor-rocket")
        #expect(extracted.voiceoverSpokenCode == "7, harbor, rocket")
        #expect(IOSAppModel.spokenVoiceOverCode("7-harbor-rocket", bridge: bridge) == "7, harbor, rocket")
    }

    @Test("Enforces App Group path confinement for Share Extension manifests")
    func shareExtensionManifestConfinement() throws {
        let groupRoot = "/var/mobile/Containers/Shared/AppGroup/TD"
        let validJSON = """
        {
          "appGroup": "group.app.totaldrop.ios",
          "rejectedBusy": false,
          "totalBytes": 42,
          "entries": [{
            "stagedPath": "\(groupRoot)/SharedInbox/0/report.pdf",
            "safeName": "report.pdf",
            "collisionKey": "report.pdf",
            "byteSize": 42,
            "chunks": 1
          }],
          "skipped": []
        }
        """
        let valid = try #require(
            bridge.parseShareManifest(manifestJSON: validJSON, appGroupRoot: groupRoot)
        )
        #expect(valid.ok)
        #expect(valid.entries?.count == 1)

        let escapedJSON = """
        {
          "appGroup": "group.app.totaldrop.ios",
          "rejectedBusy": false,
          "totalBytes": 10,
          "entries": [{
            "stagedPath": "/etc/passwd",
            "safeName": "passwd",
            "collisionKey": "passwd",
            "byteSize": 10,
            "chunks": 1
          }],
          "skipped": []
        }
        """
        let escaped = try #require(
            bridge.parseShareManifest(manifestJSON: escapedJSON, appGroupRoot: groupRoot)
        )
        #expect(!escaped.ok)
    }

    @Test("Validates BGContinuedProcessingTask checkpoints via Rust")
    func backgroundCheckpointParsing() throws {
        let checkpointJSON = """
        {
          "taskIdentifier": "app.totaldrop.ios.transfer",
          "direction": "receiving",
          "doneBytes": 1048576,
          "totalBytes": 2097152,
          "completedChunks": 1,
          "totalChunks": 2,
          "percent": 50,
          "notificationTitle": "Receiving files",
          "notificationSubtitle": "Continuing in background",
          "progressSummary": "1 MB / 2 MB",
          "expiredBySystem": false
        }
        """
        let parsed = try #require(bridge.parseCheckpoint(checkpointJSON: checkpointJSON))
        #expect(parsed.ok)
        #expect(parsed.direction == "receiving")
        #expect(parsed.percent == 50)
        #expect(parsed.completedChunks == 1)
    }

    @Test("Reveals Bidi overrides in untrusted filenames and received text")
    func bidiSanitization() throws {
        let name = try #require(bridge.sanitizeFilename("photo\u{202E}gpj.app"))
        #expect(name.ok)
        #expect(name.hasHiddenControls)
        #expect(name.sanitized == "photo<U+202E>gpj.app")

        let text = try #require(bridge.sanitizeText("note\u{202E}1\r\n2"))
        #expect(text.ok)
        #expect(text.hadHiddenControls)
        #expect(text.displayText == "note<U+202E>1\n2")
    }

    @Test("Floor-rounds 99.9999% transfer progress to 99% with regional decimals")
    func progressFloorRounding() throws {
        let progress = try #require(
            bridge.formatProgress(
                doneBytes: 999_999,
                totalBytes: 1_000_000,
                preferredLanguages: ["de-DE"],
                numericLocale: "de_DE"
            )
        )
        #expect(progress.ok)
        #expect(progress.percentValue == 99)
        #expect(progress.doneBytesText.contains(","))
    }

    @Test("Rejects unknown session handles cleanly without panicking")
    func invalidSessionHandles() {
        #expect(bridge.stopSession(handle: 999_999) < 0)
        #expect(bridge.declineOffer(handle: 999_999) < 0)
        #expect(bridge.destroySession(handle: 999_999) < 0)
        #expect(bridge.pollEvents(handle: 999_999).isEmpty)
    }

    @Test("IOSAppModel loads live Rust RTL state and sanitizes untrusted names")
    @MainActor
    func appModelLiveIntegration() {
        let model = IOSAppModel(
            bridge: bridge,
            preferredLanguages: ["ar-SA"],
            numericLocale: "ar_SA",
            registerBackgroundTasks: false
        )
        #expect(model.layoutDirection == .rightToLeft)
        #expect(model.versionInfo?.appVersion == "0.3.0-beta.6")
        let badURL = URL(fileURLWithPath: "/tmp/invoice\u{202E}fdp.exe")
        #expect(model.displayFilename(for: badURL) == "invoice<U+202E>fdp.exe")
        #expect(model.relayServer == "wss://relay.totaldrop.app/v0/relay")
        #expect(model.currentTransferConfig.relay == "wss://relay.totaldrop.app/v0/relay")
    }

    @Test("Rejects non-totaldrop scheme for share-extension host and manages imported URLs")
    @MainActor
    func shareExtensionSchemeAndImportedURLs() throws {
        let model = IOSAppModel(
            bridge: bridge,
            preferredLanguages: ["en"],
            numericLocale: "en_US",
            registerBackgroundTasks: false
        )
        let foreign = try #require(URL(string: "https://share-extension/payload"))
        model.handleUniversalLink(foreign)
        #expect(model.bannerMessage != nil)
        #expect(model.selectedURLs.isEmpty)

        let sample = URL(fileURLWithPath: "/tmp/sample.txt")
        model.addImportedURLs([sample, sample])
        #expect(model.selectedURLs == [sample])
        model.removeSelectedURL(sample)
        #expect(model.selectedURLs.isEmpty)
    }

    @Test("Universal Link fills receiveCodeInput without auto-connecting (T19)")
    @MainActor
    func universalLinkFillsCodeWithoutAutoConnecting() throws {
        let model = IOSAppModel(
            bridge: bridge,
            preferredLanguages: ["en"],
            numericLocale: "en_US",
            registerBackgroundTasks: false
        )
        let link = try #require(URL(string: "https://totaldrop.app/r#7-harbor-rocket"))
        model.handleUniversalLink(link)
        #expect(model.selectedTab == .receive)
        #expect(model.receiveCodeInput == "7-harbor-rocket")
        #expect(model.phase == .idle)
        #expect(model.bannerMessage == nil)
    }

    @Test("Rejects non-totaldrop scheme for share-extension host")
    @MainActor
    func rejectsForeignShareExtensionScheme() throws {
        let model = IOSAppModel()
        let url = try #require(URL(string: "https://share-extension/payload"))
        model.handleUniversalLink(url)
        #expect(model.bannerMessage == "That link does not hold a valid TotalDrop code.")
        #expect(model.selectedURLs.isEmpty)
    }

    @Test("Reveals Bidi overrides and C0 controls while preserving ZWNJ")
    func sanitizesUntrustedText() {
        #expect(IOSAppModel.sanitizeUntrustedText("invoice\u{202E}fdp.exe") == "invoice<U+202E>fdp.exe")
        #expect(IOSAppModel.sanitizeUntrustedText("a\nb\u{0000}c") == "a<U+000A>b<U+0000>c")
        #expect(IOSAppModel.sanitizeUntrustedText("می\u{200C}خواهم") == "می\u{200C}خواهم")
    }

    @Test("Rejects unsafe filenames matching protocol path rules")
    func validatesSafeSingleFilename() {
        #expect(IOSAppModel.isSafeSingleFilename("report.pdf"))
        #expect(!IOSAppModel.isSafeSingleFilename(".."))
        #expect(!IOSAppModel.isSafeSingleFilename("invoice\u{202E}fdp.exe"))
        #expect(!IOSAppModel.isSafeSingleFilename("CON.txt"))
        #expect(!IOSAppModel.isSafeSingleFilename("trailing."))
        #expect(!IOSAppModel.isSafeSingleFilename("sub/file.txt"))
    }

    @Test("Consumes valid confined App Group manifest and atomically removes manifest.json")
    func consumesValidManifestAtomically() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("td-appgroup-\(UUID().uuidString)", isDirectory: true)
        let inbox = root.appendingPathComponent("SharedInbox/0", isDirectory: true)
        try fm.createDirectory(at: inbox, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let fileURL = inbox.appendingPathComponent("photo.jpg")
        try Data("hello".utf8).write(to: fileURL)

        let manifest: [String: Any] = [
            "appGroup": IOSAppModel.appGroupID,
            "notice": "Ready\u{202E}now",
            "entries": [[
                "stagedPath": fileURL.path,
                "safeName": "photo.jpg",
                "collisionKey": "photo.jpg",
                "byteSize": 5,
            ]],
        ]
        let manifestURL = root.appendingPathComponent("SharedInbox/manifest.json")
        try JSONSerialization.data(withJSONObject: manifest).write(to: manifestURL)

        let result = IOSAppModel.consumeShareExtensionManifest(in: root, fileManager: fm)
        guard case .valid(let urls, let notice) = result else {
            Issue.record("Expected valid manifest consumption")
            return
        }
        #expect(urls.count == 1)
        #expect(urls[0].lastPathComponent == "photo.jpg")
        #expect(notice == "Ready<U+202E>now")
        #expect(!fm.fileExists(atPath: manifestURL.path))
    }

    @Test("Rejects wrong appGroup, path traversal, symlink escape, and oversized manifests")
    func rejectsTamperedManifests() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("td-appgroup-bad-\(UUID().uuidString)", isDirectory: true)
        let outside = fm.temporaryDirectory.appendingPathComponent("td-outside-\(UUID().uuidString).txt")
        let inbox = root.appendingPathComponent("SharedInbox/0", isDirectory: true)
        try fm.createDirectory(at: inbox, withIntermediateDirectories: true)
        try Data("secret".utf8).write(to: outside)
        defer {
            try? fm.removeItem(at: root)
            try? fm.removeItem(at: outside)
        }

        let manifestURL = root.appendingPathComponent("SharedInbox/manifest.json")

        // 1. Symlink inside SharedInbox pointing outside container
        let linkURL = inbox.appendingPathComponent("escape.txt")
        try fm.createSymbolicLink(at: linkURL, withDestinationURL: outside)
        let symlinkManifest: [String: Any] = [
            "appGroup": IOSAppModel.appGroupID,
            "entries": [["stagedPath": linkURL.path, "safeName": "escape.txt"]],
        ]
        try JSONSerialization.data(withJSONObject: symlinkManifest).write(to: manifestURL)
        #expect(IOSAppModel.consumeShareExtensionManifest(in: root, fileManager: fm) == .rejected)
        #expect(!fm.fileExists(atPath: manifestURL.path))

        // 2. Traversal path using ..
        let traversalManifest: [String: Any] = [
            "appGroup": IOSAppModel.appGroupID,
            "entries": [["stagedPath": "\(inbox.path)/../../../etc/passwd", "safeName": "passwd"]],
        ]
        try JSONSerialization.data(withJSONObject: traversalManifest).write(to: manifestURL)
        #expect(IOSAppModel.consumeShareExtensionManifest(in: root, fileManager: fm) == .rejected)
        #expect(!fm.fileExists(atPath: manifestURL.path))

        // 3. Wrong appGroup
        let wrongGroupManifest: [String: Any] = [
            "appGroup": "group.evil.other",
            "entries": [],
        ]
        try JSONSerialization.data(withJSONObject: wrongGroupManifest).write(to: manifestURL)
        #expect(IOSAppModel.consumeShareExtensionManifest(in: root, fileManager: fm) == .rejected)
        #expect(!fm.fileExists(atPath: manifestURL.path))

        // 4. Oversized manifest (> 4 MiB)
        try Data(repeating: 0x20, count: IOSAppModel.maxShareManifestBytes + 1).write(to: manifestURL)
        #expect(IOSAppModel.consumeShareExtensionManifest(in: root, fileManager: fm) == .rejected)
        #expect(!fm.fileExists(atPath: manifestURL.path))

        // 5. Sibling file inside App Group but outside SharedInbox/
        let checkpoints = root.appendingPathComponent("Checkpoints", isDirectory: true)
        try fm.createDirectory(at: checkpoints, withIntermediateDirectories: true)
        let checkpointFile = checkpoints.appendingPathComponent("checkpoint.json")
        try Data("{}".utf8).write(to: checkpointFile)
        let siblingManifest: [String: Any] = [
            "appGroup": IOSAppModel.appGroupID,
            "entries": [["stagedPath": checkpointFile.path, "safeName": "checkpoint.json"]],
        ]
        try JSONSerialization.data(withJSONObject: siblingManifest).write(to: manifestURL)
        #expect(IOSAppModel.consumeShareExtensionManifest(in: root, fileManager: fm) == .rejected)
        #expect(!fm.fileExists(atPath: manifestURL.path))
    }
}

private final class MockBackgroundTask: BackgroundTaskCompletable, @unchecked Sendable {
    private let lock = NSLock()
    private var completions: [Bool] = []

    func setTaskCompleted(success: Bool) {
        lock.lock()
        completions.append(success)
        lock.unlock()
    }

    var recordedCompletions: [Bool] {
        lock.lock()
        defer { lock.unlock() }
        return completions
    }
}

@Suite("Background Transfer Lifecycle", .serialized)
struct BackgroundTransferLifecycleTests {
    @Test("Stores BGTask synchronously so immediate expiration completes once with success=false")
    @MainActor
    func immediateExpirationCompletesOnceWithFalse() async {
        defer { BackgroundTransferLifecycle.activeTaskSlot.resetForTesting() }

        let model = IOSAppModel()
        let mockTask = MockBackgroundTask()
        var capturedExpiration: (@Sendable () -> Void)?

        BackgroundTransferLifecycle.handleTaskLaunch(mockTask) { onExpire in
            capturedExpiration = onExpire
        }
        #expect(capturedExpiration != nil)
        capturedExpiration?()

        for _ in 0..<50 {
            if !mockTask.recordedCompletions.isEmpty { break }
            try? await Task.sleep(for: .milliseconds(5))
        }

        #expect(mockTask.recordedCompletions == [false])
        if case .failed = model.phase {
            // Expected system expiration failure phase.
        } else {
            Issue.record("Expected failed phase after system expiration, got \(model.phase)")
        }
    }

    @Test("Normal finish completes BGTask once with success=true and ignores late expiration")
    @MainActor
    func normalFinishIgnoresLateExpiration() async {
        defer { BackgroundTransferLifecycle.activeTaskSlot.resetForTesting() }

        let model = IOSAppModel()
        let lifecycle = BackgroundTransferLifecycle()
        let mockTask = MockBackgroundTask()
        var capturedExpiration: (@Sendable () -> Void)?

        BackgroundTransferLifecycle.handleTaskLaunch(mockTask) { onExpire in
            capturedExpiration = onExpire
        }
        lifecycle.finishActiveTask(success: true)
        capturedExpiration?()
        try? await Task.sleep(for: .milliseconds(15))

        #expect(mockTask.recordedCompletions == [true])
        #expect(model.phase == .idle)
    }

    @Test("Launching a replacement task completes the superseded task with success=false")
    @MainActor
    func supersededTaskCompletesCleanly() {
        defer { BackgroundTransferLifecycle.activeTaskSlot.resetForTesting() }

        let lifecycle = BackgroundTransferLifecycle()
        let firstTask = MockBackgroundTask()
        let secondTask = MockBackgroundTask()

        BackgroundTransferLifecycle.handleTaskLaunch(firstTask) { _ in }
        BackgroundTransferLifecycle.handleTaskLaunch(secondTask) { _ in }
        #expect(firstTask.recordedCompletions == [false])
        #expect(secondTask.recordedCompletions.isEmpty)

        lifecycle.finishActiveTask(success: true)
        #expect(secondTask.recordedCompletions == [true])
    }
}
