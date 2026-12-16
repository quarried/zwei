import Foundation

struct LuaSymbol {
    var type = "any"
    var returns: [String] = []
    var detail = ""
    var documentation = ""
    var method = false
    var callbackParameters: [String] = []

    func description(_ name: String) -> String {
        let label = detail.isEmpty ? "\(name): \(Self.typeLabel(type))" : detail
        return documentation.isEmpty ? label : "\(label)\n\(documentation)"
    }

    static func typeLabel(_ type: String) -> String {
        if type.hasPrefix("#") { return "table" }
        if type.hasPrefix("@{") { return type.hasSuffix("[]") ? "table[]" : "table" }
        return type
    }
}

struct LuaSemanticLibrary {
    var globals: [String: LuaSymbol] = [:]
    var members: [String: [String: LuaSymbol]] = [:]

    init(files: [URL], cancelled: () -> Bool = { false }) {
        standardLibrary()
        for file in files {
            if cancelled() { return }
            if let text = try? String(contentsOf: file, encoding: .utf8) { read(text, cancelled: cancelled) }
        }
        globals["zwei"] = LuaSymbol(type: "zwei")
        members["zwei", default: [:]]["flow"] = LuaSymbol(type: "zwei.flowlib")
        for port in ["out", "no", "err", "done"] {
            members["zwei.FlowNode", default: [:]][port] =
                LuaSymbol(type: "zwei.FlowPort", documentation: "Workflow output port")
        }
    }

    func module(_ name: String) -> String {
        if name == "zwei.flow" { return "zwei.flowlib" }
        return members[name] != nil ? name : globals[name]?.type ?? "any"
    }

    static func valueType(_ annotation: String) -> String {
        let type = annotation.trimmingCharacters(in: .whitespaces)
        if type.hasPrefix("fun(") { return "function" }
        var depth = 0
        var end = type.endIndex
        for i in type.indices {
            let ch = type[i]
            if "<[({".contains(ch) { depth += 1 }
            if ">])}".contains(ch) { depth -= 1 }
            if depth == 0, ch == "?" || ch == "|" || ch == "," || ch.isWhitespace {
                end = i
                break
            }
        }
        let name = String(type[..<end])
        return name == "integer" ? "number" : name.isEmpty ? "any" : name
    }

    static func splitTypes(_ input: String) -> [String] {
        var parts: [String] = []
        var start = input.startIndex
        var level = 0
        var quote: Character?
        for i in input.indices {
            let ch = input[i]
            if let q = quote {
                if ch == q { quote = nil }
                continue
            }
            if ch == "\"" || ch == "'" {
                quote = ch
            } else if "<[({".contains(ch) {
                level += 1
            } else if ">])}".contains(ch) {
                level -= 1
            } else if ch == ",", level == 0 {
                parts.append(input[start..<i].trimmingCharacters(in: .whitespaces))
                start = input.index(after: i)
            }
        }
        parts.append(input[start...].trimmingCharacters(in: .whitespaces))
        return parts
    }

    mutating func annotated(_ annotation: String, depth: Int = 0) -> LuaSymbol {
        guard depth < 24 else { return LuaSymbol() }
        let type = Self.valueType(annotation)
        if type.hasPrefix("{"), let end = type.lastIndex(of: "}") {
            let shape = String(type[...end])
            let key = "@" + shape
            if members[key] == nil {
                var fields: [String: LuaSymbol] = [:]
                for entry in Self.splitTypes(String(shape.dropFirst().dropLast())) {
                    let parts = entry.split(separator: ":", maxSplits: 1)
                    guard parts.count == 2, !parts[0].hasPrefix("[") else { continue }
                    let name = parts[0].trimmingCharacters(in: CharacterSet(charactersIn: "? "))
                    fields[name] = annotated(String(parts[1]), depth: depth + 1)
                }
                members[key] = fields
            }
            return LuaSymbol(type: key + String(type[type.index(after: end)...]))
        }
        let text = annotation.trimmingCharacters(in: .whitespaces)
        if type == "function", let end = text.firstIndex(of: ")") {
            let suffix = text[text.index(after: end)...].trimmingCharacters(in: .whitespaces)
            let returns = suffix.hasPrefix(":") ? [annotated(String(suffix.dropFirst()), depth: depth + 1).type] : []
            return LuaSymbol(type: type, returns: returns, method: text.hasPrefix("fun(self"))
        }
        return LuaSymbol(type: type)
    }

