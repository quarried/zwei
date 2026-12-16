import Foundation

struct LuaSemantic {
    static let maxSourceLength = 500_000

    struct Binding {
        let name: String
        let symbol: LuaSymbol
        let start: Int
    }
    struct Scope {
        let start: Int
        var end: Int
        var bindings: [Binding] = []
    }
    struct Reference {
        let range: NSRange
        let name: String
        let symbol: LuaSymbol
    }

    let length: Int
    let issues: [LuaIssue]
    let issuesTruncated: Bool
    let lines: [Int]
    let ignored: [NSRange]
    let references: [Reference]
    let scopes: [Scope]
    let receivers: [Int: String]
    let library: LuaSemanticLibrary

    static func analyze(
        _ source: String, library: LuaSemanticLibrary,
        cancelled: @escaping () -> Bool = { false },
        compiler: ((String) -> String?)? = nil
    ) -> LuaSemantic? {
        let length = (source as NSString).length
        guard !cancelled() else { return nil }
        if length > maxSourceLength { return tooLarge(length: length, library: library) }
        let lexer: LuaLexer
        do {
            lexer = try LuaLexer(source, cancelled: cancelled)
        } catch LuaAnalysisStop.tooLarge {
            return cancelled() ? nil : tooLarge(length: length, library: library)
        } catch {
            return nil
        }
        guard !cancelled() else { return nil }
        let message = compiler?(source)
        guard !cancelled() else { return nil }
        var parser = LuaParser(lexer: lexer, library: library)
        return parser.analyze(compilerIssue: message, verified: compiler != nil)
    }

    private static func tooLarge(length: Int, library: LuaSemanticLibrary) -> LuaSemantic {
        LuaSemantic(
            length: length,
            issues: [
                LuaIssue(range: NSRange(location: 0, length: 0), message: "Lua source is too large for live analysis")
            ], issuesTruncated: false, lines: [0], ignored: [], references: [], scopes: [], receivers: [:],
            library: library)
    }

    func location(_ offset: Int) -> String {
        let index = lines.lastIndex(where: { $0 <= offset }) ?? 0
        return "\(index + 1):\(offset - lines[index] + 1)"
    }

    func completion(range: NSRange, in source: NSString) -> [String] {
        candidates(range: range, in: source).map(\.0)
    }

    func candidates(range: NSRange, in source: NSString, limit: Int = 100) -> [(String, LuaSymbol)] {
        let end = NSMaxRange(range)
        guard !scopes.isEmpty, end <= length, end <= source.length,
            !ignored.contains(where: { $0.location < end && end <= NSMaxRange($0) })
        else { return [] }
        let prefix = source.substring(with: range)
        let candidates: [String: LuaSymbol]
        var previous = range.location
        while previous > 0, [9, 32].contains(source.character(at: previous - 1)) { previous -= 1 }
        if let receiver = receivers[range.location] ?? receivers[previous] {
            let members = receiver == "_G" ? library.globals : library.members[receiver] ?? [:]
            let method = previous > 0 && source.character(at: previous - 1) == 58
            candidates = method ? members.filter { $0.value.type == "function" } : members
        } else {
            if previous > 0, [46, 58].contains(source.character(at: previous - 1)) { return [] }
            var visible = library.globals
            for scope in scopes where scope.start <= end && end < scope.end {
                for binding in scope.bindings where binding.start <= end && binding.start <= range.location {
                    visible[binding.name] = binding.symbol
                }
            }
            for word in LuaLexer.keywords { visible[word] = LuaSymbol(type: "keyword") }
            candidates = visible
        }
        return candidates.filter { $0.key.hasPrefix(prefix) && $0.key != prefix }
            .sorted { $0.key < $1.key }.prefix(limit).map { ($0.key, $0.value) }
    }

    func symbol(at offset: Int) -> Reference? {
        references.last { NSLocationInRange(offset, $0.range) }
            ?? references.last { NSMaxRange($0.range) == offset }
    }
}

private struct LuaParser {
    struct Expr {
        var symbol = LuaSymbol()
        var literal: String? = nil
        var target: Target? = nil
        var call = false
        var values: [String] = []
    }

    enum Target {
        case variable(LuaToken)
        case field(String, LuaToken)
    }

