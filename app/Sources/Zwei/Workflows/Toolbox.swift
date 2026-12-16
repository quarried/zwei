import AppKit

private final class ToolboxTable: NSTableView {
    var context: ((Int) -> NSMenu?)?
    var choose: (() -> Bool)?
    var hover: ((Int) -> Void)?
    private var tracking: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let t = NSTrackingArea(
            rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self
        )
        addTrackingArea(t)
        tracking = t
    }

    override func mouseMoved(with e: NSEvent) { hover?(row(at: convert(e.locationInWindow, from: nil))) }
    override func mouseExited(with e: NSEvent) { BlockTip.shared.hide() }
    override func scrollWheel(with e: NSEvent) {
        BlockTip.shared.hide()
        super.scrollWheel(with: e)
    }
    override func mouseDown(with e: NSEvent) {
        BlockTip.shared.hide()
        super.mouseDown(with: e)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        context?(row(at: convert(event.locationInWindow, from: nil)))
    }

    override func keyDown(with event: NSEvent) {
        if Keys.chord(event) == "enter", choose?() == true { return }
        super.keyDown(with: event)
    }
}

final class Toolbox: NSView, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    weak var editor: FlowEditor?
    var entries: [Entry] = [] { didSet { filter() } }
    var groups: [String] = []
    private static let modeKey = "zwei.flows.toolbox.mode"
    private static let categoryKey = "zwei.flows.toolbox.category"
    private static let favoritesKey = "zwei.flows.toolbox.favorites"

    private enum Mode: String { case categories, list }
    private enum Category: Equatable {
        case all, favorites, group(String)

        init(_ saved: String) {
            if saved == "favorites" {
                self = .favorites
            } else if saved.hasPrefix("group:") {
                self = .group(String(saved.dropFirst(6)))
            } else {
                self = .all
            }
        }

        var value: String {
            switch self {
            case .all: return "all"
            case .favorites: return "favorites"
            case let .group(name): return "group:" + name
            }
        }

        var title: String {
            switch self {
            case .all: return "All Blocks"
            case .favorites: return "Favorites"
            case let .group(name): return name
            }
        }
    }

    private var mode = Mode(rawValue: UserDefaults.standard.string(forKey: Toolbox.modeKey) ?? "") ?? .categories
    private var category = Category(UserDefaults.standard.string(forKey: Toolbox.categoryKey) ?? "")
    private var categories: [Category] = []
    private var favorites = Set(UserDefaults.standard.stringArray(forKey: Toolbox.favoritesKey) ?? [])
    private var open: Set<String> = []
    private var pending: (CGPoint, (String, String)?, FWire?)?
    var removing = false {
        didSet {
            guard removing != oldValue else { return }
            content.layer?.backgroundColor = removing ? NSColor.systemRed.withAlphaComponent(0.4).cgColor : nil
            trash.isHidden = !removing
            scroll.isHidden = removing
            search.isHidden = removing
            options.isHidden = removing
            needsLayout = true
            if removing { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
        }
    }
    private let content = NSView()
    private let search = NSSearchField()
    private let options = NSButton(
        image: UI.symbol("line.3.horizontal.decrease", "View Options") ?? NSImage(),
        target: nil, action: nil)
    private let table = ToolboxTable()
    private let scroll = NSScrollView()
    private let empty = NSTextField(labelWithString: "")
    private let trash = NSImageView(image: UI.symbol("trash", "Remove") ?? NSImage())
    private enum Row {
        case group(String)
        case sub(String, String, Int, String)
        case entry(Int, Bool)
    }
    private var rows: [Row] = []
    override init(frame: NSRect) {
        super.init(frame: frame)
        content.wantsLayer = true
        content.layer?.cornerRadius = UI.Radius.card
        content.layer?.cornerCurve = .continuous
        addSubview(content)
        search.placeholderString = "Search Blocks"
        search.controlSize = .large
        search.delegate = self
        options.bezelStyle = .accessoryBarAction
        options.isBordered = false
        options.symbolConfiguration = .init(pointSize: 14, weight: .regular)
        options.contentTintColor = .secondaryLabelColor
        options.target = self
        options.action = #selector(showOptions)
        options.toolTip = "View Options"
        options.setAccessibilityLabel("View Options")
        let col = NSTableColumn(identifier: .init("Workflow Blocks"))
        col.resizingMask = .autoresizingMask
        table.addTableColumn(col)
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.headerView = nil
        table.backgroundColor = .clear
        table.style = .plain
        table.intercellSpacing = NSSize(width: 0, height: 2)
        table.dataSource = self
        table.delegate = self
        table.setAccessibilityLabel("Workflow Blocks")
        scroll.documentView = table
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        scroll.automaticallyAdjustsContentInsets = false
        table.target = self
        table.doubleAction = #selector(add)
        table.action = #selector(clicked)
        table.setDraggingSourceOperationMask(.copy, forLocal: true)
        table.choose = { [weak self] in self?.chooseBlock() ?? false }
        table.context = { [weak self] row in self?.contextMenu(for: row) }
        table.hover = { [weak self] row in self?.tip(row) }
        empty.alignment = .center
        empty.textColor = .secondaryLabelColor
        empty.lineBreakMode = .byTruncatingTail
        trash.symbolConfiguration = .init(pointSize: 32, weight: .medium)
        trash.contentTintColor = .white
        trash.isHidden = true
        for v in [search, options, scroll, empty, trash] as [NSView] { content.addSubview(v) }
        filter()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        content.frame = bounds
        let b = bounds
        search.frame = NSRect(x: 10, y: b.height - 38, width: max(0, b.width - 48), height: 28)
        options.frame = NSRect(x: b.width - 36, y: b.height - 38, width: 28, height: 28)
        let body = NSRect(x: 0, y: 0, width: b.width, height: max(0, b.height - 46))
        scroll.frame = body
        empty.frame = NSRect(
            x: scroll.frame.minX + 5, y: body.midY - 10, width: max(0, scroll.frame.width - 10), height: 20)
        empty.isHidden = removing || !rows.isEmpty
        trash.frame = NSRect(x: b.midX - 28, y: b.midY - 28, width: 56, height: 56)
    }

    func contains(window p: NSPoint) -> Bool {
        guard let sv = superview else { return false }
        return frame.contains(sv.convert(p, from: nil))
    }

    private var activeCategory: Category {
        categories.contains(category) ? category : .all
    }

    func isFavorite(_ entry: Entry) -> Bool { favorites.contains(entry.toolboxID) }

    private func toggleFavorite(_ entry: Entry) {
        if favorites.contains(entry.toolboxID) {
            favorites.remove(entry.toolboxID)
        } else {
            favorites.insert(entry.toolboxID)
        }
        UserDefaults.standard.set(favorites.sorted(), forKey: Self.favoritesKey)
        filter()
    }

    private func setCategory(_ category: Category) {
        self.category = category
        UserDefaults.standard.set(category.value, forKey: Self.categoryKey)
        filter()
    }

    private func filter() {
        let q = search.stringValue.lowercased().split(whereSeparator: \.isWhitespace)
        let previous = rows.indices.contains(table.selectedRow) ? rows[table.selectedRow] : nil
        let selected = previous.flatMap { row -> String? in
            if case let .entry(i, _) = row, entries.indices.contains(i) { return entries[i].toolboxID }
            return nil
        }
        let available = entries.indices.filter {
            let kind = editor?.kinds[entries[$0].kind]
            return pending?.1 == nil || (kind?.trigger != true && kind?.passive != true)
        }
        let availableGroups = Set(available.map { entries[$0].group })
        categories = [.all, .favorites] + groups.filter { availableGroups.contains($0) }.map(Category.group)
        let shown = activeCategory
        let scoped = available.filter {
            switch shown {
            case .all: return true
            case .favorites: return isFavorite(entries[$0])
            case let .group(name): return entries[$0].group == name
            }
        }
        let flat = mode == .list || !q.isEmpty || shown == .favorites
        var out: [Row] = []
        if flat {
            if let first = q.first {
                let prefix = String(first)
                var groups = Array(repeating: [Row](), count: 8)
                for i in scoped where entries[i].matches(q) {
                    let entry = entries[i]
                    var rank = entry.disabled.isEmpty ? 0 : 4
                    if !entry.title.lowercased().hasPrefix(prefix) { rank += 2 }
                    if !entry.sub.isEmpty { rank += 1 }
                    if groups[rank].count < 300 { groups[rank].append(.entry(i, true)) }
                    if groups[0].count == 300 { break }
                }
                for group in groups where out.count < 300 { out.append(contentsOf: group.prefix(300 - out.count)) }
            } else {
                out = scoped.map { .entry($0, true) }
            }
        } else {
            for g in groups {
                let idx = scoped.filter { entries[$0].group == g }
                if idx.isEmpty { continue }
                if shown == .all { out.append(.group(g)) }
                for i in idx where entries[i].sub.isEmpty { out.append(.entry(i, false)) }
                var subs: [String] = []
                for i in idx where !entries[i].sub.isEmpty && !subs.contains(entries[i].sub) {
                    subs.append(entries[i].sub)
                }
                for sub in subs {
                    let acts = idx.filter { entries[$0].sub == sub }
                    let key = [g, sub].joined(separator: "\u{1f}")
                    out.append(.sub(key, sub, acts.count, entries[acts[0]].disabled))
                    if open.contains(key) { out.append(contentsOf: acts.map { .entry($0, false) }) }
                }
            }
        }
        rows = out
        table.reloadData()
        if let selected,
            let row = rows.firstIndex(where: {
                if case let .entry(i, _) = $0 { return entries[i].toolboxID == selected }
                return false
            })
        {
            table.selectRowIndexes([row], byExtendingSelection: false)
        } else {
            table.deselectAll(nil)
        }
        options.contentTintColor = shown == .all ? .secondaryLabelColor : .controlAccentColor
        search.placeholderString = shown == .all ? "Search Blocks" : "Search " + shown.title
        empty.stringValue = shown == .favorites && q.isEmpty ? "No Favorite Blocks" : "No Matching Blocks"
        needsLayout = true
    }

    private func optionItems() -> [[String: Any]] {
        let filter = categories.map { category in
            ["name": category.title, "checked": activeCategory == category] as [String: Any]
        }
        return [
            ["name": "Categories", "checked": mode == .categories],
            ["name": "List", "checked": mode == .list],
            ["separator": true],
            ["name": "Filter by Category", "icon": "symbol:line.3.horizontal.decrease.circle", "children": filter],
        ]
    }

    private func chooseOption(_ path: [Int]) {
        switch path.first {
        case 0, 1:
            mode = path.first == 0 ? .categories : .list
            UserDefaults.standard.set(mode.rawValue, forKey: Self.modeKey)
            filter()
        case 3:
            if path.count == 2, categories.indices.contains(path[1]) { setCategory(categories[path[1]]) }
        default: break
        }
    }

    @objc private func showOptions() {
        Menus.popUp(optionItems(), in: options, at: NSPoint(x: 0, y: 0)) { [weak self] in self?.chooseOption($0) }
    }

    private func contextMenu(for row: Int) -> NSMenu? {
        guard rows.indices.contains(row) else {
            return Menus.build(optionItems()) { [weak self] in self?.chooseOption($0) }
        }
        switch rows[row] {
        case let .group(group):
            return Menus.build([["name": "Show " + group, "icon": "symbol:line.3.horizontal.decrease.circle"]]) {
                [weak self] _ in
                self?.setCategory(.group(group))
            }
        case let .sub(key, name, _, _):
            let title = (open.contains(key) ? "Collapse " : "Expand ") + name
            return Menus.build([["name": title]]) { [weak self] _ in self?.toggle(key) }
        case let .entry(index, _):
            return contextMenu(for: entries[index])
        }
    }

    private func contextMenu(for entry: Entry) -> NSMenu? {
        let favorite = isFavorite(entry)
        return Menus.build([
            ["name": "Add Step", "icon": "symbol:plus", "disabled": entry.disabled],
            [
                "name": favorite ? "Remove from Favorites" : "Add to Favorites",
                "icon": favorite ? "symbol:star.slash" : "symbol:star",
            ],
            ["name": "Copy Block Name", "icon": "symbol:doc.on.doc"],
        ]) { [weak self] path in
            guard let self else { return }
            switch path.first {
            case 0:
                if let live = self.entries.first(where: { $0.toolboxID == entry.toolboxID }) { self.place(live) }
            case 1: self.toggleFavorite(entry)
            case 2:
                NSPasteboard.copy(entry.title)
            default: break
            }
        }
    }

    func controlTextDidChange(_ obj: Notification) { filter() }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
        if sel == #selector(cancelOperation(_:)) {
            pending = nil
            search.stringValue = ""
            filter()
            editor?.window.makeFirstResponder(editor?.canvas)
            return true
        }
        if sel == #selector(moveDown(_:)) || sel == #selector(moveUp(_:)) {
            let down = sel == #selector(moveDown(_:))
            var r = table.selectedRow >= 0 ? table.selectedRow + (down ? 1 : -1) : (down ? 0 : rows.count - 1)
            while rows.indices.contains(r), !selectable(r) { r += down ? 1 : -1 }
            if rows.indices.contains(r) {
                table.selectRowIndexes([r], byExtendingSelection: false)
                table.scrollRowToVisible(r)
            }
            return true
        }
        guard sel == #selector(insertNewline(_:)) else { return false }
        let r =
            table.selectedRow >= 0 && selectable(table.selectedRow)
            ? table.selectedRow : rows.indices.first(where: selectable)
        if let r, case let .entry(i, _) = rows[r] { place(entries[i]) }
        return true
    }

    func cancelQuickAdd() {
        guard pending != nil else { return }
        pending = nil
        filter()
    }

    func quickAdd(at: CGPoint, from: (String, String)?, replacing old: FWire?) {
        window?.makeKey()
        pending = (at, from, old)
        search.stringValue = ""
        filter()
        window?.makeFirstResponder(search)
    }

    @objc private func add() {
        let r = table.clickedRow
        guard rows.indices.contains(r) else { return }
        switch rows[r] {
        case let .entry(i, _): place(entries[i])
        case .sub: break
        default: break
        }
    }

    @objc private func clicked() {
        let r = table.clickedRow
        guard rows.indices.contains(r), case let .sub(key, _, _, _) = rows[r] else { return }
        toggle(key)
    }

    private func toggle(_ sub: String) {
        if open.contains(sub) { open.remove(sub) } else { open.insert(sub) }
        filter()
    }

    private func place(_ e: Entry) {
        guard let editor else { return }
        guard e.disabled.isEmpty else {
            NSSound.beep()
            return
        }
        let c = editor.canvas
        let added: Bool
        if let (at, from, old) = pending {
            added = editor.add(e, at: at, from: from, replacing: old)
        } else {
            let w = c.toWorld(CGPoint(x: c.bounds.midX, y: c.bounds.midY))
            var from: (String, String)?
            if case let .node(id) = c.selected, let n = editor.graph.node(id), let port = editor.ports(n).first {
                from = (id, port)
            }
            let at =
                from.flatMap { editor.graph.node($0.0) }.map { CGPoint(x: $0.pos.x + 280, y: $0.pos.y) }
                ?? CGPoint(x: w.x - FlowCanvas.size.width / 2, y: w.y - FlowCanvas.size.height / 2)
            added = editor.add(e, at: at, from: from)
        }
        guard added else { return }
        pending = nil
        search.stringValue = ""
        filter()
    }

    private func tip(_ r: Int) {
        guard rows.indices.contains(r), case let .entry(i, _) = rows[r], let k = editor?.kinds[entries[i].kind],
            let w = window
        else {
            return BlockTip.shared.hide()
        }
        let e = entries[i]
        let row = table.convert(table.rect(ofRow: r), to: nil)
        BlockTip.shared.show(
            BlockInfo(k, title: e.title, icon: e.icon, group: e.sub.isEmpty ? e.group : e.sub),
            beside: w.convertToScreen(row), from: table)
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        if window?.firstResponder === table || window?.firstResponder === search.currentEditor() {
            tip(table.selectedRow)
        }
    }

    private func selectable(_ r: Int) -> Bool {
        guard rows.indices.contains(r), case let .entry(i, _) = rows[r] else { return false }
        return entries[i].disabled.isEmpty
    }

    private func chooseBlock() -> Bool {
        let row = table.selectedRow
        guard selectable(row), case let .entry(i, _) = rows[row] else { return false }
        place(entries[i])
        return true
    }

    func numberOfRows(in tableView: NSTableView) -> Int {
        rows.count
    }

    func tableView(_ tableView: NSTableView, isGroupRow row: Int) -> Bool {
        if case .group = rows[row] { return true }
        return false
    }
    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        if case .group = rows[row] { return 26 }
        return 28
    }
    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        if selectable(row) { return true }
        if rows.indices.contains(row), case .sub = rows[row] { return true }
        return false
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let cell = NSTableCellView()
        let t = NSTextField(labelWithString: "")
        t.lineBreakMode = .byTruncatingTail
        t.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(t)
        var spec = ""
        var detail = ""
        var dim = false
        switch rows[row] {
        case let .group(g):
            t.stringValue = g
            t.font = .systemFont(ofSize: UI.Size.caption, weight: .semibold)
            t.textColor = .secondaryLabelColor
            NSLayoutConstraint.activate([
                t.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: UI.Space.s),
                t.bottomAnchor.constraint(equalTo: cell.bottomAnchor, constant: -UI.Space.xs),
            ])
            return cell
        case let .sub(key, name, count, reason):
            t.stringValue = name
            t.font = .systemFont(ofSize: UI.Size.body, weight: .medium)
            spec = open.contains(key) ? "chevron.down" : "chevron.right"
            detail = "\(count)"
            dim = !reason.isEmpty
            cell.toolTip = reason.isEmpty ? nil : reason
        case let .entry(i, searching):
            let e = entries[i]
            t.stringValue = e.title
            t.font = .systemFont(ofSize: UI.Size.body)
            spec = e.icon
            if isFavorite(e) { detail = "★" } else if searching { detail = e.sub.isEmpty ? e.group : e.sub }
            dim = !e.disabled.isEmpty
            cell.toolTip = e.disabled.isEmpty ? nil : e.disabled
        }
        if dim { t.textColor = .tertiaryLabelColor }
        let img = NSImageView()
        Icons.resolve(spec, size: 18, fallback: "puzzlepiece") { [weak img] image in
            img?.image = image
            img?.contentTintColor = image?.isTemplate == true ? .secondaryLabelColor : nil
        }
        img.alphaValue = dim ? 0.45 : 1
        img.imageScaling = .scaleProportionallyDown
        img.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(img)
        let d = NSTextField(labelWithString: detail)
        d.font = .systemFont(ofSize: UI.Size.caption)
        d.textColor = .secondaryLabelColor
        d.lineBreakMode = .byTruncatingTail
        d.translatesAutoresizingMaskIntoConstraints = false
        d.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        cell.addSubview(d)
        NSLayoutConstraint.activate([
            img.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: UI.Space.s),
            img.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            img.widthAnchor.constraint(equalToConstant: 18),
            img.heightAnchor.constraint(equalToConstant: 18),
            t.leadingAnchor.constraint(equalTo: img.trailingAnchor, constant: UI.Space.s),
            t.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            d.leadingAnchor.constraint(greaterThanOrEqualTo: t.trailingAnchor, constant: 6),
            d.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -UI.Space.s),
            d.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])
        return cell
    }

    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        guard selectable(row), case let .entry(i, _) = rows[row] else { return nil }
        let item = NSPasteboardItem()
        item.setString("block:" + entries[i].toolboxID, forType: .flowKind)
        return item
    }
}
