import AppKit
import ApplicationServices

enum SwitcherNativeTabs {
    struct Group {
        struct Tab {
            let element: AXUIElement
            let title: String
            var selected = false
        }

        let window: AXUIElement
        let element: AXUIElement
        let tabs: [Tab]

        func match(_ snapshot: Group, at index: Int) -> AXUIElement? {
            guard CFEqual(window, snapshot.window), CFEqual(element, snapshot.element),
                tabs.count == snapshot.tabs.count, tabs.indices.contains(index),
                zip(tabs, snapshot.tabs).allSatisfy({ CFEqual($0.element, $1.element) })
            else { return nil }
            return tabs[index].element
        }
    }

    private static func read(_ element: AXUIElement, _ name: String) -> AnyObject? {
        AXUIElementSetMessagingTimeout(element, 0.15)
        return AX.attr(element, name)
    }

    static func group(
        in window: AXUIElement, attribute: (AXUIElement, String) -> AnyObject? = read
    ) -> Group? {
        let deadline = DispatchTime.now() + .milliseconds(250)
        guard (attribute(window, kAXRoleAttribute) as? String) == kAXWindowRole,
            let children = attribute(window, kAXChildrenAttribute) as? [AXUIElement]
        else { return nil }
        var group: AXUIElement?
        for child in children {
            guard DispatchTime.now() < deadline else { return nil }
            if attribute(child, kAXRoleAttribute) as? String == kAXTabGroupRole {
                guard group == nil else { return nil }
                group = child
            }
        }
        guard let group, DispatchTime.now() < deadline,
            let children = attribute(group, kAXChildrenAttribute) as? [AXUIElement]
        else { return nil }
        var tabs: [Group.Tab] = []
        for child in children {
            guard DispatchTime.now() < deadline else { return nil }
            guard (attribute(child, kAXSubroleAttribute) as? String) == "AXTabButton" else { continue }
            let title = attribute(child, kAXTitleAttribute) as? String ?? ""
            let on = (attribute(child, kAXValueAttribute) as? NSNumber)?.boolValue ?? false
            tabs.append(Group.Tab(element: child, title: title, selected: on))
        }
        guard tabs.count > 1, DispatchTime.now() < deadline else { return nil }
        return Group(window: window, element: group, tabs: tabs)
    }

    static func select(_ index: Int, in snapshot: Group, app: NSRunningApplication) -> Bool {
        guard app.isActive, !app.isTerminated, AXIsProcessTrusted(),
            let current = group(in: snapshot.window), let target = current.match(snapshot, at: index)
        else { return false }
        if current.tabs[index].selected { return true }
        var actions: CFArray?
        guard AXUIElementCopyActionNames(target, &actions) == .success,
            (actions as? [String])?.contains(kAXPressAction) == true, app.isActive
        else { return false }
        return AXUIElementPerformAction(target, kAXPressAction as CFString) == .success
    }
}
