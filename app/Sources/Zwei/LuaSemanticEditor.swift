import AppKit
import CZwei
import os

private final class LuaAnalysisTicket: Sendable {
    private let state = OSAllocatedUnfairLock(initialState: false)

    func cancel() { state.withLock { $0 = true } }
    var cancelled: Bool { state.withLock { $0 } }
}

private final class LuaSemanticWorker: @unchecked Sendable {
    private struct Stamp: Equatable {
        let modified: Date?
        let size: Int?
        let identity: String?
    }

    let queue = DispatchQueue(label: "zwei.flow.language", qos: .userInitiated)
    private var stamps: [URL: Stamp] = [:]
    private var library: LuaSemanticLibrary?

    private func snapshot(_ types: URL?, ticket: LuaAnalysisTicket) -> [URL: Stamp] {
        let keys: Set<URLResourceKey> = [
            .contentModificationDateKey, .fileSizeKey, .fileResourceIdentifierKey, .isRegularFileKey,
        ]
        guard let types,
            let files = FileManager.default.enumerator(
                at: types, includingPropertiesForKeys: Array(keys),
                options: [.skipsHiddenFiles])
        else { return [:] }
        var result: [URL: Stamp] = [:]
        for case let file as URL in files where file.pathExtension == "lua" {
            if ticket.cancelled { break }
            guard let values = try? file.resourceValues(forKeys: keys), values.isRegularFile == true else { continue }
            result[file] = Stamp(
                modified: values.contentModificationDate, size: values.fileSize,
                identity: values.fileResourceIdentifier.map { String(describing: $0) })
        }
        return result
    }

    func analyze(_ source: String, types: URL?, ticket: LuaAnalysisTicket) -> LuaSemantic? {
        guard !ticket.cancelled else { return nil }
        let next = snapshot(types, ticket: ticket)
        guard !ticket.cancelled else { return nil }
        if library == nil || next != stamps {
            let index = LuaSemanticLibrary(
                files: next.keys.sorted { $0.path < $1.path }, cancelled: { ticket.cancelled })
            guard !ticket.cancelled else { return nil }
            stamps = next
            library = index
        }
        guard let library else { return nil }
        return LuaSemantic.analyze(source, library: library, cancelled: { ticket.cancelled }) { source in
            source.withCString { text in
                guard let error = zwei_lua_syntax(text, source.utf8.count) else { return nil }
                defer { free(error) }
                return String(cString: error)
            }
        }
    }
}

class LuaSemanticTextView: NSTextView {
    var luaTypes: URL? {
        didSet { if luaTypes != oldValue { updateLuaAnalysis() } }
    }

    private static let shared = LuaSemanticWorker()
    private var worker: LuaSemanticWorker { Self.shared }
    private(set) var analysis: LuaSemantic?
    private var pending: (work: DispatchWorkItem, ticket: LuaAnalysisTicket)?
    private var revision = 0
    private var completionRequest: (position: Int, automatic: Bool)?
    private var hasUnderlines = false
    private var help: NSPopover?

    deinit {
        pending?.ticket.cancel()
        pending?.work.cancel()
    }

