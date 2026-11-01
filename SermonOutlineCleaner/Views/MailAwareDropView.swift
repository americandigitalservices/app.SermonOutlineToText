import SwiftUI
import UniformTypeIdentifiers
import AppKit

//
//  MailAwareDropView.swift
//  SermonOutlineCleaner
//
//  Copyright (C) 2026 Daniel Horning
//  Licensed under the GNU General Public License v3.0 (GPL-3.0)
//

// MARK: - AppKit NSFilePromiseReceiver Overlay & Direct Apple Mail Import

enum MailFetchOutcome: Sendable {
    case success(URL)
    case noMessageSelected
    case automationPermissionDenied
    case error(String)
}

struct MailAwareDropView: NSViewRepresentable {
    @Binding var isTargeted: Bool
    var onFileDropped: (URL) -> Void
    var onError: (String) -> Void
    var onAutomationPermissionDenied: (() -> Void)? = nil

    /// Creates a unique per-drop directory inside the system temporary folder (`/var/folders/.../T/SermonCleanerDrops/<UUID>`).
    /// Using `temporaryDirectory` instead of `~/Library/Caches` ensures sandboxed Apple Mail on older macOS versions
    /// can fulfill `NSFilePromiseReceiver` file promises without sandbox write denials.
    static func makeUniqueDropDirectory() -> URL {
        let baseDropDir = FileManager.default.temporaryDirectory
            .appending(path: "SermonCleanerDrops", directoryHint: .isDirectory)
        let uniqueDropDir = baseDropDir.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: uniqueDropDir, withIntermediateDirectories: true)
        return uniqueDropDir
    }

    /// Queries Apple Mail on the main thread for the raw RFC-822 `.eml` source of the currently selected message.
    /// Used both as a one-click "From Apple Mail" action and as an automatic fallback when `NSFilePromiseReceiver` times out.
    @MainActor
    static func fetchSelectedMailMessage(into directory: URL? = nil) -> MailFetchOutcome {
        let targetDir = directory ?? makeUniqueDropDirectory()
        let scriptSource = """
        tell application "Mail"
            set sel to selection
            if (count of sel) is 0 then return ""
            set msg to item 1 of sel
            return source of msg
        end tell
        """
        var errorDict: NSDictionary?
        guard let script = NSAppleScript(source: scriptSource) else {
            return .error("⚠️ Could not initialize AppleScript for Apple Mail.")
        }
        let result = script.executeAndReturnError(&errorDict)
        if let err = errorDict {
            let code = err[NSAppleScript.errorNumber] as? Int ?? 0
            if code == -1743 {
                return .automationPermissionDenied
            }
            let msg = err[NSAppleScript.errorMessage] as? String ?? "Unknown AppleScript error"
            return .error("⚠️ Apple Mail error (\(code)): \(msg)")
        }

        guard let rawSource = result.stringValue,
              !rawSource.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .noMessageSelected
        }

        let destURL = targetDir.appending(path: "DroppedEmail.eml")
        do {
            try rawSource.write(to: destURL, atomically: true, encoding: .utf8)
            return .success(destURL)
        } catch {
            return .error("⚠️ Could not save email from Apple Mail: \(error.localizedDescription)")
        }
    }

    func makeNSView(context: Context) -> DropReceivingNSView {
        let view = DropReceivingNSView()
        view.onTargetChanged = { targeted in
            Task { @MainActor in
                self.isTargeted = targeted
            }
        }
        view.onFileReceived = { url in
            Task { @MainActor in
                self.onFileDropped(url)
            }
        }
        view.onError = { msg in
            Task { @MainActor in
                self.onError(msg)
            }
        }
        view.onAutomationDenied = {
            Task { @MainActor in
                self.onAutomationPermissionDenied?()
            }
        }
        return view
    }

    func updateNSView(_ nsView: DropReceivingNSView, context: Context) {
        nsView.ensureTopmostInSuperview()
    }

    final class DropReceivingNSView: NSView {
        var onTargetChanged: ((Bool) -> Void)?
        var onFileReceived: ((URL) -> Void)?
        var onError: ((String) -> Void)?
        var onAutomationDenied: (() -> Void)?

        private lazy var promiseQueue: OperationQueue = {
            let q = OperationQueue()
            q.qualityOfService = .userInitiated
            q.maxConcurrentOperationCount = 1
            return q
        }()

        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            setupRegisteredTypes()
        }

        required init?(coder: NSCoder) {
            super.init(coder: coder)
            setupRegisteredTypes()
        }

        override func viewDidMoveToSuperview() {
            super.viewDidMoveToSuperview()
            ensureTopmostInSuperview()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            ensureTopmostInSuperview()
        }

        /// Ensures this overlay view stays ordered above sibling `NSHostingView` subviews on older macOS
        /// so AppKit routes drag events here first.
        func ensureTopmostInSuperview() {
            guard let superview, superview.subviews.last !== self else { return }
            superview.addSubview(self, positioned: .above, relativeTo: nil)
        }

        private func setupRegisteredTypes() {
            var types: [NSPasteboard.PasteboardType] = [
                .fileURL,
                .URL,
                .string,
                NSPasteboard.PasteboardType("com.apple.mail.PasteboardTypeMessageTransfer"),
                NSPasteboard.PasteboardType("com.apple.mail.email"),
                NSPasteboard.PasteboardType(UTType.emailMessage.identifier),
                NSPasteboard.PasteboardType(UTType.item.identifier),
                NSPasteboard.PasteboardType(UTType.data.identifier)
            ]
            types.append(contentsOf: NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) })
            registerForDraggedTypes(types)
        }

        override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
            onTargetChanged?(true)
            return .copy
        }

        override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
            return .copy
        }

        override func draggingExited(_ sender: NSDraggingInfo?) {
            onTargetChanged?(false)
        }

        override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
            onTargetChanged?(false)
            let pboard = sender.draggingPasteboard

            // 1. Standard Finder File URLs (if a real file:// URL is already on the pasteboard, use it first!)
            if let urls = pboard.readObjects(
                forClasses: [NSURL.self],
                options: [.urlReadingFileURLsOnly: true]
            ) as? [URL], let firstFileURL = urls.first {
                onFileReceived?(firstFileURL)
                return true
            }

            // Create a fresh per-drop folder inside the system temporary directory for promised/raw Mail drops
            let uniqueDropDir = MailAwareDropView.makeUniqueDropDirectory()

            // Snapshot any raw email data on the pasteboard BEFORE returning from performDragOperation
            let rawMailTypes = [
                NSPasteboard.PasteboardType("com.apple.mail.email"),
                NSPasteboard.PasteboardType(UTType.emailMessage.identifier)
            ]
            let snapshottedMailData: Data? = rawMailTypes.compactMap { pboard.data(forType: $0) }.first { !$0.isEmpty }

            // 2. Handle Apple Mail File Promises (Emails & Attachments dragged from Mail.app)
            if let receivers = pboard.readObjects(forClasses: [NSFilePromiseReceiver.self], options: nil) as? [NSFilePromiseReceiver],
               let firstReceiver = receivers.first {
                firstReceiver.receivePromisedFiles(
                    atDestination: uniqueDropDir,
                    options: [:],
                    operationQueue: promiseQueue
                ) { [weak self] fileURL, error in
                    guard let self else { return }
                    if let error {
                        Task { @MainActor [weak self] in
                            guard let self else { return }
                            self.handlePromisedFileFailure(
                                error: error,
                                snapshottedMailData: snapshottedMailData,
                                uniqueDropDir: uniqueDropDir
                            )
                        }
                    } else {
                        self.onFileReceived?(fileURL)
                    }
                }
                return true
            }

            // 3. Direct Raw RFC-822 / .eml data on the pasteboard
            if let data = snapshottedMailData {
                let destURL = uniqueDropDir.appending(path: "DroppedEmail.eml")
                do {
                    try data.write(to: destURL, options: .atomic)
                    onFileReceived?(destURL)
                    return true
                } catch {
                    onError?("⚠️ Could not save dropped email: \(error.localizedDescription)")
                    return false
                }
            }

            // 4. Final Fallback: Query Apple Mail directly on the main thread
            switch MailAwareDropView.fetchSelectedMailMessage(into: uniqueDropDir) {
            case .success(let fallbackURL):
                onFileReceived?(fallbackURL)
                return true
            case .automationPermissionDenied:
                onAutomationDenied?()
                onError?("⚠️ Apple Mail automation permission denied (-1743).")
                return false
            case .noMessageSelected, .error:
                return false
            }
        }

        @MainActor
        private func handlePromisedFileFailure(
            error: Error,
            snapshottedMailData: Data?,
            uniqueDropDir: URL
        ) {
            // Fallback A: Use snapshotted raw RFC-822 data if present
            if let data = snapshottedMailData {
                let destURL = uniqueDropDir.appending(path: "DroppedEmail.eml")
                if (try? data.write(to: destURL, options: .atomic)) != nil {
                    onFileReceived?(destURL)
                    return
                }
            }
            // Fallback B: Fetch raw RFC-822 source of the selected email directly from Apple Mail on the main thread
            switch MailAwareDropView.fetchSelectedMailMessage(into: uniqueDropDir) {
            case .success(let fallbackURL):
                onFileReceived?(fallbackURL)
            case .automationPermissionDenied:
                onAutomationDenied?()
                onError?("⚠️ Apple Mail automation permission denied (-1743).")
            case .noMessageSelected:
                onError?("⚠️ Mail drop error: \(error.localizedDescription)")
            case .error(let msg):
                onError?(msg)
            }
        }

        // Always return nil for hitTest so 100% of mouse clicks and scroll events pass
        // directly to the underlying SwiftUI buttons and preview views. AppKit's drag-and-drop
        // system still routes registered drag operations to this view across the full window.
        override func hitTest(_ point: NSPoint) -> NSView? {
            return nil
        }
    }
}
