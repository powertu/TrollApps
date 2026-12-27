//
//  AddSourceView.swift
//  iOS 16 / iPadOS 17 safe source input sheet.
//  No List / Form / presentationDetents: on iOS 16 a TextField hosted inside a
//  diffable-data-source List can crash while typing or when the keyboard appears.
//

import SwiftUI

struct AddSourceView: View {
    @EnvironmentObject var state: AppState
    @State private var urlText = ""
    @State private var isAdding = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("软件源地址")
                            .font(.headline)
                        TextField("https://example.com/apps.json", text: $urlText)
                            .textFieldStyle(.roundedBorder)
                            .keyboardType(.URL)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                        Text("支持 JSON 软件源地址、repo[Base64] 分享码，或 trollapps://add?url= 链接。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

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
                }
                .padding(20)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("添加软件源")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("取消") { state.activeSheet = nil }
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
        Task { @MainActor in
            let added = await state.addSource(raw)
            isAdding = false
            if added {
                urlText = ""
                state.activeSheet = nil
            }
        }
    }
}