    private mutating func read(_ source: String, cancelled: () -> Bool) {
        var aliases: [String: String] = [:]
        var currentClass: String?
        var concreteType: String?
        var params: [String: String] = [:]
        var returns: [String] = []
        var docs: [String] = []
        var callback: [String] = []
        for (i, raw) in source.components(separatedBy: .newlines).enumerated() {
            if i.isMultiple(of: 128), cancelled() { return }
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("---@class ") {
                currentClass = line.dropFirst(10).split(whereSeparator: { $0.isWhitespace || $0 == ":" }).first.map(
                    String.init)
                continue
            }
            if line.hasPrefix("---@field ") {
                let parts = line.dropFirst(10).split(maxSplits: 1, whereSeparator: \.isWhitespace)
                if let currentClass, parts.count == 2, !parts[0].hasPrefix("[") {
                    let name = String(parts[0]).replacingOccurrences(of: "?", with: "")
                    var value = annotated(String(parts[1]))
                    value.detail = "\(name): \(parts[1])"
                    members[currentClass, default: [:]][name] = value
                }
                continue
            }
            if line.hasPrefix("---@param ") {
                let parts = line.dropFirst(10).split(maxSplits: 1, whereSeparator: \.isWhitespace)
                if parts.count == 2 {
                    let argument = String(parts[1])
                    params[String(parts[0])] = LuaSymbol.typeLabel(annotated(argument).type)
                    if argument.contains("zwei.FlowCtx"), let begin = argument.range(of: "fun("),
                        let end = argument[begin.upperBound...].firstIndex(of: ")")
                    {
                        callback = Self.splitTypes(String(argument[begin.upperBound..<end])).map { parameter in
                            parameter.split(separator: ":", maxSplits: 1).last.map {
                                Self.valueType(String($0))
                            } ?? "any"
                        }
                    }
                }
                continue
            }
            if line.hasPrefix("---@return ") {
                for annotation in Self.splitTypes(String(line.dropFirst(11))) {
                    returns.append(annotated(annotation).type)
                }
                continue
            }
            if line.hasPrefix("---@type ") {
                concreteType = annotated(String(line.dropFirst(9))).type
                continue
            }
            if line.hasPrefix("---"), !line.hasPrefix("---@") {
                docs.append(line.dropFirst(3).trimmingCharacters(in: .whitespaces))
                continue
            }
            if line.hasPrefix("function "), let open = line.firstIndex(of: "("),
                let close = line[open...].firstIndex(of: ")")
            {
                let name = String(line[line.index(line.startIndex, offsetBy: 9)..<open])
                let args = line[line.index(after: open)..<close].split(separator: ",").map {
                    let arg = $0.trimmingCharacters(in: .whitespaces)
                    return params[arg].map { "\(arg): \($0)" } ?? arg
                }
                let result = returns.isEmpty ? "" : " → " + returns.map(LuaSymbol.typeLabel).joined(separator: ", ")
                let symbol = LuaSymbol(
                    type: "function", returns: returns,
                    detail: "\(name)(\(args.joined(separator: ", ")))\(result)",
                    documentation: docs.joined(separator: "\n"), method: name.contains(":"),
                    callbackParameters: callback)
                if let sep = name.lastIndex(where: { $0 == "." || $0 == ":" }) {
                    let owner = String(name[..<sep])
                    members[aliases[owner] ?? owner, default: [:]][String(name[name.index(after: sep)...])] = symbol
                } else {
                    globals[name] = symbol
                }
            } else if let equal = line.firstIndex(of: "="), let type = concreteType ?? currentClass {
                let name = line[..<equal].trimmingCharacters(in: .whitespaces)
                if name.hasPrefix("local ") {
                    aliases[String(name.dropFirst(6))] = type
                } else if let dot = name.lastIndex(of: ".") {
                    let owner = String(name[..<dot])
                    members[owner, default: [:]][String(name[name.index(after: dot)...])] = LuaSymbol(type: type)
                } else if name == "zwei" {
                    globals[name] = LuaSymbol(type: type)
                }
            } else if line.isEmpty || line.hasPrefix("--") {
                if !line.isEmpty { docs = [] }
                continue
            }
            params = [:]
            returns = []
            concreteType = nil
            currentClass = nil
            docs = []
            callback = []
        }
    }