    static let binary: [String: (Int, String)] = [
        "or": (1, "any"), "and": (2, "any"),
        "<": (3, "boolean"), ">": (3, "boolean"), "<=": (3, "boolean"), ">=": (3, "boolean"),
        "==": (3, "boolean"), "~=": (3, "boolean"),
        "|": (4, "number"), "~": (5, "number"), "&": (6, "number"), "<<": (7, "number"), ">>": (7, "number"),
        "..": (8, "string"), "+": (9, "number"), "-": (9, "number"),
        "*": (10, "number"), "/": (10, "number"), "//": (10, "number"), "%": (10, "number"), "^": (12, "number"),
    ]
    static let endings: Set<String> = ["end", "else", "elseif", "until"]
    static let statementStarts: Set<String> = [
        "local", "return", "if", "while", "repeat", "for", "do", "break", "goto",
    ]

    let lexer: LuaLexer
    var library: LuaSemanticLibrary
    var issues = LuaIssues()
    var references: [LuaSemantic.Reference] = []
    var receivers: [Int: String] = [:]
    var scopes: [LuaSemantic.Scope] = []
    var visible: [[String: LuaSymbol]] = []
    var stack: [Int] = []
    var functionReturns: [[String]] = []
    var i = 0
    var depth = 0

    var token: LuaToken { lexer.tokens[i] }
    var previous: LuaToken { lexer.tokens[max(0, i - 1)] }
    var eof: Bool { token.kind == .eof }

    mutating func analyze(compilerIssue: String?, verified: Bool) -> LuaSemantic? {
        issues = lexer.issues
        enter(0)
        block([])
        leave(lexer.text.count + 1)
        guard !lexer.cancelled() else { return nil }
        if verified {
            if let compilerIssue { includeCompilerIssue(compilerIssue) } else { issues = LuaIssues() }
        }
        let sorted = issues.items.sorted { a, b in
            a.range.location == b.range.location ? a.range.length < b.range.length : a.range.location < b.range.location
        }
        let ignored = lexer.comments + lexer.tokens.filter { $0.kind == .string }.map(\.range)
        guard !lexer.cancelled() else { return nil }
        return LuaSemantic(
            length: lexer.text.count, issues: sorted, issuesTruncated: issues.truncated, lines: lexer.lines,
            ignored: ignored,
            references: references, scopes: scopes, receivers: receivers, library: library)
    }

    mutating func includeCompilerIssue(_ message: String) {
        let parts = message.split(separator: ":", maxSplits: 2)
        guard parts.count == 3, let line = Int(parts[1]), line > 0, line <= lexer.lines.count else { return }
        let lower = lexer.lines[line - 1]
        let upper = line < lexer.lines.count ? lexer.lines[line] : lexer.text.count + 1
        let description = parts[2].trimmingCharacters(in: .whitespaces)
        let near = description.range(of: " near '", options: .backwards).map {
            String(description[$0.upperBound...].dropLast())
        }
        let token = lexer.tokens.first { t in
            guard t.line == line - 1 else { return false }
            return near == nil || near == t.text || (near == "<eof>" && t.kind == .eof)
        }
        let previousLine = line > 1 ? lexer.lines[line - 2] : lower
        let anchored =
            token.map { t in
                Self.statementStarts.contains(t.text) && lexer.tokens.first { $0.line == line - 1 }?.start == t.start
            } ?? false
        let opener =
            anchored
            ? issues.items.lastIndex {
                previousLine <= $0.range.location && $0.range.location < lower && $0.message == "Expected an expression"
            } : nil
        if let i = opener ?? issues.items.firstIndex(where: { lower <= $0.range.location && $0.range.location < upper })
        {
            let issue = issues.items[i]
            issues.replace(
                i,
                with: LuaIssue(
                    range: opener == nil ? token?.range ?? issue.range : issue.range,
                    message: description))
        } else {
            issues.add(
                LuaIssue(range: token?.range ?? NSRange(location: lower, length: 0), message: description),
                compiler: true)
        }
    }

    @discardableResult mutating func take() -> LuaToken {
        if i.isMultiple(of: 128), lexer.cancelled() { i = lexer.tokens.count - 1 }
        let result = token
        if !eof { i += 1 }
        return result
    }

    @discardableResult mutating func eat(_ text: String) -> Bool {
        guard token.kind != .string, token.text == text else { return false }
        take()
        return true
    }

    mutating func problem(_ text: String, at whereToken: LuaToken? = nil) {
        let t = whereToken ?? token
        if issues.items.last?.range != t.range {
            issues.add(LuaIssue(range: t.range, message: text))
        }
    }

    mutating func expect(_ text: String) {
        if !eat(text) { problem("Expected ‘" + text + "’") }
    }

    mutating func name() -> LuaToken? {
        if token.kind == .name { return take() }
        problem("Expected a name")
        return nil
    }

