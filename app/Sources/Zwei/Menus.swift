import AppKit

final class MenuTarget: NSObject {
    let pick: ([Int]) -> Void
    init(_ pick: @escaping ([Int]) -> Void) { self.pick = pick }
    @objc func picked(_ sender: NSMenuItem) {
        if let path = sender.representedObject as? [Int] { pick(path) }
    }
}

private final class ActionMenu: NSMenu, NSMenuDelegate {
    var actionTarget: MenuTarget?
    var close: (() -> Void)?

    func menuDidClose(_ menu: NSMenu) {
        if let close { DispatchQueue.main.async(execute: close) }
        close = nil
    }
}

enum Menus {
    static func build(_ items: [[String: Any]], close: (() -> Void)? = nil, pick: @escaping ([Int]) -> Void) -> NSMenu?
    {
        guard !items.isEmpty else { return nil }
        let menu = fill(items, path: [], target: MenuTarget(pick))
        if let close {
            menu.close = close
            menu.delegate = menu
        }
        return menu
    }

    private static func fill(_ items: [[String: Any]], path: [Int], target: MenuTarget) -> ActionMenu {
        let menu = ActionMenu()
        menu.actionTarget = target
        menu.autoenablesItems = false
        for (i, a) in items.enumerated() {
            if a.bool("separator") {
                menu.addItem(.separator())
                continue
            }
            if !a.str("header").isEmpty {
                menu.addItem(.sectionHeader(title: a.str("header")))
                continue
            }
            let item = NSMenuItem(title: "", action: #selector(MenuTarget.picked(_:)), keyEquivalent: "")
            key(item, Theme.current.shown(a.str("key")))
            item.target = target
            item.representedObject = path + [i]
            let children = a.list("children")
            apply(item, a, fallback: children.isEmpty ? "command" : "folder")
            if !children.isEmpty { item.submenu = fill(children, path: path + [i], target: target) }
            menu.addItem(item)
        }
        return menu
    }

    static func key(_ item: NSMenuItem, _ chord: String) {
        let (mods, key) = Keys.split(chord)
        item.keyEquivalent = key == "enter" && mods.isEmpty ? "" : Keys.equivalent(key)
        item.keyEquivalentModifierMask = Keys.modifiers(mods)
    }

    static func apply(_ item: NSMenuItem, _ a: [String: Any], fallback: String = "") {
        if item.title != a.str("name") { item.title = a.str("name") }
        item.state = a.bool("checked") ? .on : a.bool("mixed") ? .mixed : .off
        let reason = a.str("disabled")
        item.isEnabled = reason.isEmpty && a["enabled"] as? Bool != false
        let sub = a.str("detail").ifEmpty(reason)
        if item.subtitle != (sub.isEmpty ? nil : sub) { item.subtitle = sub.isEmpty ? nil : sub }
        item.badge = a.str("badge").isEmpty ? nil : NSMenuItemBadge(string: a.str("badge"))
        let icon = a.str("icon")
        if icon.isEmpty && fallback.isEmpty {
            item.image = nil
            return
        }
        Icons.resolve(icon, size: 18, fallback: fallback) { [weak item] in item?.image = $0 }
    }

    static func popUp(
        _ items: [[String: Any]], in view: NSView? = nil, at point: NSPoint? = nil,
        pick: @escaping ([Int]) -> Void
    ) {
        guard let menu = build(items, pick: pick) else { return }
        if let view, let point {
            menu.popUp(positioning: nil, at: point, in: view)
        } else {
            menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
        }
    }
}
