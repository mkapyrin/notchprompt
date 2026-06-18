//
//  ScriptEditorView.swift
//  notchprompt
//
//  Created by Codex on 2026-02-23.
//

import AppKit
import SwiftUI

struct ScriptEditorView: View {
    @ObservedObject private var model = PrompterModel.shared
    @State private var fileErrorMessage: String?
    @State private var isDropTargeted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Button("Import...") {
                    Task {
                        await importScriptAsync()
                    }
                }

                Button("Export...") {
                    Task {
                        await exportScriptAsync()
                    }
                }

                Spacer()

                Text("Estimated read time: \(model.formattedEstimatedReadDuration())")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }

            TextEditor(text: $model.script)
                .font(.system(size: 13, design: .monospaced))
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .strokeBorder(Color.accentColor, lineWidth: isDropTargeted ? 2 : 0)
                )

            Text("Перетащите сюда .txt или .md, чтобы загрузить скрипт.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(14)
        .dropDestination(for: URL.self) { urls, _ in
            handleDroppedFiles(urls)
        } isTargeted: { targeted in
            isDropTargeted = targeted
        }
        .alert("File Operation Failed", isPresented: Binding(
            get: { fileErrorMessage != nil },
            set: { _ in fileErrorMessage = nil }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(fileErrorMessage ?? "This file operation could not be completed.")
        }
    }

    @discardableResult
    private func handleDroppedFiles(_ urls: [URL]) -> Bool {
        guard let url = urls.first(where: { ScriptEditorView.isSupportedScriptFile($0) }) ?? urls.first else {
            return false
        }
        Task { @MainActor in
            do {
                model.script = try await ScriptFileIO.importText(from: url)
            } catch {
                fileErrorMessage = error.localizedDescription
            }
        }
        return true
    }

    private static func isSupportedScriptFile(_ url: URL) -> Bool {
        ["txt", "text", "md", "markdown"].contains(url.pathExtension.lowercased())
    }

    @MainActor
    private func importScriptAsync() async {
        let url = await FilePanelCoordinator.presentImportPanel(from: NSApp.keyWindow)
        guard let url else { return }
        do {
            model.script = try await ScriptFileIO.importText(from: url)
        } catch {
            fileErrorMessage = error.localizedDescription
        }
    }

    @MainActor
    private func exportScriptAsync() async {
        let url = await FilePanelCoordinator.presentExportPanel(from: NSApp.keyWindow)
        guard let url else { return }
        do {
            try await ScriptFileIO.exportText(model.script, to: url)
        } catch {
            fileErrorMessage = error.localizedDescription
        }
    }
}

