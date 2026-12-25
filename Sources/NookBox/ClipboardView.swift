import SwiftUI

struct ClipboardView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var history: ClipboardHistory
    let onCopy: (ClipboardEntry) -> Void
    let onCopyText: (String) -> Void
    let onClose: () -> Void
    @StoredState private var confirmsClear = false
    @StoredState private var generatedValues: [RandomDataType: String] = [:]
    @StoredState private var customValues: [UUID: String] = [:]
    @StoredState private var hoveredEntryID: UUID?
    @FocusState private var searchFocused: Bool

    var body: some View {
        VStack(spacing: 12) {
            header
            sectionBar
            if history.section == .history {
                searchField
                filterBar
                content
            } else {
                toolsContent
            }
            footer
        }
        .padding(16)
        .frame(minWidth: 520, minHeight: 460)
        .background(Palette.background)
        .foregroundStyle(Palette.ink)
        .tint(Palette.accent)
        .preferredColorScheme(model.appearanceMode.preferredColorScheme)
        .onAppear {
            searchFocused = history.section == .history
            seedGeneratedValues()
        }
        .onChange(of: history.section) { _, section in
            searchFocused = section == .history
            if section == .tools { seedGeneratedValues() }
        }
        .onChange(of: history.search) { _, _ in history.selectedID = history.filteredEntries.first?.id }
        .onChange(of: history.filter) { _, _ in history.selectedID = history.filteredEntries.first?.id }
        .onChange(of: history.filterPinnedOnly) { _, _ in history.selectedID = history.filteredEntries.first?.id }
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
        .background {
            Button("") {
                if history.section == .history,
                   let id = history.selectedID,
                   let entry = history.entries.first(where: { $0.id == id }) {
                    history.togglePin(entry)
                }
            }
            .keyboardShortcut("p", modifiers: .command)
            .opacity(0)
            .frame(width: 0, height: 0)
        }
    }

    private var header: some View {
        HStack(spacing: 11) {
            Image(systemName: "doc.on.clipboard.fill")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Palette.accent)
                .frame(width: 36, height: 36)
                .background(Palette.accentSoft, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 7) {
                    Text("剪贴板")
                        .font(.system(size: 19, weight: .semibold))
                    if history.section == .history {
                        Text("\(history.entries.count) 项")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(Palette.muted)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Palette.ink.opacity(0.045), in: Capsule())
                    }
                }
                Text(history.section == .tools
                     ? L("自定义快捷操作与测试数据 · 一键复制")
                     : (history.monitorsSystem ? "正在记录本机剪贴板" : "系统记录已暂停"))
                    .font(.system(size: 10.5))
                    .foregroundStyle(history.section == .history && !history.monitorsSystem
                                     ? Palette.warning : Palette.muted)
            }
            Spacer()
            Menu {
                Toggle("记录系统剪贴板", isOn: $history.monitorsSystem)
                Divider()
                Button("清空历史…", role: .destructive) { confirmsClear = true }
                    .disabled(history.entries.isEmpty)
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 13, weight: .semibold))
                    .frame(width: 28, height: 28)
                    .background(Palette.panel, in: Circle())
                    .overlay(Circle().stroke(Palette.line))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("剪贴板设置")
            .accessibilityLabel("剪贴板设置")
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Palette.muted)
                    .frame(width: 28, height: 28)
                    .background(Palette.panel, in: Circle())
                    .overlay(Circle().stroke(Palette.line))
                    .contentShape(Circle())
            }
            .buttonStyle(FullHitPlainButtonStyle(cornerRadius: 14))
            .help("关闭 (Esc)")
            .accessibilityLabel("关闭剪贴板")
        }
    }

    private var sectionBar: some View {
        HStack(spacing: 4) {
            ForEach(ClipboardSection.allCases) { section in
                let selected = history.section == section
                Button { history.section = section } label: {
                    HStack(spacing: 5) {
                        Image(systemName: section == .history ? "clock.arrow.circlepath" : "wrench.and.screwdriver")
                            .font(.system(size: 10, weight: .semibold))
                        Text(section.title)
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundStyle(selected ? .white : Palette.ink)
                    .frame(maxWidth: .infinity)
                    .frame(height: 28)
                    .background(selected ? Palette.ink : Color.clear,
                                in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(Palette.panel, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(Palette.line))
    }

    private var searchField: some View {
        InputBoxSurface(cornerRadius: 8, minHeight: 34, horizontalPadding: 10,
                        focused: searchFocused, fillColor: Palette.panel,
                        onTapFocus: { searchFocused = true }) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(searchFocused ? Palette.accent : Palette.muted)
                TextField("搜索文字、内容类型或文件名", text: $history.search)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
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
                Text("⌘F")
                    .font(.system(size: 9, weight: .medium, design: .monospaced))
                    .foregroundStyle(Palette.muted)
                    .padding(.horizontal, 5).padding(.vertical, 2)
                    .background(Palette.ink.opacity(0.05), in: RoundedRectangle(cornerRadius: 4))
            }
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
                Text(history.filterPinnedOnly
                     ? L("点击条目右侧图钉或选中后按 ⌘P 即可置顶")
                     : (isFiltered ? L("试试其他关键词或切换内容类型") : L("文字、图片、GIF、视频和文件都会保存在本机")))
                    .font(.system(size: 10.5))
                    .foregroundStyle(Palette.muted)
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

    private var toolsContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if !model.customQuickActions.isEmpty {
                    HStack {
                        toolsSectionTitle(L("自定义快捷操作"), detail: L("复制当前值，或点刷新换一个"))
                        Spacer()
                    }
                    VStack(spacing: 8) {
                        ForEach(model.customQuickActions) { action in
                            customActionCard(action)
                        }
                    }
                }

                HStack {
                    toolsSectionTitle(L("随机测试数据"), detail: L("复制当前值，或点刷新换一个"))
                    Spacer()
                }
                LazyVGrid(
                    columns: [
                        GridItem(.flexible(), spacing: 8),
                        GridItem(.flexible(), spacing: 8)
                    ],
                    spacing: 8
                ) {
                    ForEach(RandomDataType.allCases) { type in
                        randomDataCard(type)
                    }
                }
            }
            .padding(1)
        }
    }

    private func customActionCard(_ action: CustomQuickAction) -> some View {
        let value = customValues[action.id] ?? model.renderQuickActionTemplate(action.template)
        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 7) {
                Image(systemName: "wand.and.stars")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(Palette.accent)
                    .frame(width: 24, height: 24)
                    .background(Palette.accentSoft, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                Text(action.normalizedTitle)
                    .font(.system(size: 11, weight: .semibold))
                    .lineLimit(1)
                Spacer(minLength: 4)
                toolIconButton("arrow.clockwise", help: L("重新生成")) {
                    customValues[action.id] = model.renderQuickActionTemplate(action.template)
                }
            }
            Text(value)
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(Palette.ink)
                .lineLimit(2)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
            HStack(spacing: 6) {
                Spacer(minLength: 0)
                toolCopyButton(value)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.panel, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(Palette.line))
    }

    private func randomDataCard(_ type: RandomDataType) -> some View {
        let value = generatedValues[type]
        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 7) {
                Image(systemName: type.symbol)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(Palette.accent)
                    .frame(width: 24, height: 24)
                    .background(Palette.accentSoft, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                Text(type.title)
                    .font(.system(size: 11, weight: .semibold))
                Spacer(minLength: 4)
                toolIconButton("arrow.clockwise", help: "换一个\(type.title)") {
                    generatedValues[type] = RandomDataGenerator.generate(type)
                }
            }
            Text(value ?? "点击刷新生成")
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(value == nil ? Palette.muted : Palette.ink)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 6) {
                Spacer(minLength: 0)
                toolCopyButton(value ?? "")
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.panel, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(Palette.line))
    }

    private func toolCopyButton(_ value: String) -> some View {
        Button {
            guard !value.isEmpty else { return }
            onCopyText(value)
        } label: {
            Label(L("复制"), systemImage: "doc.on.doc")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(value.isEmpty ? Palette.muted : .white)
                .padding(.horizontal, 10)
                .frame(height: 25)
                .background(value.isEmpty ? Palette.ink.opacity(0.06) : Palette.accent,
                            in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(FullHitPlainButtonStyle(cornerRadius: 6))
        .disabled(value.isEmpty)
        .help(L("复制当前值"))
        .accessibilityLabel(L("复制"))
    }

    private func toolIconButton(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(Palette.muted)
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
    }

    private func toolsSectionTitle(_ title: String, detail: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
            Text(detail)
                .font(.system(size: 9.5))
                .foregroundStyle(Palette.muted)
        }
    }

    private func seedGeneratedValues() {
        for type in RandomDataType.allCases {
            generatedValues[type] = RandomDataGenerator.generate(type)
        }
        for action in model.customQuickActions where customValues[action.id] == nil {
            customValues[action.id] = model.renderQuickActionTemplate(action.template)
        }
    }

    private var footer: some View {
        VStack(spacing: 6) {
            if history.section == .history {
                HStack(spacing: 7) {
                    keyHint("↑ ↓", label: L("选择"))
                    keyHint("↩", label: L("复制"))
                    keyHint("⌘P", label: L("置顶"))
                    keyHint("Esc", label: L("关闭"))
                    Spacer()
                    if !history.monitorsSystem {
                        Label("记录已暂停", systemImage: "pause.circle")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(Palette.warning)
                    }
                }
            } else {
                HStack(spacing: 7) {
                    keyHint(model.variableNamingHotkey.symbol, label: L("打开启动台"))
                    Spacer()
                    Text("测试数据仅用于开发与演示")
                        .font(.system(size: 9.5))
                        .foregroundStyle(Palette.muted)
                }
            }
            if !history.message.isEmpty {
                Text(history.message)
                    .font(.system(size: 10))
                    .foregroundStyle(Palette.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .lineLimit(2)
            }
        }
        .padding(.horizontal, 2)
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
                    .foregroundStyle(selected ? .white.opacity(0.6) : Palette.muted)
            }
            .foregroundStyle(selected ? .white : Palette.ink)
            .padding(.horizontal, 9)
            .frame(height: 27)
            .background(selected ? Palette.accent : Palette.controlBg, in: Capsule())
            .overlay(Capsule().stroke(selected ? Palette.accent : Palette.line))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("筛选\(title)，\(count) 项")
    }

    private func row(_ entry: ClipboardEntry) -> some View {
        let selected = history.selectedID == entry.id
        let hovered = hoveredEntryID == entry.id
        let pinTint: Color = entry.isPinned ? .white
            : (hovered ? Palette.ink : Palette.muted)
        let pinBackground: Color = entry.isPinned ? Palette.accent
            : (hovered ? Palette.controlHover : Palette.panel)
        let pinBorder: Color = entry.isPinned ? Palette.accent : Palette.line
        return HStack(spacing: 10) {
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
                .background(Palette.background.opacity(0.7), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(Palette.line.opacity(0.9)))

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
            .onTapGesture(count: 2) { onCopy(entry) }
            .onTapGesture { history.selectedID = entry.id }

            HStack(spacing: 6) {
                Button { history.togglePin(entry) } label: {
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

                Button { onCopy(entry) } label: {
                    Image(systemName: "doc.on.doc")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(selected ? Palette.accent : Palette.muted)
                        .frame(width: 32, height: 32)
                        .background(hovered ? Palette.controlHover : Palette.panel, in: Circle())
                        .overlay(Circle().stroke(selected ? Palette.accent.opacity(0.4) : Palette.line))
                        .contentShape(Circle())
                }
                .buttonStyle(FullHitPlainButtonStyle(cornerRadius: 16))
                .help("复制此内容")
                .accessibilityLabel("复制\(entry.kind.title)")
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
        .onHover { hovering in
            hoveredEntryID = hovering ? entry.id : (hoveredEntryID == entry.id ? nil : hoveredEntryID)
        }
        .contextMenu {
            Button(L("复制")) { onCopy(entry) }
            Button(entry.isPinned ? L("取消置顶") : L("置顶")) { history.togglePin(entry) }
            Divider()
            Button(L("删除"), role: .destructive) { history.remove(entry) }
        }
    }

    private func keyHint(_ key: String, label: String) -> some View {
        HStack(spacing: 4) {
            Text(key)
                .font(.system(size: 8, weight: .semibold, design: .monospaced))
                .foregroundStyle(Palette.muted)
                .padding(.horizontal, 5).padding(.vertical, 2)
                .background(Palette.ink.opacity(0.05), in: RoundedRectangle(cornerRadius: 4))
            Text(label)
                .font(.system(size: 9))
                .foregroundStyle(Palette.muted)
        }
    }

    private func entryCount(for kind: ClipboardEntry.Kind?) -> Int {
        guard let kind else { return history.entries.count }
        return history.entries.filter { $0.kind == kind }.count
    }
}
