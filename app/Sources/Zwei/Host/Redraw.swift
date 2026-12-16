import AppKit

enum Redraw {
    private static var menus: Set<String> = []
    private static var stage = false
    private static var tree = false
    private static var queued = false

    static func request(menu: String?, tree t: Bool) {
        if let menu { menus.insert(menu) } else { stage = true }
        if t { tree = true }
        guard !queued else { return }
        queued = true
        DispatchQueue.main.async {
            queued = false
            let (m, s, t) = (menus, stage, tree)
            menus = []
            stage = false
            tree = false
            m.forEach { MenuBar.shared.redraw($0) }
            if s {
                if t { Launcher.shared.stage.render() }
                Launcher.shared.stage.repaint()
                MenuBar.shared.repaint(tree: t)
            }
        }
    }
}
