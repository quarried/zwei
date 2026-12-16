import CoreGraphics
import Foundation

let permissionDefaults = UserDefaults(suiteName: "net.computatorium.zwei.tests.\(UUID().uuidString)")!
precondition(Permission.shouldWelcome(permissionDefaults))
permissionDefaults.setVolatileDomain(
    [Permission.welcomeKey: true, Permission.screen.promptKey: "first"],
    forName: UserDefaults.argumentDomain)
precondition(!Permission.shouldWelcome(permissionDefaults))
precondition(Permission.screen.wasAsked("first", in: permissionDefaults))
precondition(!Permission.screen.wasAsked("new", in: permissionDefaults))
precondition(!Permission.accessibility.wasAsked("first", in: permissionDefaults))
precondition(
    Permission.allCases.map(\.rawValue) == [
        "accessibility", "screen", "clipboard", "notifications", "calendar",
        "reminders", "contacts", "automation", "folders", "disk",
    ])
for permission in Permission.allCases {
    let info = permission.info
    precondition(!info.title.isEmpty && !info.icon.isEmpty && !info.detail.isEmpty)
    precondition(permission == .notifications || info.pane.hasPrefix("Privacy_"))
}

let search = SwitcherSearch("Ed")
precondition(search.score("Editor") == 27)
precondition(search.score("My Edit")! > search.score("MyEdit")!)
precondition(search.score("Notes") == nil)
precondition(search.score(title: "Editor", name: "Editor", windowOnly: true) == nil)
precondition(search.score(title: "Notes", name: "Editor", windowOnly: false) == search.score("Editor"))
precondition(search.score(title: "TextEdit", name: "Editor", windowOnly: false) == 24)
precondition(SwitcherSearch("é").score("E\u{301}cole") == SwitcherSearch("é").score("École"))
precondition(SwitcherSearch("").score("") == 0)

func window(_ pid: Int, _ id: Int, x: CGFloat = 0, layer: Int = 0, alpha: Double = 1) -> [String: Any] {
    [
        kCGWindowOwnerPID as String: pid, kCGWindowNumber as String: id,
        kCGWindowLayer as String: layer, kCGWindowAlpha as String: alpha,
        kCGWindowBounds as String: CGRect(x: x, y: 0, width: 640, height: 480).dictionaryRepresentation,
    ]
}

let target = window(3, 12)
let covered = [window(1, 17, x: 100), target]
let visible = [window(1, 17, x: -900), window(4, 23, layer: 5), window(2, 14, alpha: 0), target]
precondition(!WindowOrder.raised(3, 12, in: covered))
precondition(!WindowOrder.raised(3, 12, in: [window(3, 11), target]))
precondition(!WindowOrder.raised(3, 12, in: [window(4, 12)]))
precondition(!WindowOrder.raised(3, 12, in: []))
precondition(WindowOrder.raised(3, 12, in: visible))
precondition(WindowOrder.raised(3, 0, in: []))
precondition(WindowOrder.step(0, active: true, raised: false, window: 12) == .raise)
precondition(WindowOrder.step(1, active: false, raised: true, window: 12) == .activate)
precondition(WindowOrder.step(2, active: true, raised: false, window: 12) == .raise)
precondition(WindowOrder.step(3, active: true, raised: true, window: 12) == .success)
precondition(WindowOrder.step(4, active: true, raised: false, window: 12) == .failed)

let parent = ParentView(text: "file", expanded: true, id: "a", index: 0, rowOffset: 4)
precondition(parent.selection(in: [["id": "b"], ["id": "a"]]).index == 1)
precondition(!parent.selection(in: [["id": "b"]]).found)
let page = ActionPage(
    title: "Actions",
    items: [
        ["header": "Share"],
        ["name": "Export", "disabled": "Unavailable", "children": [["name": "PDF", "key": "cmd+p"]]],
        ["separator": true],
        ["name": "Open With", "children": [["name": "Résumé", "key": "cmd+e"]]],
    ], path: [], parent: parent)
precondition(page.rows("").count == 2)
precondition(page.shortcut("cmd+p") == nil)
precondition(page.rows("pdf").first?.str("disabled") == "Unavailable")
precondition(page.rows("open resume").first?.str("id") == "3.0")
precondition(page.shortcut("cmd+e")?.str("id") == "3.0")

func suggestsParameter(_ source: String) -> Bool {
    let doc = LuaSemantic.analyze(source, library: LuaSemanticLibrary(files: []))!
    return doc.completion(range: NSRange(location: doc.length, length: 0), in: source as NSString).contains(
        "argInScope")
}

let function = "local function f(argInScope) "
precondition(suggestsParameter(function))
precondition(!suggestsParameter(function + "end"))
precondition(!suggestsParameter(function + "end\n"))

var nextLine = 0
let rows = Markdown.table(["|a\\|b|`a|b`||", "|---|---|---|", "next"], from: &nextLine)
precondition(rows == [["a|b", "`a|b`", ""]] && nextLine == 2)
nextLine = 0
let ragged = ["|" + String(repeating: "x|", count: 64)] + Array(repeating: "|x|", count: 64)
precondition(Markdown.table(ragged, from: &nextLine) == nil && nextLine == ragged.count)
precondition(Markdown.frontMatter("---\r\nkey: value\r\n---\r\nbody").1 == "body")
precondition(Markdown.frontMatter("---\nkey: value\n----\nbody").0.isEmpty)

let choices: [String: Any] = [
    "data": ["appearance": ["key": "appearance.icons", "values": ["Off": false, "On": true]]]
]
let off = AppearanceChoice(view: choices, item: ["title": "Off"])
precondition(off?.value.base as? Bool == false)
precondition(AppearanceChoice(view: choices, item: nil) == nil)
precondition(AppearanceChoice(view: choices, item: ["title": "Missing"]) == nil)
precondition(
    AppearanceChoice(
        view: ["data": ["appearance": ["key": "launcher.login", "values": ["On": true]]]], item: ["title": "On"]) == nil
)

let files = ["a/one/src/tree/lib", "a/two/src/tree/lib", "a/three/config", "a/other"]
    .map { ["title": "theme", "icon": "folder:/" + $0 + "/theme"] }
let labels = FileBreadcrumbs.labels(files, mode: "automatic")
precondition(Set(labels.values).count == 4)
precondition(labels[0] == "one › … › lib")
precondition(labels[3] == "a › other")
precondition(FileBreadcrumbs.labels([files[0]], mode: "automatic").isEmpty)
precondition(FileBreadcrumbs.labels([files[0]], mode: "always")[0] == "tree › lib")
precondition(FileBreadcrumbs.labels(files, mode: "never").isEmpty)
precondition(FileBreadcrumbs.labels([["title": "x", "icon": "file:/x"]], mode: "always")[0] == "/")
let nested = ["one/x/tree/lib", "two/x/tree/lib", "one/y/tree/lib", "two/y/tree/lib"]
    .map { ["title": "theme", "icon": "file:/src/" + $0 + "/theme"] }
let nestedPaths = FileBreadcrumbs.labels(nested + [nested[0]], mode: "automatic")
precondition(nestedPaths[0] == nestedPaths[4] && Set(nestedPaths.values).count == nested.count)
