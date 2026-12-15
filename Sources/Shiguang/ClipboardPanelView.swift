import SwiftUI

struct ClipboardPanelView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var history: ClipboardHistory
    let onCopy: (ClipboardEntry) -> Void
    let onClose: () -> Void
    @StoredState private var confirmsClear = false
    @FocusState private var searchFocused: Bool

    var body: some View {
        VStack(spacing: 12) {
            searchBar
            filterBar
            content
        }
        .padding(16)
        .frame(minWidth: 420, minHeight: 400)
        .background(Palette.background)
        .foregroundStyle(Palette.ink)
        .tint(Palette.accent)
        .preferredColorScheme(model.appearanceMode.preferredColorScheme)
        .onAppear {
            searchFocused = true
        }
        .onChange(of: history.search) { _, _ in
            history.selectedID = history.filteredEntries.first?.id
        }
        .onChange(of: history.filter) { _, _ in
            history.selectedID = history.filteredEntries.first?.id
        }
        .confirmationDialog("清空剪贴板历史？", isPresented: $confirmsClear) {
            Button("清空历史", role: .destructive) { history.clear() }
        } message: {
            Text("系统剪贴板当前内容仍可粘贴。")
        }
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(searchFocused ? Palette.accent : Palette.muted)
                TextField("搜索文字、内容类型或文件名", text: $history.search)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                    .focused($searchFocused)
                if !history.search.isEmpty {
                    Button { history.search = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(Palette.muted)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("清除搜索")
                }
            }
            .padding(.horizontal, 11)
            .frame(height: 36)
            .background(Palette.inputBg, in: RoundedRectangle(cornerRadius: 8.5, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous)
                .stroke(searchFocused ? Palette.accent.opacity(0.75) : Palette.line,
                        lineWidth: searchFocused ? 1.25 : 1))

            Menu {
                Toggle("记录系统剪贴板", isOn: $history.monitorsSystem)
                Divider()
                Button("清空历史…", role: .destructive) { confirmsClear = true }
                    .disabled(history.entries.isEmpty)
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                    .frame(width: 36, height: 36)
                    .background(Palette.controlBg, in: RoundedRectangle(cornerRadius: 8.5, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 8.5, style: .continuous).stroke(Palette.line, lineWidth: 1))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("剪贴板设置")
            .accessibilityLabel("剪贴板设置")
        }
    }

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 5) {
                filterButton("全部", kind: nil, symbol: "square.grid.2x2")
                ForEach([ClipboardEntry.Kind.text, .image, .gif, .video, .files], id: \.self) { kind in
                    filterButton(kind.title, kind: kind, symbol: kind.symbol)
                }
            }
            .padding(.vertical, 1)
        }
    }

    @ViewBuilder
    private var content: some View {
        if history.filteredEntries.isEmpty {
            VStack(spacing: 10) {
                Image(systemName: history.search.isEmpty ? "doc.on.clipboard" : "magnifyingglass")
                    .font(.system(size: 24, weight: .light))
                    .foregroundStyle(Palette.muted)
                Text(history.search.isEmpty ? "复制后，在这里找回内容" : "没有匹配的内容")
                    .font(.system(size: 13, weight: .medium))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Palette.panel.opacity(0.6), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Palette.line))
        } else {
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(history.filteredEntries) { entry in
                            row(entry).id(entry.id)
                        }
                    }
                    .padding(1)
                }
                .onChange(of: history.selectedID) { _, id in
                    if let id { reader.scrollTo(id) }
                }
            }
        }
    }

    private func filterButton(_ title: String, kind: ClipboardEntry.Kind?, symbol: String) -> some View {
        let selected = history.filter == kind
        return Button {
            history.filter = kind
        } label: {
            HStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.system(size: 9, weight: .semibold))
                Text(L(title))
                    .font(.system(size: 10, weight: .medium))
                Text("\(entryCount(for: kind))")
                    .font(.system(size: 9, weight: .medium, design: .rounded))
                    .foregroundStyle(selected ? .white.opacity(0.75) : Palette.muted)
            }
            .foregroundStyle(selected ? .white : Palette.ink)
            .padding(.horizontal, 9)
            .frame(height: 27)
            .background(selected ? Palette.accent : Palette.controlBg, in: Capsule())
            .overlay(Capsule().stroke(selected ? Palette.accent : Palette.line, lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L(title))
        .accessibilityValue("\(entryCount(for: kind))")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func row(_ entry: ClipboardEntry) -> some View {
        let selected = history.selectedID == entry.id
        return HStack(spacing: 10) {
            Group {
                if let image = history.preview(entry) {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFit()
                        .padding(3)
                } else {
                    Image(systemName: entry.kind.symbol)
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(Palette.muted)
                }
            }
            .frame(width: 64, height: 48)
            .background(Palette.inputBg, in: RoundedRectangle(cornerRadius: 6.5, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 6.5, style: .continuous).stroke(Palette.line, lineWidth: 1))

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 7) {
                    Text(entry.kind.title)
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(Palette.accent)
                    Spacer()
                    Text(entry.createdAt.formatted(.dateTime.month().day().hour().minute()))
                        .font(.system(size: 9.5))
                        .foregroundStyle(Palette.muted)
                }
                Text(entry.summary)
                    .font(.system(size: 12))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button { onCopy(entry) } label: {
                Image(systemName: history.isImagePickerMode ? "checkmark" : "doc.on.doc")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(selected ? Palette.accent : Palette.muted)
                    .frame(width: 28, height: 28)
                    .background(Palette.controlBg, in: Circle())
                    .overlay(Circle().stroke(selected ? Palette.accent.opacity(0.4) : Palette.line))
            }
            .buttonStyle(.plain)
            .help(history.isImagePickerMode ? "选择此图片" : "复制此内容")
            .accessibilityLabel(history.isImagePickerMode ? "选择此图片" : "复制此内容")
        }
        .padding(8)
        .contentShape(RoundedRectangle(cornerRadius: 9))
        .background(selected ? Palette.accentSoft : Palette.panel,
                    in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous)
            .stroke(selected ? Palette.accent.opacity(0.45) : Palette.line,
                    lineWidth: selected ? 1.2 : 1))
        .onTapGesture(count: 2) { onCopy(entry) }
        .onTapGesture {
            history.selectedID = entry.id
            if history.isImagePickerMode {
                onCopy(entry)
            }
        }
        .contextMenu {
            Button(history.isImagePickerMode ? "选择图片" : "复制") { onCopy(entry) }
            Divider()
            Button("删除", role: .destructive) { history.remove(entry) }
        }
    }

    private func entryCount(for kind: ClipboardEntry.Kind?) -> Int {
        guard let kind else { return history.entries.count }
        return history.entries.filter { $0.kind == kind }.count
    }
}
