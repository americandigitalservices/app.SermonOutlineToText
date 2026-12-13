import Foundation

//
//  SermonFileWriter.swift
//  SermonOutlineCleaner
//
//  Copyright (C) 2026 Daniel Horning
//  Licensed under the GNU General Public License v3.0 (GPL-3.0)
//

/// Handles PascalCase filename sanitization and writing the 4 ProPresenter text files to disk.
nonisolated enum SermonFileWriter {

    static func sermonTextFilename(title: String) -> String {
        let safeTitle = sanitizeFilenameComponent(
            title.isEmpty ? "Untitled" : title,
            maxLength: 15
        )
        return "Sermon-\(safeTitle).txt"
    }

    static func sanitizeFilenameComponent(_ value: String, maxLength: Int = 15) -> String {
        let words = value
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }

        guard !words.isEmpty else { return "Untitled" }

        let joined = words.map { word -> String in
            guard let first = word.first else { return "" }
            return String(first).uppercased() + word.dropFirst()
        }.joined()

        guard !joined.isEmpty else { return "Untitled" }
        if joined.count <= maxLength {
            return joined
        }
        return String(joined.prefix(maxLength))
    }

    @discardableResult
    static func writeOutputFiles(
        to saveDirectoryPath: String,
        speaker: String,
        title: String,
        textBody: String,
        scripturesBody: String,
        previousSermonTextURL: URL?
    ) throws -> (filename: String, fileURL: URL) {
        let outDir = URL(filePath: saveDirectoryPath, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        let cleanSpeaker = speaker.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let targetFilename = sermonTextFilename(title: cleanTitle)
        let newSermonTextURL = outDir.appending(path: targetFilename)

        if let previousURL = previousSermonTextURL,
           previousURL != newSermonTextURL,
           FileManager.default.fileExists(atPath: previousURL.path(percentEncoded: false)) {
            try? FileManager.default.removeItem(at: previousURL)
        }

        try writeInPlace(cleanSpeaker, to: outDir.appending(path: "MainSpeaker.txt"))

        try writeInPlace(cleanTitle, to: outDir.appending(path: "SermonTitle.txt"))

        let trimmedText = textBody.trimmingCharacters(in: .whitespacesAndNewlines)
        try writeInPlace(trimmedText.isEmpty ? "" : trimmedText + "\n", to: newSermonTextURL)

        let trimmedScrip = scripturesBody.trimmingCharacters(in: .whitespacesAndNewlines)
        try writeInPlace(trimmedScrip.isEmpty ? "" : trimmedScrip + "\n", to: outDir.appending(path: "SermonScriptures.txt"))

        return (filename: targetFilename, fileURL: newSermonTextURL)
    }

    /// Overwrites existing files in place via `FileHandle` so macOS preserves the file's inode
    /// (preventing ProPresenter Linked Text and Desktop file watchers from seeing a delete/recreate).
    private static func writeInPlace(_ content: String, to url: URL) throws {
        let data = Data(content.utf8)
        if FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) {
            let handle = try FileHandle(forWritingTo: url)
            defer { try? handle.close() }
            try handle.seek(toOffset: 0)
            try handle.write(contentsOf: data)
            try handle.truncate(atOffset: UInt64(data.count))
            try handle.synchronize()
        } else {
            try data.write(to: url, options: [])
        }
    }
}
