//
//  AddSourceView.swift
//

import SwiftUI

struct AddSourceView: View {
    @EnvironmentObject var state: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var urlText = ""
    @State private var isAdding = false

    var body: some View {
        Form {
            Section {
                TextField("https://example.com/apps.json", text: $urlText)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button(isAdding ? "正在验证…" : "添加") {
                    guard !urlText.isEmpty else { return }
                    isAdding = true
                    Task {
                        let added = await state.addSource(urlText)
                        isAdding = false
                        if added {
                            urlText = ""
                            dismiss()
                        }
                    }
                }
                .disabled(isAdding || urlText.isEmpty)

                Button("从剪贴板粘贴") {
                    guard let text = UIPasteboard.general.string, !text.isEmpty else { return }
                    urlText = text
                }
            } header: {
                Text("添加软件源")
            } footer: {
                Text("支持 JSON 软件源地址、repo[Base64] 分享码，或 trollapps://add?url= 链接。")
            }
        }
        .navigationTitle("添加软件源")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("取消") { dismiss() }
            }
        }
    }
}