    func updateLuaAnalysis() {
        revision += 1
        let version = revision
        pending?.ticket.cancel()
        pending?.work.cancel()
        analysis = nil
        completionRequest = nil
        underline([])
        help?.close()
        let source = string
        let types = luaTypes
        let worker = worker
        let ticket = LuaAnalysisTicket()
        let work = DispatchWorkItem { [weak self] in
            guard let result = worker.analyze(source, types: types, ticket: ticket) else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.revision == version, !ticket.cancelled else { return }
                self.pending = nil
                self.analysis = result
                self.underline(result.issues)
                self.analysisDidChange()
                if let request = self.completionRequest,
                    self.selectedRange() == NSRange(location: request.position, length: 0),
                    self.window?.firstResponder === self
                {
                    self.completionRequest = nil
                    self.showCompletions(nil, automatic: request.automatic)
                }
            }
        }
        pending = (work, ticket)
        worker.queue.asyncAfter(deadline: .now() + 0.11, execute: work)
    }

    func analysisDidChange() {}

    func presentCompletions(_ analysis: LuaSemantic, range: NSRange, automatic: Bool) {
        if automatic, analysis.completion(range: range, in: string as NSString).count < 2 { return }
        super.complete(nil)
    }

    override func didChangeText() {
        super.didChangeText()
        updateLuaAnalysis()
    }

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted, pending == nil { updateLuaAnalysis() }
        return accepted
    }

    override func complete(_ sender: Any?) {
        showCompletions(sender, automatic: false)
    }

    func cancelCompletion() { completionRequest = nil }

    func showCompletions(_ sender: Any?, automatic: Bool) {
        guard isEditable, !hasMarkedText(), selectedRanges.count == 1, selectedRange().length == 0 else { return }
        guard let analysis else {
            completionRequest = (selectedRange().location, automatic)
            return
        }
        let range = rangeForUserCompletion
        guard range.location != NSNotFound else { return }
        presentCompletions(analysis, range: range, automatic: automatic)
    }

    override var rangeForUserCompletion: NSRange {
        let selection = selectedRange()
        let source = string as NSString
        guard selection.length == 0, selection.location <= source.length else {
            return NSRange(location: NSNotFound, length: 0)
        }
        var start = selection.location
        while start > 0, LuaLexer.name(source.character(at: start - 1)) { start -= 1 }
        return NSRange(location: start, length: selection.location - start)
    }

    override func completions(
        forPartialWordRange range: NSRange,
        indexOfSelectedItem index: UnsafeMutablePointer<Int>
    ) -> [String]? {
        index.pointee = -1
        return analysis?.completion(range: range, in: string as NSString)
    }

    override func keyDown(with event: NSEvent) {
        if hasMarkedText() { return super.keyDown(with: event) }
        switch event.specialKey {
        case .f8:
            nextIssue(backward: event.modifierFlags.contains(.shift))
        case .f1:
            if let info = analysis?.symbol(at: selectedRange().location) {
                show(info)
            } else {
                super.keyDown(with: event)
            }
        default:
            if event.charactersIgnoringModifiers == " ",
                event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .control
            {
                complete(nil)
            } else {
                super.keyDown(with: event)
            }
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = super.menu(for: event)?.copy() as? NSMenu ?? NSMenu()
        let position = characterIndexForInsertion(at: convert(event.locationInWindow, from: nil))
        if let analysis, !analysis.issues.isEmpty {
            let issues = NSMenu(title: "Lua Diagnostics")
            for issue in analysis.issues {
                let title = "\(analysis.location(issue.range.location))  \(issue.message)"
                let item = issues.addItem(withTitle: title, action: #selector(goToIssue(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = NSValue(range: issue.range)
            }
            if analysis.issuesTruncated {
                let remaining = issues.addItem(
                    withTitle: "Additional diagnostics omitted", action: nil, keyEquivalent: "")
                remaining.isEnabled = false
            }
            let item = NSMenuItem(title: "Lua Diagnostics (\(analysis.issues.count))", action: nil, keyEquivalent: "")
            item.submenu = issues
            menu.insertItem(item, at: 0)
        }
        if analysis?.symbol(at: position) != nil {
            let item = NSMenuItem(title: "Show Symbol Info", action: #selector(showSymbol(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = position
            menu.insertItem(item, at: 0)
        }
        if isEditable {
            let complete = NSMenuItem(title: "Complete Lua", action: #selector(complete(_:)), keyEquivalent: "")
            complete.target = self
            menu.insertItem(complete, at: 0)
        }
        return menu
    }

    @objc private func goToIssue(_ sender: NSMenuItem) {
        guard let range = (sender.representedObject as? NSValue)?.rangeValue,
            analysis?.issues.contains(where: { $0.range == range }) == true
        else { return }
        reveal(range)
    }

    @objc private func showSymbol(_ sender: NSMenuItem) {
        guard let position = sender.representedObject as? Int, let info = analysis?.symbol(at: position) else { return }
        show(info)
    }

    private func nextIssue(backward: Bool) {
        guard let issues = analysis?.issues, !issues.isEmpty else { return }
        let position = selectedRange().location
        let issue =
            backward
            ? (issues.last { $0.range.location < position } ?? issues.last)
            : (issues.first { $0.range.location > position } ?? issues.first)
        if let issue { reveal(issue.range) }
    }

    func reveal(_ range: NSRange) {
        setSelectedRange(range)
        scrollRangeToVisible(range)
    }

    func show(_ info: LuaSemantic.Reference) {
        guard let window else { return }
        let label = NSTextField(wrappingLabelWithString: info.symbol.description(info.name))
        label.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        let content = NSView()
        label.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12),
            label.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -12),
            label.topAnchor.constraint(equalTo: content.topAnchor, constant: 10),
            label.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -10),
        ])
        let width = min(440, max(180, label.intrinsicContentSize.width + 24))
        label.preferredMaxLayoutWidth = width - 24
        let controller = NSViewController()
        controller.view = content
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = controller
        popover.contentSize = NSSize(width: width, height: label.fittingSize.height + 20)
        help?.close()
        help = popover
        let anchor = firstRect(forCharacterRange: info.range, actualRange: nil)
        popover.show(relativeTo: convert(window.convertFromScreen(anchor), from: nil), of: self, preferredEdge: .maxY)
    }

    private func underline(_ issues: [LuaIssue]) {
        guard let layout = layoutManager else { return }
        let length = (string as NSString).length
        guard length > 0 else {
            hasUnderlines = false
            return
        }
        if hasUnderlines {
            let full = NSRange(location: 0, length: length)
            layout.removeTemporaryAttribute(.underlineStyle, forCharacterRange: full)
            layout.removeTemporaryAttribute(.underlineColor, forCharacterRange: full)
        }
        hasUnderlines = !issues.isEmpty
        for issue in issues {
            let start = min(issue.range.location, length - 1)
            let range = NSRange(location: start, length: min(max(1, issue.range.length), length - start))
            layout.addTemporaryAttributes(
                [
                    .underlineStyle: NSUnderlineStyle.single.rawValue | NSUnderlineStyle.patternDot.rawValue,
                    .underlineColor: NSColor.systemRed,
                ], forCharacterRange: range)
        }
    }
}
