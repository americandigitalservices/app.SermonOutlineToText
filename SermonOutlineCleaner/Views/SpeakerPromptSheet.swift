import SwiftUI
import AppKit

//
//  SpeakerPromptSheet.swift
//  SermonOutlineCleaner
//
//  Copyright (C) 2026 Daniel Horning
//  Licensed under the GNU General Public License v3.0 (GPL-3.0)
//

// MARK: - Native SwiftUI Sermon Details Prompt Sheet (Guaranteed TextField Cursor & Focus)

struct SpeakerPromptSheet: View {
    private enum Field: Hashable {
        case speaker
        case title
    }

    let defaultSpeaker: String
    let defaultTitle: String
    let titleSource: SermonTitleSource
    var onConfirm: (String, String, Bool) -> Void
    var onCancel: () -> Void

    @State private var enteredSpeaker: String = ""
    @State private var enteredTitle: String = ""
    @State private var stripFirstLineTitle: Bool = true
    @FocusState private var focusedField: Field?

    private var titleSourceLabel: String {
        switch titleSource {
        case .explicitHeader:
            return "Detected from header"
        case .firstDocumentLine:
            return "Detected from first line"
        case .emailSubject:
            return "From email subject"
        case .filename:
            return "From filename"
        case .none:
            return "Enter title"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "doc.text.magnifyingglass")
                    .font(.title2)
                    .foregroundStyle(Color.accentColor)
                Text("Confirm Sermon Details")
                    .font(.headline)
            }

            Text("Confirm or edit the speaker name and sermon title before processing:")
                .font(.subheadline)
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 6) {
                Text("Speaker Name")
                    .font(.caption)
                    .fontWeight(.semibold)
                    .foregroundStyle(.secondary)

                TextField(SermonCleanerEngine.defaultSpeaker, text: $enteredSpeaker)
                    .textFieldStyle(.roundedBorder)
                    .focused($focusedField, equals: .speaker)
                    .onSubmit {
                        submit()
                    }
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Sermon Title")
                        .font(.caption)
                        .fontWeight(.semibold)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(titleSourceLabel)
                        .font(.caption2)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.secondary.opacity(0.15))
                        .clipShape(Capsule())
                }

                TextField("Enter sermon title…", text: $enteredTitle)
                    .textFieldStyle(.roundedBorder)
                    .focused($focusedField, equals: .title)
                    .onSubmit {
                        submit()
                    }
            }

            if titleSource == .firstDocumentLine {
                Toggle("First line of document is the title (exclude from slides)", isOn: $stripFirstLineTitle)
                    .font(.caption)
                    .toggleStyle(.checkbox)
            }

            HStack {
                Spacer()
                Button("Cancel") {
                    onCancel()
                }
                .keyboardShortcut(.cancelAction)

                Button("Continue") {
                    submit()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
            .padding(.top, 4)
        }
        .padding(20)
        .frame(width: 440)
        .defaultFocus($focusedField, defaultTitle.isEmpty ? .title : .speaker)
        .onAppear {
            enteredSpeaker = defaultSpeaker
            enteredTitle = defaultTitle
            stripFirstLineTitle = (titleSource == .firstDocumentLine)
            NSApp.activate()
            focusedField = defaultTitle.isEmpty ? .title : .speaker
        }
    }

    private func submit() {
        let trimmedSpeaker = enteredSpeaker.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedTitle = enteredTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        onConfirm(
            trimmedSpeaker.isEmpty ? defaultSpeaker : trimmedSpeaker,
            trimmedTitle,
            stripFirstLineTitle
        )
    }
}
