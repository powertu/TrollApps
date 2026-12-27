//
//  AddSourceView.swift
//  iOS 16 / iPadOS 17 safe source input sheet.
//

import SwiftUI

struct AddSourceView: View {
    @EnvironmentObject var state: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var urlText = ""
    @State private var isAdding = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TextField("https://example.com/apps.json", text: $urlText)
                        .keyboardType(.URL)
                        .autocorrectionDisabled()

                    HStack(spacing: 10) {
                        Button(isAdding ? "正在验证…" : "添加") {
                            submit()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.regular)
                        .disabled(isAdding || urlText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                        Button("从剪贴板粘贴") {
                            if let text = UIPasteboard.general.string, !text.isEmpty {
                                urlText = text
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.regular)
                    }
                    .listRowBackground(Color.clear)
                } header: {
                    Text("添加软件源")
                } footer: {
                    Text("支持 JSON 软件源地址、repo[Base64] 分享码，或 trollapps://add?url= 链接。")
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("添加软件源")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("取消") { dismiss() }
                }
            }
        }
    }

    @MainActor
    private func submit() {
        guard !isAdding else { return }
        let raw = urlText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return }
        isAdding = true
        // Explicitly hop back to MainActor before mutating @State or calling
        // dismiss(); calling SwiftUI dismiss off the main thread crashes on iOS 16.
        Task { @MainActor in
            let added = await state.addSource(raw)
            isAdding = false
            if added {
                urlText = ""
                dismiss()
            }
        }
    }
}