    mutating func enter(_ start: Int) {
        stack.append(scopes.count)
        scopes.append(LuaSemantic.Scope(start: start, end: Int.max))
        visible.append([:])
    }

    mutating func leave(_ end: Int) {
        if let index = stack.popLast() { scopes[index].end = end }
    }

    mutating func reference(_ t: LuaToken, _ symbol: LuaSymbol) {
        references.append(LuaSemantic.Reference(range: t.range, name: t.text, symbol: symbol))
    }

    func boundSymbol(_ name: String) -> LuaSymbol? {
        for index in stack.reversed() {
            if let local = visible[index][name] { return local }
        }
        return nil
    }

    mutating func bind(_ t: LuaToken, _ value: LuaSymbol, from start: Int, into index: Int? = nil) {
        guard let index = index ?? stack.last else { return }
        reference(t, value)
        scopes[index].bindings.append(LuaSemantic.Binding(name: t.text, symbol: value, start: start))
        visible[index][t.text] = value
    }

    func annotations(before line: Int) -> [String] {
        var index = line - 1
        var found: [String] = []
        while found.count < 128, let annotation = lexer.annotations[index] {
            found.append(annotation)
            index -= 1
        }
        return found
    }

    mutating func block(_ stops: Set<String>) {
        while !eof, token.kind == .string || !stops.contains(token.text) {
            let before = i
            statement()
            if i == before { take() }
        }
    }

    mutating func nested(_ stops: Set<String>) {
        enter(previous.end)
        block(stops)
        leave(eof ? token.end + 1 : token.start)
    }

    mutating func statement() {
        let first = token
        if depth >= 96 {
            problem("Lua block or expression is too deeply nested")
            take()
            return
        }
        depth += 1
        defer { depth -= 1 }
        if token.kind == .string {
            problem("Expected a Lua statement")
            take()
            return
        }
        switch first.text {
        case ";": take()
        case "local":
            take()
            if eat("function"), let id = name() {
                bind(id, LuaSymbol(type: "function"), from: id.end)
                let fn = function(at: first.line)
                bind(id, fn, from: previous.end)
            } else if previous.text != "function" {
                var names: [LuaToken] = []
                repeat {
                    if let id = name() { names.append(id) }
                    if eat("<") {
                        if let attribute = name(), !["const", "close"].contains(attribute.text) {
                            problem("Unknown local attribute", at: attribute)
                        }
                        expect(">")
                    }
                } while eat(",")
                let values = eat("=") ? expressions() : []
                let types = annotations(before: first.line).first { $0.hasPrefix("type ") }?.dropFirst(5)
                let declared = types.map { LuaSemanticLibrary.splitTypes(String($0)) } ?? []
                for (index, id) in names.enumerated() {
                    if index.isMultiple(of: 128), lexer.cancelled() { return }
                    var value = inferred(at: index, from: values)
                    if index < declared.count { value = library.annotated(declared[index]) }
                    bind(id, value, from: previous.end)
                }
            }
        case "function":
            take()
            if let id = name() {
                var owner = (boundSymbol(id.text) ?? library.globals[id.text])?.type ?? "any"
                var target = Target.variable(id)
                var method = false
                while token.text == "." || token.text == ":" {
                    method = eat(":")
                    if !method { take() }
                    guard let field = name() else { break }
                    target = .field(owner, field)
                    if method { break }
                    owner = library.members[owner]?[field.text]?.type ?? "any"
                }
                let fn = function(at: first.line, selfType: method ? owner : nil)
                assign(target, fn)
            }
        case "if":
            take()
            _ = expression()
            expect("then")
            nested(Self.endings)
            while eat("elseif") {
                _ = expression()
                expect("then")
                nested(Self.endings)
            }
            if eat("else") { nested(["end"]) }
            expect("end")
        case "do":
            take()
            nested(["end"])
            expect("end")
        case "while":
            take()
            _ = expression()
            expect("do")
            nested(["end"])
            expect("end")
        case "repeat":
            take()
            enter(first.end)
            block(["until", "end"])
            expect("until")
            _ = expression()
            leave(eof ? token.end + 1 : token.start)
        case "for":
            take()
            var names: [LuaToken] = []
            repeat { if let id = name() { names.append(id) } } while eat(",")
            let numeric = eat("=")
            if !numeric { expect("in") }
            _ = expressions()
            expect("do")
            enter(previous.end)
            for id in names { bind(id, LuaSymbol(type: numeric ? "number" : "any"), from: previous.end) }
            block(["end"])
            leave(eof ? token.end + 1 : token.start)
            expect("end")
        case "return":
            take()
            if !eof, token.text != ";", token.kind == .string || !Self.endings.contains(token.text) {
                let values = expressions()
                if !functionReturns.isEmpty, functionReturns[functionReturns.count - 1].isEmpty {
                    functionReturns[functionReturns.count - 1] = values.map { $0.symbol.type }
                }
            }
            eat(";")
        case "break":
            take()
        case "goto":
            take()
            _ = name()
        case "::":
            take()
            _ = name()
            expect("::")
        default:
            if first.kind == .name || first.text == "(" {
                let firstValue = expression()
                if token.text == "," || token.text == "=" {
                    var targets = [firstValue.target]
                    while eat(",") { targets.append(expression().target) }
                    expect("=")
                    let values = expressions()
                    for (index, target) in targets.enumerated() {
                        if index.isMultiple(of: 128), lexer.cancelled() { return }
                        if let target { assign(target, inferred(at: index, from: values)) }
                    }
                    if targets.contains(where: { $0 == nil }) { problem("Expected an assignment target", at: first) }
                } else if !firstValue.call && previous.text != "." && previous.text != ":" {
                    problem("Expected an assignment or function call", at: first)
                }
            } else {
                if first.kind != .invalid { problem("Unexpected ‘" + first.text + "’") }
                take()
            }
        }
    }