    private mutating func standardLibrary() {
        let ret = [
            "rawequal": "boolean", "rawlen": "number", "tonumber": "number", "tostring": "string", "type": "string",
        ]
        funcs(nil, LuaLexer.builtins.sorted().map { n in ret[n].map { "\(n):\($0)" } ?? n }.joined(separator: " "))
        for (name, type) in [("_G", "_G"), ("_VERSION", "string"), ("_ENV", "_G")] {
            globals[name] = LuaSymbol(type: type)
        }
        for (name, entries) in [
            (
                "string",
                "byte:number char:string dump:string find:number format:string gmatch:function gsub:string len:number lower:string match:string pack:string packsize:number rep:string reverse:string sub:string unpack upper:string"
            ),
            ("table", "concat:string insert move pack:table remove sort unpack"),
            (
                "math",
                "abs:number acos:number asin:number atan:number ceil:number cos:number deg:number exp:number floor:number fmod:number log:number max:number min:number modf:number rad:number random:number randomseed:number sin:number sqrt:number tan:number tointeger:number type:string ult:boolean"
            ),
            ("utf8", "char:string codes:function codepoint:number len:number offset:number"),
            (
                "os",
                "clock:number date difftime:number execute exit getenv:string remove rename setlocale:string time:number tmpname:string"
            ),
            (
                "io",
                "close flush input:file lines:function open:file output:file popen:file read:string tmpfile:file type:string write:file"
            ),
            ("file", "close flush lines:function read:string seek:number setvbuf write:file"),
            (
                "coroutine",
                "close:boolean create:thread isyieldable:boolean resume:boolean running:thread status:string wrap:function yield"
            ),
            ("package", "loadlib:function searchpath:string"),
            (
                "debug",
                "debug gethook:function getinfo:table getlocal:string getmetatable:table getregistry:table getupvalue:string getuservalue sethook setlocal:string setmetatable setupvalue:string setuservalue traceback:string upvalueid upvaluejoin"
            ),
        ] {
            if name != "file" { globals[name] = LuaSymbol(type: name, documentation: "Lua 5.4 standard library") }
            funcs(name, entries)
        }
        for name in ["huge", "pi", "maxinteger", "mininteger"] { members["math"]?[name] = LuaSymbol(type: "number") }
        members["utf8"]?["charpattern"] = LuaSymbol(type: "string")
        for name in ["stdin", "stdout", "stderr"] { members["io"]?[name] = LuaSymbol(type: "file") }
        for name in ["path", "cpath", "config"] { members["package"]?[name] = LuaSymbol(type: "string") }
        for name in ["loaded", "preload", "searchers"] { members["package"]?[name] = LuaSymbol(type: "table") }
        members["string"]?["sub"]?.detail = "string.sub(s, i, j?) → string"
        members["string"]?["gsub"]?.returns = ["string", "number"]
        members["string"]?["gsub"]?.detail = "string.gsub(s, pattern, replacement, n?) → string, number"
        members["table"]?["insert"]?.detail = "table.insert(list, pos?, value)"
        members["io"]?["open"]?.detail = "io.open(filename, mode?) → file"
    }

    private mutating func funcs(_ owner: String?, _ entries: String) {
        for entry in entries.split(separator: " ") {
            let parts = entry.split(separator: ":")
            let name = String(parts[0])
            let returns = parts.dropFirst().map(String.init)
            let label = owner.map { $0 + "." + name } ?? name
            let result = returns.first.map { " → " + $0 } ?? ""
            let value = LuaSymbol(
                type: "function", returns: returns,
                detail: label + "(…)" + result, documentation: "Lua 5.4 standard library",
                method: owner == "string" || owner == "file")
            if let owner { members[owner, default: [:]][name] = value } else { globals[name] = value }
        }
    }
}
