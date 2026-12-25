import SwiftUI

struct ClipboardPanelView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var history: ClipboardHistory
    let onCopy: (ClipboardEntry) -> Void
    let onClose: () -> Void
    @StoredState private var confirmsClear = false
    @FocusState private var searchFocused: Bool
    @StoredState private var hoveredEntryID: UUID?
    @StoredState private var hoveredActionEntryID: UUID?
    @StoredState private var previewEntryID: UUID?
    @StoredState private var cachedPreview: (id: UUID, data: ClipboardPreviewData)?
    @StoredState private var previewHovered = false
    @StoredState private var previewShowTask: Task<Void, Never>?
    @StoredState private var previewHideTask: Task<Void, Never>?

    var body: some View {
        VStack(spacing: 12) {
            searchBar
            filterBar
            content
            footer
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
        .onChange(of: history.filterPinnedOnly) { _, _ in
            history.selectedID = history.filteredEntries.first?.id
        }
        .onChange(of: history.filteredEntries.map(\.id)) { _, ids in
            if let id = previewEntryID, !ids.contains(id) { dismissPreview() }
        }
        .onDisappear { dismissPreview() }
        .confirmationDialog("清空剪贴板历史？", isPresented: $confirmsClear) {
            if history.entries.contains(where: \.isPinned) {
                Button(L("仅清空未置顶历史"), role: .destructive) { history.clear(keepPinned: true) }
                Button(L("清空全部（含置顶）"), role: .destructive) { history.clear(keepPinned: false) }
            } else {
                Button("清空历史", role: .destructive) { history.clear(keepPinned: false) }
            }
        } message: {
            Text("系统剪贴板当前内容仍可粘贴。")
        }
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            InputBoxSurface(cornerRadius: 8.5, minHeight: 36, horizontalPadding: 11,
                            focused: searchFocused, onTapFocus: { searchFocused = true }) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(searchFocused ? Palette.accent : Palette.muted)
                    TextField("搜索文字、内容类型或文件名", text: $history.search)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5))
                        .focused($searchFocused)
                    if !history.search.isEmpty {
                        Button { history.search = ""; searchFocused = true } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(Palette.muted)
                                .frame(width: 22, height: 22)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(FullHitPlainButtonStyle(cornerRadius: 5))
                        .accessibilityLabel("清除搜索")
                    }
                }
            }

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
        HorizontalWheelScrollView(showsIndicators: false) {
            HStack(spacing: 5) {
                filterButton("全部", kind: nil, pinnedOnly: false, symbol: "square.grid.2x2")
                filterButton("置顶", kind: nil, pinnedOnly: true, symbol: "pin.fill")
                ForEach([ClipboardEntry.Kind.text, .image, .gif, .video, .files], id: \.self) { kind in
                    filterButton(kind.title, kind: kind, pinnedOnly: false, symbol: kind.symbol)
                }
            }
            .padding(.vertical, 1)
        }
    }

    @ViewBuilder
    private var content: some View {
        if history.filteredEntries.isEmpty {
            let isFiltered = !history.search.isEmpty || history.filter != nil || history.filterPinnedOnly
            VStack(spacing: 10) {
                Image(systemName: history.filterPinnedOnly
                      ? "pin.slash"
                      : (isFiltered ? "magnifyingglass" : "doc.on.clipboard"))
                    .font(.system(size: 24, weight: .light))
                    .foregroundStyle(Palette.muted)
                Text(history.filterPinnedOnly
                     ? L("还没有置顶内容")
                     : (isFiltered ? L("没有匹配的内容") : L("复制后，在这里找回内容")))
                    .font(.system(size: 13, weight: .medium))
                if history.filterPinnedOnly {
                    Text(L("点击条目右侧图钉或选中后按 ⌘P 即可置顶"))
                        .font(.system(size: 10.5))
                        .foregroundStyle(Palette.muted)
                }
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

    private func filterButton(_ title: String, kind: ClipboardEntry.Kind?, pinnedOnly: Bool, symbol: String) -> some View {
        let selected = pinnedOnly ? history.filterPinnedOnly : (!history.filterPinnedOnly && history.filter == kind)
        let count = pinnedOnly ? history.entries.filter(\.isPinned).count : entryCount(for: kind)
        return Button {
            if pinnedOnly {
                history.filterPinnedOnly = true
                history.filter = nil
            } else {
                history.filterPinnedOnly = false
                history.filter = kind
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.system(size: 9, weight: .semibold))
                Text(L(title))
                    .font(.system(size: 10, weight: .medium))
                Text("\(count)")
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
        .accessibilityValue("\(count)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func row(_ entry: ClipboardEntry) -> some View {
        let selected = history.selectedID == entry.id
        let hovered = hoveredEntryID == entry.id
        let pinTint: Color = entry.isPinned ? .white
            : (hovered ? Palette.ink : Palette.muted)
        let pinBackground: Color = entry.isPinned ? Palette.accent
            : (hovered ? Palette.controlHover : Palette.controlBg)
        let pinBorder: Color = entry.isPinned ? Palette.accent : Palette.line
        return HStack(spacing: 10) {
            // Keep single/double-tap gestures strictly on the content area so
            // clicking the trailing Pin / Copy buttons fires immediately without
            // competing with the row's double-click recognizer.
            HStack(spacing: 10) {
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
                    HStack(spacing: 6) {
                        Text(entry.kind.title)
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(Palette.accent)
                        if entry.isPinned {
                            HStack(spacing: 2.5) {
                                Image(systemName: "pin.fill")
                                    .font(.system(size: 7.5, weight: .bold))
                                Text(L("已置顶"))
                                    .font(.system(size: 8.5, weight: .semibold))
                            }
                            .foregroundStyle(Palette.accent)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(Palette.accentSoft, in: Capsule())
                        }
                        Spacer()
                        Text(entry.createdAt.formatted(.dateTime.month().day().hour().minute().locale(AppLanguage.stored.locale)))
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
            }
            .contentShape(Rectangle())
            .onTapGesture(count: 2) {
                dismissPreview()
                onCopy(entry)
            }
            .onTapGesture {
                history.selectedID = entry.id
                if history.isImagePickerMode {
                    dismissPreview()
                    onCopy(entry)
                }
            }

            HStack(spacing: 6) {
                Button {
                    dismissPreview()
                    history.togglePin(entry)
                } label: {
                    Image(systemName: entry.isPinned ? "pin.fill" : "pin")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(pinTint)
                        .frame(width: 32, height: 32)
                        .background(pinBackground, in: Circle())
                        .overlay(Circle().stroke(pinBorder, lineWidth: 1))
                        .contentShape(Circle())
                }
                .buttonStyle(FullHitPlainButtonStyle(cornerRadius: 16))
                .help(entry.isPinned ? "\(L("取消置顶")) (⌘P)" : "\(L("置顶")) (⌘P)")
                .accessibilityLabel(Text(entry.isPinned ? L("取消置顶") : L("置顶")))

                Button {
                    dismissPreview()
                    onCopy(entry)
                } label: {
                    Image(systemName: history.isImagePickerMode ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(selected ? Palette.accent : Palette.muted)
                        .frame(width: 32, height: 32)
                        .background(hovered ? Palette.controlHover : Palette.controlBg, in: Circle())
                        .overlay(Circle().stroke(selected ? Palette.accent.opacity(0.4) : Palette.line))
                        .contentShape(Circle())
                }
                .buttonStyle(FullHitPlainButtonStyle(cornerRadius: 16))
                .help(history.isImagePickerMode ? "选择此图片" : "复制此内容")
                .accessibilityLabel(history.isImagePickerMode ? "选择此图片" : "复制此内容")
            }
            .onHover { inside in
                hoveredActionEntryID = inside ? entry.id : (hoveredActionEntryID == entry.id ? nil : hoveredActionEntryID)
                if inside {
                    dismissPreview()
                }
            }
        }
        .padding(.vertical, 8)
        .padding(.trailing, 8)
        .padding(.leading, entry.isPinned ? 11 : 8)
        .background(
            selected
                ? Palette.accentSoft
                : (hovered ? Palette.hoverSoft : Palette.panel),
            in: RoundedRectangle(cornerRadius: 9, style: .continuous)
        )
        .overlay(alignment: .leading) {
            if entry.isPinned {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(Palette.accent)
                    .frame(width: 3)
                    .padding(.vertical, 8)
                    .padding(.leading, 3)
            }
        }
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous)
            .stroke(selected ? Palette.accent.opacity(0.45) : (entry.isPinned ? Palette.accent.opacity(0.24) : Palette.line),
                    lineWidth: selected ? 1.2 : 1))
        .onHover { hovering in handleRowHover(hovering, entry: entry) }
        .popover(isPresented: previewBinding(for: entry), arrowEdge: .trailing) {
            ClipboardEntryPreview(entry: entry, preview: resolvedPreviewData(for: entry)) { inside in
                previewHovered = inside
                if inside {
                    previewHideTask?.cancel()
                } else {
                    schedulePreviewHide()
                }
            }
        }
        .contextMenu {
            Button(history.isImagePickerMode ? "选择图片" : "复制") { onCopy(entry) }
            Button(entry.isPinned ? L("取消置顶") : L("置顶")) {
                dismissPreview()
                history.togglePin(entry)
            }
            Divider()
            Button("删除", role: .destructive) { removeEntry(entry) }
        }
    }

    private var footer: some View {
        VStack(spacing: 4) {
            HStack(spacing: 8) {
                keyHint("↑↓", L("选择"))
                keyHint("↩", L("复制"))
                keyHint("⌘P", L("置顶"))
                keyHint("Esc", L("关闭"))
                Spacer(minLength: 0)
                if !history.monitorsSystem {
                    Label(L("记录已暂停"), systemImage: "pause.circle")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(Palette.warning)
                }
            }
            if !history.message.isEmpty {
                Text(history.message)
                    .font(.system(size: 10))
                    .foregroundStyle(Palette.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .lineLimit(1)
            }
        }
    }

    private func keyHint(_ key: String, _ label: String) -> some View {
        HStack(spacing: 4) {
            Text(key)
                .font(.system(size: 8, weight: .semibold, design: .monospaced))
                .foregroundStyle(Palette.muted)
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(Palette.ink.opacity(0.05), in: RoundedRectangle(cornerRadius: 4))
            Text(label)
                .font(.system(size: 9))
                .foregroundStyle(Palette.muted)
        }
    }

    private func previewBinding(for entry: ClipboardEntry) -> Binding<Bool> {
        Binding(
            get: { previewEntryID == entry.id },
            set: { shown in
                if !shown && previewEntryID == entry.id {
                    dismissPreview()
                }
            }
        )
    }

    private func resolvedPreviewData(for entry: ClipboardEntry) -> ClipboardPreviewData {
        if let cachedPreview, cachedPreview.id == entry.id {
            return cachedPreview.data
        }
        return history.previewData(for: entry)
    }

    private func handleRowHover(_ hovering: Bool, entry: ClipboardEntry) {
        if hovering {
            hoveredEntryID = entry.id
            previewHideTask?.cancel()
            previewShowTask?.cancel()
            if hoveredActionEntryID == entry.id { return }
            if previewEntryID == entry.id { return }
            previewShowTask = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(380))
                guard !Task.isCancelled,
                      hoveredEntryID == entry.id,
                      hoveredActionEntryID != entry.id else { return }
                let loaded = history.previewData(for: entry)
                guard !Task.isCancelled,
                      hoveredEntryID == entry.id,
                      hoveredActionEntryID != entry.id else { return }
                cachedPreview = (entry.id, loaded)
                previewHovered = false
                previewEntryID = entry.id
            }
        } else {
            if hoveredEntryID == entry.id { hoveredEntryID = nil }
            previewShowTask?.cancel()
            schedulePreviewHide()
        }
    }

    private func schedulePreviewHide() {
        previewHideTask?.cancel()
        previewHideTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled, hoveredEntryID == nil, !previewHovered else { return }
            previewEntryID = nil
            cachedPreview = nil
        }
    }

    private func dismissPreview() {
        previewShowTask?.cancel()
        previewHideTask?.cancel()
        previewEntryID = nil
        cachedPreview = nil
        previewHovered = false
    }

    private func removeEntry(_ entry: ClipboardEntry) {
        if previewEntryID == entry.id { dismissPreview() }
        history.remove(entry)
    }

    private func entryCount(for kind: ClipboardEntry.Kind?) -> Int {
        guard let kind else { return history.entries.count }
        return history.entries.filter { $0.kind == kind }.count
    }
}