    func inferred(at index: Int, from values: [Expr]) -> LuaSymbol {
        if index < values.count { return values[index].symbol }
        guard let last = values.last else { return LuaSymbol() }
        let extra = index - values.count + 1
        return extra < last.values.count ? LuaSymbol(type: last.values[extra]) : LuaSymbol()
    }

    mutating func assign(_ target: Target, _ value: LuaSymbol) {
        switch target {
        case let .variable(t):
            let scope = stack.reversed().first { visible[$0][t.text] != nil }
            bind(t, value, from: previous.end, into: scope ?? 0)
        case let .field(owner, t):
            reference(t, value)
            if owner.hasPrefix("#") { library.members[owner, default: [:]][t.text] = value }
        }
    }

    mutating func function(at line: Int, selfType: String? = nil, callback: [String] = []) -> LuaSymbol {
        let ann = annotations(before: line)
        var params: [String: LuaSymbol] = [:]
        for row in ann where row.hasPrefix("param ") {
            let fields = row.dropFirst(6).split(maxSplits: 1, whereSeparator: \.isWhitespace)
            if fields.count == 2 { params[String(fields[0])] = library.annotated(String(fields[1])) }
        }
        expect("(")
        enter(previous.end)
        if let selfType, let index = stack.last {
            let receiver = LuaSymbol(type: selfType)
            scopes[index].bindings.append(.init(name: "self", symbol: receiver, start: previous.end))
            visible[index]["self"] = receiver
        }
        if token.text != ")" {
            var position = 0
            repeat {
                if eat("...") { break }
                if let id = name() {
                    let inferred = position < callback.count ? callback[position] : "any"
                    bind(id, params[id.text] ?? LuaSymbol(type: inferred), from: id.end)
                    position += 1
                }
            } while eat(",")
        }
        expect(")")
        functionReturns.append([])
        block(["end"])
        let inferred = functionReturns.removeLast()
        leave(eof ? token.end + 1 : token.start)
        expect("end")
        let returns = ann.filter { $0.hasPrefix("return ") }.reversed().flatMap {
            LuaSemanticLibrary.splitTypes(String($0.dropFirst(7)))
        }.map { library.annotated($0).type }
        return LuaSymbol(type: "function", returns: returns.isEmpty ? inferred : returns)
    }

    mutating func expressions(callback: [String] = []) -> [Expr] {
        var items = [expression(callback: callback)]
        while eat(",") { items.append(expression()) }
        return items
    }

    mutating func expression(_ min: Int = 1, callback: [String] = []) -> Expr {
        guard depth < 96 else {
            problem("Lua block or expression is too deeply nested")
            take()
            return Expr()
        }
        depth += 1
        defer { depth -= 1 }
        var lhs: Expr
        if token.kind != .string, ["not", "-", "~", "#"].contains(token.text) {
            let op = take()
            _ = expression(11)
            lhs = Expr(symbol: LuaSymbol(type: op.text == "not" ? "boolean" : "number"))
        } else {
            lhs = atom(callback: callback)
        }
        while token.kind != .string, let (precedence, type) = Self.binary[token.text], precedence >= min {
            let op = take()
            let rhs = expression(precedence + (op.text == ".." || op.text == "^" ? 0 : 1))
            let inferred = type == "any" && lhs.symbol.type == rhs.symbol.type ? lhs.symbol.type : type
            lhs = Expr(symbol: LuaSymbol(type: inferred))
        }
        return lhs
    }

