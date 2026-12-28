//
//  AddSourceView.swift
//  LCSign-inspired one-tap source import.
//  Paste JSON URLs, GitHub repository / Releases pages, repo[Base64] share codes
//  or a multi-line list — everything is read in one pass.
//  iOS 16 / iPadOS 17 safe: ScrollView + VStack + TextEditor (no List / Form).
//

import SwiftUI

struct AddSourceView: View {
    @EnvironmentObject var state: AppState
    @State private var urlText = ""
    @State private var isAdding = false
    @State private var lastResult: ImportResult?
    @FocusState private var isTextFocused = false

    private struct ImportResult {
        let added: Int
        let duplicates: Int
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    introCard
                    inputCard
                    if let result = lastResult {
                        resultCard(result)
                    }
                    defaultsCard
                }
                .padding(14)
            }
            .background(Color(.systemGroupedBackground))
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("导入订阅源")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    HStack(spacing: 12) {
                        if isTextFocused {
                            Button("收起键盘") {
                                isTextFocused = false
                                KeyboardDismiss.hide()
                            }
                            .tint(.celadon)
                        }
                        Button("完成") {
                            isTextFocused = false
                            KeyboardDismiss.hide()
                            state.activeSheet = nil
                        }
                    }
                }
            }
        }
        .onDisappear { KeyboardDismiss.hide() }
    }

    private var introCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("粘贴即读")
                .font(.title3.weight(.semibold))
            Text("粘贴 JSON 软件源、GitHub 仓库或 Releases 页面、repo[Base64] 分享码；换行或逗号分隔可一次导入多个。导入后自动同步，无需预先校验。")
                .font(.footnote)
                .foregroundStyle(.secondary)
            HStack(spacing: 8) {
                formatTag("JSON")
                formatTag("GitHub")
                formatTag("分享码")
            }
            .padding(.top, 2)
        }
        .cardStyle()
    }

    private func formatTag(_ text: String) -> some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.celadon)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Color.celadonTint, in: Capsule())
    }

    private var inputCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("源地址")
                    .font(.subheadline.weight(.medium))
                Spacer()
                Button("从剪贴板粘贴") {
                    if let text = UIPasteboard.general.string, !text.isEmpty {
                        urlText = text
                        lastResult = nil
                    }
                }
                .font(.caption.weight(.medium))
                .tint(.celadon)
                .disabled(isAdding)
            }

            TextEditor(text: $urlText)
                .font(.footnote)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .focused($isTextFocused)
                .frame(minHeight: 140)
                .padding(8)
                .background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.celadon.opacity(0.35), lineWidth: 1)
                )
                .overlay(alignment: .topLeading) {
                    if urlText.isEmpty {
                        Text("https://example.com/apps.json\nhttps://github.com/owner/repo/releases")
                            .font(.footnote)
                            .foregroundStyle(Color(.tertiaryLabel))
                            .padding(.horizontal, 13)
                            .padding(.vertical, 16)
                            .allowsHitTesting(false)
                    }
                }

            HStack(spacing: 10) {
                Button {
                    submit()
                } label: {
                    HStack(spacing: 6) {
                        if isAdding { ProgressView().controlSize(.small) }
                        Text(isAdding ? "正在导入…" : "加入订阅源")
                            .font(.subheadline.weight(.semibold))
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .tint(.celadon)
                .disabled(isAdding || urlText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                if !urlText.isEmpty {
                    Button {
                        urlText = ""
                        lastResult = nil
                    } label: {
                        Image(systemName: "xmark.circle")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                    .tint(.secondary)
                }
            }
        }
        .cardStyle()
    }

    private func resultCard(_ result: ImportResult) -> some View {
        HStack(spacing: 12) {
            stat("已添加", value: result.added, tint: .celadon)
            stat("重复", value: result.duplicates, tint: .secondary)
            Spacer()
            Button("完成") {
                isTextFocused = false
                KeyboardDismiss.hide()
                state.activeSheet = nil
            }
                .font(.subheadline.weight(.medium))
                .tint(.celadon)
        }
        .cardStyle()
    }

    private func stat(_ title: String, value: Int, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(value)")
                .font(.title3.weight(.semibold))
                .foregroundStyle(tint)
                .monospacedDigit()
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private var defaultsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("官方默认源")
                .font(.subheadline.weight(.medium))
            ForEach(AppState.defaultSources, id: \.self) { url in
                Button {
                    if !urlText.isEmpty { urlText += "\n" }
                    urlText += url
                    lastResult = nil
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "plus.circle")
                            .foregroundStyle(.celadon)
                            .font(.caption)
                        Text(url)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
                .disabled(isAdding)
            }
        }
        .cardStyle()
    }

    @MainActor
    private func submit() {
        guard !isAdding else { return }
        let raw = urlText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return }
        isTextFocused = false
        KeyboardDismiss.hide()
        isAdding = true
        Task { @MainActor in
            let result = await state.addSources(raw)
            isAdding = false
            lastResult = ImportResult(added: result.added, duplicates: result.duplicates)
            if result.added > 0 {
                urlText = ""
            }
            if result.added == 0 && result.duplicates == 0 {
                state.alert = AppAlert(title: "未识别到软件源", message: "请检查输入内容是否为有效的地址或分享码。")
            }
        }
    }
}