    mutating func atom(callback: [String]) -> Expr {
        let first = token
        switch first.kind {
        case .string:
            take()
            return Expr(symbol: LuaSymbol(type: "string"), literal: first.text)
        case .number:
            take()
            return Expr(symbol: LuaSymbol(type: "number"))
        default: break
        }
        if eat("{") { return table(start: first.start, callback: callback) }
        if eat("function") { return Expr(symbol: function(at: first.line, callback: callback)) }
        if eat("true") || eat("false") { return Expr(symbol: LuaSymbol(type: "boolean")) }
        if eat("nil") { return Expr(symbol: LuaSymbol(type: "nil")) }
        if eat("...") { return Expr() }
        var value: Expr
        if eat("(") {
            value = expression(callback: callback)
            expect(")")
            value.target = nil
        } else if first.kind == .name {
            take()
            let symbol = boundSymbol(first.text) ?? library.globals[first.text] ?? LuaSymbol()
            reference(first, symbol)
            value = Expr(symbol: symbol, target: .variable(first))
        } else {
            if first.kind != .invalid {
                let nextStatement = first.line > previous.line && Self.statementStarts.contains(first.text)
                problem("Expected an expression", at: nextStatement ? previous : first)
            }
            if first.kind == .invalid { take() }
            return Expr()
        }
        while !eof {
            if token.kind != .string, token.text == "." || token.text == ":" {
                let separator = take()
                let type = value.symbol.type
                receivers[separator.end] = type
                if token.kind == .name { receivers[token.start] = type }
                guard let member = name() else { break }
                let symbol =
                    (type == "_G" ? library.globals[member.text] : library.members[type]?[member.text]) ?? LuaSymbol()
                reference(member, symbol)
                value = Expr(symbol: symbol, target: .field(type, member))
                if separator.text == ":" {
                    if hasArguments { value = call(value) } else { problem("Expected method arguments") }
                }
            } else if eat("[") {
                let key = expression()
                expect("]")
                let type = value.symbol.type
                if let key = key.literal {
                    value = Expr(symbol: library.members[type]?[key] ?? LuaSymbol())
                } else if type.hasSuffix("[]") {
                    value = Expr(symbol: LuaSymbol(type: String(type.dropLast(2))))
                } else {
                    value = Expr()
                }
            } else if hasArguments {
                value = call(value)
            } else {
                break
            }
        }
        return value
    }

    var hasArguments: Bool { token.kind == .string || token.text == "(" || token.text == "{" }

    mutating func call(_ value: Expr) -> Expr {
        var args: [Expr] = []
        let callback = value.symbol.callbackParameters
        let builtinRequire: Bool
        if case let .variable(t) = value.target, t.text == "require" {
            builtinRequire = boundSymbol(t.text) == nil
        } else {
            builtinRequire = false
        }
        if eat("(") {
            if token.text != ")" || token.kind == .string { args = expressions(callback: callback) }
            expect(")")
        } else if token.kind == .string {
            let arg = take()
            args = [Expr(symbol: LuaSymbol(type: "string"), literal: arg.text)]
        } else if eat("{") {
            args = [table(start: previous.start, callback: callback)]
        }
        var returns = value.symbol.returns
        if builtinRequire, let module = args.first?.literal {
            returns = [library.module(module)]
        }
        return Expr(symbol: LuaSymbol(type: returns.first ?? "any"), call: true, values: returns)
    }

    mutating func table(start: Int, callback: [String]) -> Expr {
        let type = "#\(start)"
        var fields: [String: LuaSymbol] = [:]
        while !eof, token.kind == .string || token.text != "}" {
            if token.kind == .keyword, Self.statementStarts.contains(token.text) || Self.endings.contains(token.text) {
                break
            }
            if eat("[") {
                let key = expression().literal
                expect("]")
                expect("=")
                let value = expression(callback: callback).symbol
                if let key { fields[key] = value }
            } else if token.kind == .name, lexer.tokens[i + 1].text == "=",
                lexer.tokens[i + 1].kind == .punctuation
            {
                let field = take()
                take()
                let value = expression(callback: callback).symbol
                reference(field, value)
                fields[field.text] = value
            } else {
                _ = expression(callback: callback)
            }
            if !eat(",") && !eat(";") { break }
        }
        expect("}")
        library.members[type] = fields
        return Expr(symbol: LuaSymbol(type: type))
    }
}
