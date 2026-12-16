import AppKit

enum Tok: UInt8 {
    case plain, keyword, string, escape, number, comment, doc, docTag, preproc, attr, url, typeDecl, decl, type,
        function,
        constant, variable, tag, heading, emph, strong, code, add, del, hunk, meta, error, warn, info, debug, punct,
        mark
}

struct Span {
    var a: Int32, b: Int32, t: Tok
}

private func set(_ s: String) -> Set<String> { Set(s.split(separator: " ").map(String.init)) }
private func u16(_ s: String) -> [UInt16] { Array(s.utf16) }

struct Str {
    var open: [UInt16], close: [UInt16]
    var esc = true, multi = false, interp: [UInt16]? = nil, tok = Tok.string
    init(
        _ o: String, _ c: String? = nil, esc: Bool = true, multi: Bool = false, interp: String? = nil,
        tok: Tok = .string
    ) {
        open = u16(o)
        close = u16(c ?? o)
        self.esc = esc
        self.multi = multi
        self.interp = interp.map(u16)
        self.tok = tok
    }
}

final class Lang {
    let name: String
    var kw = Set<String>(), consts = Set<String>(), values = Set<String>(), types = Set<String>(),
        builtins = Set<String>()
    var declKw = Set<String>(), typeKw = Set<String>(), keep = Set<String>()
    var line: [[UInt16]] = [], block: [([UInt16], [UInt16])] = [], docLine: [[UInt16]] = [], docBlock: [[UInt16]] = []
    var nest = false, strs: [Str] = [], chars = false, at = Tok.plain, hashAttr = false, preproc = false,
        hashWord = false
    var dollar = false, upper = true, ci = false, extra = Set<UInt16>(), suffix = Set<UInt16>(), macro = false,
        lifetime = false
    var atom = false, regex = false, wsHash = false, jsx = false, lisp = false, prime = false

    init(_ name: String, _ build: (Lang) -> Void) {
        self.name = name
        build(self)
    }

    func comments(
        _ l: [String], _ b: [(String, String)] = [], doc: [String] = [], docBlock: [String] = [], nest: Bool = false
    ) {
        line = l.map(u16)
        block = b.map { (u16($0.0), u16($0.1)) }
        docLine = doc.map(u16)
        self.docBlock = docBlock.map(u16)
        self.nest = nest
    }
}

enum Syntax {
    static let cStrs = [Str("\"")]
    static let cKw =
        "auto break case const continue default do else enum extern for goto if inline register restrict return sizeof static struct switch typedef union volatile while _Alignas _Alignof _Atomic _Generic _Noreturn _Static_assert _Thread_local"
    static let cTypes =
        "void char short int long float double signed unsigned bool _Bool size_t ssize_t ptrdiff_t intptr_t uintptr_t int8_t int16_t int32_t int64_t uint8_t uint16_t uint32_t uint64_t wchar_t FILE va_list"
    static let jsKw =
        "break case catch class const continue debugger default delete do else export extends finally for function if import in instanceof let new return super switch throw try typeof var void while with yield async await of static get set from as"
    static let tsKw =
        " interface type enum implements namespace declare abstract readonly private protected public keyof infer is asserts satisfies module override unique accessor"

    static let langs: [String: Lang] = {
        var all: [Lang] = []
        func add(_ n: String, _ f: (Lang) -> Void) { all.append(Lang(n, f)) }
        add("swift") { l in
            l.kw = set(
                "associatedtype class deinit enum extension fileprivate func import init inout internal let open operator private precedencegroup protocol public rethrows static struct subscript typealias var break case catch continue default defer do else fallthrough for guard if in repeat return throw switch where while as is throws try async await actor nonisolated isolated some any consume borrowing consuming discard macro package lazy weak unowned mutating nonmutating override final required convenience dynamic optional indirect get set willSet didSet sending"
            )
            l.consts = set("true false nil self Self super")
            l.types = set(
                "Int Int8 Int16 Int32 Int64 UInt UInt8 UInt16 UInt32 UInt64 Double Float CGFloat String Bool Character Void Never Any AnyObject"
            )
            l.declKw = set("func let var case")
            l.typeKw = set("class struct enum protocol extension actor typealias associatedtype")
            l.keep = set(
                "static private public internal fileprivate final override mutating lazy weak indirect nonisolated")
            l.comments(["//"], [("/*", "*/")], doc: ["///"], docBlock: ["/**"], nest: true)
            l.strs = [Str("\"\"\"", multi: true, interp: "\\("), Str("\"", interp: "\\(")]
            l.at = .attr
            l.hashWord = true
        }
        add("rust") { l in
            l.kw = set(
                "as async await break const continue crate dyn else enum extern fn for if impl in let loop match mod move mut pub ref return static struct super trait type union unsafe use where while yield macro_rules"
            )
            l.consts = set("true false self Self")
            l.values = set("Some None Ok Err")
            l.types = set("i8 i16 i32 i64 i128 isize u8 u16 u32 u64 u128 usize f32 f64 bool char str")
            l.builtins = set(
                "println print eprintln format vec panic assert assert_eq assert_ne todo unimplemented unreachable write writeln matches"
            )
            l.declKw = set("fn let const static")
            l.typeKw = set("struct enum trait type union mod")
            l.keep = set("mut ref pub unsafe async")
            l.comments(["//"], [("/*", "*/")], doc: ["///", "//!"], docBlock: ["/**", "/*!"], nest: true)
            l.strs = [Str("\"", multi: true)]
            l.hashAttr = true
            l.macro = true
            l.lifetime = true
            l.chars = true
        }
        func cfamily(_ l: Lang, cpp: Bool, objc: Bool) {
            var kw = cKw
            if cpp {
                kw +=
                    " alignas alignof and asm catch class concept consteval constexpr constinit const_cast co_await co_return co_yield decltype delete dynamic_cast explicit export friend mutable namespace new noexcept not operator or private protected public reinterpret_cast requires static_assert static_cast template thread_local throw try typeid typename using virtual xor override final"
            }
            l.kw = set(kw)
            l.consts = set("true false NULL nullptr this" + (objc ? " nil Nil YES NO self super" : ""))
            l.types = set(
                cTypes
                    + (cpp
                        ? " std string vector map set unordered_map unordered_set shared_ptr unique_ptr weak_ptr optional variant array span string_view"
                        : "")
                    + (objc ? " id instancetype SEL BOOL NSInteger NSUInteger CGFloat IMP Class" : ""))
            l.builtins = set(
                "printf fprintf sprintf snprintf malloc calloc realloc free memcpy memset strlen strcmp puts exit abort assert NSLog"
            )
            l.typeKw = set("struct class enum union namespace")
            l.keep = set("const static inline")
            l.comments(["//"], [("/*", "*/")], doc: ["///", "//!"], docBlock: ["/**", "/*!"])
            l.strs = cStrs
            l.chars = true
            l.preproc = true
            if objc { l.at = .keyword }
        }
        add("c") { cfamily($0, cpp: false, objc: false) }
        add("cpp") { cfamily($0, cpp: true, objc: false) }
        add("objc") { cfamily($0, cpp: true, objc: true) }
        add("go") { l in
            l.kw = set(
                "break case chan const continue default defer else fallthrough for func go goto if import interface map package range return select struct switch type var"
            )
            l.consts = set("true false nil iota")
            l.types = set(
                "bool byte complex64 complex128 error float32 float64 int int8 int16 int32 int64 rune string uint uint8 uint16 uint32 uint64 uintptr any comparable"
            )
            l.builtins = set(
                "append cap clear close complex copy delete imag len make max min new panic print println real recover")
            l.declKw = set("func var const")
            l.typeKw = set("type")
            l.comments(["//"], [("/*", "*/")])
            l.strs = [Str("\""), Str("`", esc: false, multi: true)]
            l.chars = true
        }
        func js(_ l: Lang, ts: Bool, jsx: Bool) {
            l.kw = set(jsKw + (ts ? tsKw : ""))
            l.consts = set("true false null undefined this NaN Infinity")
            l.types = ts ? set("string number boolean any unknown never object symbol bigint void") : []
            l.builtins = set(
                "console window document globalThis Math JSON Promise Array Object String Number Boolean Map Set WeakMap WeakSet Symbol Error RegExp Date require module exports process"
            )
            l.declKw = set("function const let var")
            l.typeKw = set("class interface type enum namespace")
            l.keep = set("async export default declare abstract")
            l.comments(["//"], [("/*", "*/")], docBlock: ["/**"])
            l.strs = [Str("\""), Str("'"), Str("`", multi: true, interp: "${")]
            l.at = .attr
            l.regex = true
            l.extra = [36]
            l.jsx = jsx
        }
        add("js") { js($0, ts: false, jsx: false) }
        add("jsx") { js($0, ts: false, jsx: true) }
        add("ts") { js($0, ts: true, jsx: false) }
        add("tsx") { js($0, ts: true, jsx: true) }
        add("java") { l in
            l.kw = set(
                "abstract assert break case catch class continue default do else enum extends final finally for if implements import instanceof interface native new package private protected public return static strictfp super switch synchronized this throw throws transient try volatile while var record sealed permits yield module requires exports opens uses provides with to transitive const goto"
            )
            l.consts = set("true false null this super")
            l.types = set(
                "boolean byte char short int long float double void String Object Integer Long Double Float Boolean Character List Map Set"
            )
            l.typeKw = set("class interface enum record")
            l.keep = set("public private protected static final abstract")
            l.comments(["//"], [("/*", "*/")], docBlock: ["/**"])
            l.strs = [Str("\"\"\"", multi: true), Str("\"")]
            l.chars = true
            l.at = .attr
        }
        add("kotlin") { l in
            l.kw = set(
                "as break class continue do else for fun if in interface is object package return super this throw try typealias typeof val var when while by catch constructor delegate dynamic field file finally get import init param property receiver set setparam value where actual abstract annotation companion const crossinline data enum expect external final infix inline inner internal lateinit noinline open operator out override private protected public reified sealed suspend tailrec vararg"
            )
            l.consts = set("true false null this super it")
            l.types = set(
                "Int Long Short Byte Double Float Boolean Char String Unit Nothing Any Array List Map Set MutableList MutableMap"
            )
            l.declKw = set("fun val var")
            l.typeKw = set("class interface object typealias")
            l.keep = set("private public internal protected override open suspend inline data sealed enum abstract")
            l.comments(["//"], [("/*", "*/")], docBlock: ["/**"], nest: true)
            l.strs = [Str("\"\"\"", esc: false, multi: true, interp: "$"), Str("\"", interp: "$")]
            l.chars = true
            l.at = .attr
        }
        add("scala") { l in
            l.kw = set(
                "abstract case catch class def do else extends final finally for forSome if implicit import lazy match new object override package private protected return sealed super this throw trait try type val var while with yield given using enum then export end extension inline opaque transparent derives"
            )
            l.consts = set("true false null this super")
            l.declKw = set("def val var")
            l.typeKw = set("class trait object type enum")
            l.comments(["//"], [("/*", "*/")], docBlock: ["/**"], nest: true)
            l.strs = [Str("\"\"\"", esc: false, multi: true, interp: "$"), Str("\"", interp: "$")]
            l.chars = true
            l.at = .attr
        }
        add("groovy") { l in
            l.kw = set(
                "abstract as assert break case catch class continue def default do else enum extends final finally for if implements import in instanceof interface new package private protected public return static super switch this throw throws trait try var void while"
            )
            l.consts = set("true false null this")
            l.declKw = set("def")
            l.typeKw = set("class interface enum trait")
            l.comments(["//"], [("/*", "*/")], docBlock: ["/**"])
            l.strs = [
                Str("\"\"\"", multi: true, interp: "$"), Str("'''", multi: true), Str("\"", interp: "$"), Str("'"),
            ]
            l.at = .attr
        }
        add("csharp") { l in
            l.kw = set(
                "abstract as base break case catch checked class const continue default delegate do else enum event explicit extern finally fixed for foreach goto if implicit in interface internal is lock namespace new operator out override params private protected public readonly ref return sealed sizeof stackalloc static struct switch throw try typeof unchecked unsafe using virtual volatile while async await record init with when nameof required file get set add remove value global partial where yield dynamic var notnull unmanaged"
            )
            l.consts = set("true false null this base")
            l.types = set(
                "bool byte sbyte char decimal double float int uint long ulong short ushort object string void nint nuint String Object Task List Dictionary"
            )
            l.typeKw = set("class struct interface enum record namespace delegate")
            l.keep = set("public private protected internal static sealed abstract partial readonly")
            l.comments(["//"], [("/*", "*/")], doc: ["///"])
            l.strs = [Str("\"\"\"", esc: false, multi: true), Str("\"")]
            l.chars = true
            l.preproc = true
        }
        add("dart") { l in
            l.kw = set(
                "abstract as assert async await base break case catch class const continue covariant default deferred do dynamic else enum export extends extension external factory final finally for get hide if implements import in interface is late library mixin new on operator part required rethrow return sealed set show static super switch sync this throw try typedef var void when while with yield"
            )
            l.consts = set("true false null this super")
            l.types = set("int double num String bool List Map Set Future Stream Object Never Iterable Function")
            l.declKw = set("var final const")
            l.typeKw = set("class mixin enum extension typedef")
            l.comments(["//"], [("/*", "*/")], doc: ["///"], docBlock: ["/**"], nest: true)
            l.strs = [
                Str("'''", multi: true, interp: "$"), Str("\"\"\"", multi: true, interp: "$"), Str("\"", interp: "$"),
                Str("'", interp: "$"),
            ]
            l.at = .attr
        }
        add("php") { l in
            l.kw = set(
                "abstract and array as break callable case catch class clone const continue declare default do echo else elseif empty enddeclare endfor endforeach endif endswitch endwhile enum extends final finally fn for foreach function global goto if implements include include_once instanceof insteadof interface isset list match namespace new or print private protected public readonly require require_once return static switch throw trait try unset use var while xor yield"
            )
            l.consts = set("true false null self parent this")
            l.types = set("int float string bool array object mixed void never iterable callable")
            l.declKw = set("function fn const")
            l.typeKw = set("class interface trait enum")
            l.keep = set("public private protected static abstract final")
            l.comments(["//", "#"], [("/*", "*/")], docBlock: ["/**"])
            l.strs = [Str("\"", multi: true, interp: "$"), Str("'", multi: true)]
            l.ci = true
            l.hashAttr = true
            l.dollar = true
        }
        add("python") { l in
            l.kw = set(
                "and as assert async await break class continue def del elif else except finally for from global if import in is lambda nonlocal not or pass raise return try while with yield match case type"
            )
            l.consts = set("True False None self cls")
            l.types = set("int str float bool bytes bytearray list dict set frozenset tuple object complex type")
            l.builtins = set(
                "abs all any ascii bin breakpoint callable chr classmethod compile delattr dir divmod enumerate eval exec filter format getattr globals hasattr hash help hex id input isinstance issubclass iter len locals map max memoryview min next oct open ord pow print property range repr reversed round setattr slice sorted staticmethod sum super vars zip __import__"
            )
            l.declKw = set("def")
            l.typeKw = set("class")
            l.keep = set("async")
            l.comments(["#"])
            l.at = .attr
        }
        add("ruby") { l in
            l.kw = set(
                "BEGIN END alias and begin break case class def defined? do else elsif end ensure for if in module next not or redo rescue retry return super then undef unless until when while yield require require_relative include extend prepend attr_accessor attr_reader attr_writer private protected public raise lambda proc loop module_function"
            )
            l.consts = set("true false nil self __FILE__ __LINE__ __method__")
            l.builtins = set("puts print p pp format sprintf gets")
            l.declKw = set("def")
            l.typeKw = set("class module")
            l.comments(["#"], [("=begin", "=end")])
            l.strs = [Str("\"", multi: true, interp: "#{"), Str("'", multi: true), Str("`", multi: true, interp: "#{")]
            l.at = .variable
            l.atom = true
            l.regex = true
            l.suffix = [63, 33]
            l.dollar = true
        }
        add("lua") { l in
            l.kw = LuaHighlight.keywords
            l.consts = set("true false nil self")
            l.builtins = LuaLexer.builtins
            l.types = LuaLexer.modules
            l.declKw = set("function local")
            l.keep = set("function")
            l.comments(["--"], doc: ["---"])
            l.strs = [Str("\""), Str("'")]
        }
        func sh(_ l: Lang) {
            l.kw = set(
                "if then else elif fi for while until do done case esac in function select time coproc return break continue local export readonly declare typeset unset shift exit trap source alias eval exec set setopt autoload zmodload"
            )
            l.consts = set("true false")
            l.builtins = set(
                "echo printf cd pwd ls cat grep egrep sed awk test read wait kill command builtin type which mkdir rmdir rm cp mv touch chmod chown ln find xargs sort uniq head tail cut tr tee curl wget git brew open sudo make cargo swift npm node python3 python pip env jq tar zip unzip ssh scp rsync docker kubectl print"
            )
            l.declKw = set("function")
            l.comments(["#"])
            l.wsHash = true
            l.dollar = true
            l.upper = false
            l.extra = [45]
            l.strs = [Str("\"", multi: true, interp: "$"), Str("'", esc: false, multi: true)]
        }
        add("shell") { sh($0) }
        add("fish") { l in
            sh(l)
            l.kw = set(
                "and begin break builtin case command continue else end for function if in not or return set switch while argparse emit status"
            )
        }
        add("ocaml") { l in
            l.kw = set(
                "and as assert asr begin class constraint do done downto else end exception external for fun function functor if in include inherit initializer land lazy let lor lsl lsr lxor match method mod module mutable new nonrec object of open or private rec sig struct then to try type val virtual when while with"
            )
            l.consts = set("true false")
            l.types = set("int float string bool char unit list array option ref bytes exn")
            l.declKw = set("let val and")
            l.typeKw = set("type module")
            l.keep = set("rec mutable")
            l.comments([], [("(*", "*)")], docBlock: ["(**"], nest: true)
            l.strs = [Str("\"", multi: true)]
            l.chars = true
            l.prime = true
        }
        add("fsharp") { l in
            l.kw = set(
                "abstract and as assert base begin class default delegate do done downcast downto elif else end exception extern for fun function global if in inherit inline interface internal lazy let match member module mutable namespace new not of open or override private public rec return static struct then to try type upcast use val void when while with yield async task"
            )
            l.consts = set("true false null this")
            l.types = set("int float string bool char unit list array option seq decimal byte")
            l.declKw = set("let val member")
            l.typeKw = set("type module namespace")
            l.keep = set("rec mutable inline private")
            l.comments(["//"], [("(*", "*)")], doc: ["///"], nest: true)
            l.strs = [Str("\"\"\"", esc: false, multi: true), Str("\"", multi: true)]
            l.chars = true
            l.prime = true
        }
        add("haskell") { l in
            l.kw = set(
                "case class data default deriving do else family forall foreign hiding if import in infix infixl infixr instance let mdo module newtype of proc qualified rec then type where as"
            )
            l.consts = set("True False Nothing Just Left Right otherwise")
            l.typeKw = set("data newtype type class instance module")
            l.comments(["--"], [("{-", "-}")], doc: ["-- |", "-- ^"], docBlock: ["{-|"], nest: true)
            l.strs = [Str("\"")]
            l.chars = true
            l.prime = true
        }
        add("elm") { l in
            l.kw = set("as case else exposing if import in let module of port then type alias where")
            l.consts = set("True False Nothing Just")
            l.typeKw = set("type alias module")
            l.comments(["--"], [("{-", "-}")], docBlock: ["{-|"], nest: true)
            l.strs = [Str("\"\"\"", multi: true), Str("\"")]
            l.chars = true
        }
        add("elixir") { l in
            l.kw = set(
                "after alias and case catch cond def defdelegate defexception defguard defguardp defimpl defmacro defmacrop defmodule defoverridable defp defprotocol defstruct do else end fn for if import in not or quote raise receive require rescue try unless unquote use when with"
            )
            l.consts = set("true false nil __MODULE__ __ENV__ __DIR__")
            l.declKw = set("def defp defmacro defmacrop defguard defguardp defdelegate")
            l.typeKw = set("defmodule defprotocol defimpl")
            l.comments(["#"])
            l.strs = [
                Str("\"\"\"", multi: true, interp: "#{", tok: .doc), Str("\"", multi: true, interp: "#{"),
                Str("'''", multi: true), Str("'"),
            ]
            l.at = .attr
            l.atom = true
            l.suffix = [63, 33]
        }
        add("zig") { l in
            l.kw = set(
                "addrspace align allowzero and anyframe anytype asm async await break callconv catch comptime const continue defer else enum errdefer error export extern fn for if inline linksection noalias noinline nosuspend opaque or orelse packed pub resume return struct suspend switch test threadlocal try union unreachable usingnamespace var volatile while"
            )
            l.consts = set("true false null undefined")
            l.types = set(
                "bool f16 f32 f64 f80 f128 usize isize c_int c_uint c_long c_ulong c_char void noreturn type anyerror comptime_int comptime_float anyopaque u8 u16 u32 u64 u128 i8 i16 i32 i64 i128"
            )
            l.declKw = set("fn const var")
            l.keep = set("pub export extern inline")
            l.comments(["//"], doc: ["///", "//!"])
            l.strs = [Str("\"")]
            l.chars = true
            l.at = .function
        }
        add("sql") { l in
            l.kw = set(
                "select from where and or not insert into values update set delete create table drop alter add column index view join left right inner outer full cross on using group by order having limit offset as distinct union all intersect except null is in like ilike between primary key foreign references default exists case when then else end begin commit rollback transaction with recursive returning if replace trigger function procedure return returns language declare constraint unique check cascade asc desc grant revoke database schema temporary temp materialized over partition window rows range natural lateral do nothing conflict truncate explain analyze vacuum pragma"
            )
            l.consts = set("true false null")
            l.types = set(
                "int integer bigint smallint tinyint serial bigserial varchar char character text boolean bool date time timestamp timestamptz interval numeric decimal real float double precision uuid json jsonb blob bytea money"
            )
            l.builtins = set(
                "count sum avg min max coalesce nullif now lower upper length substr substring trim round cast concat date_trunc extract row_number rank dense_rank lag lead"
            )
            l.comments(["--", "#"], [("/*", "*/")])
            l.strs = [
                Str("'", esc: false, multi: true), Str("\"", esc: false, tok: .plain),
                Str("`", esc: false, tok: .plain),
            ]
            l.ci = true
            l.upper = false
        }
        add("r") { l in
            l.kw = set("if else repeat while function for in next break return switch library require")
            l.consts = set("TRUE FALSE NULL NA NA_integer_ NA_real_ NA_character_ Inf NaN T F")
            l.builtins = set(
                "c list vector matrix data.frame print paste paste0 cat length sum mean median sd lapply sapply apply")
            l.comments(["#"])
            l.strs = [Str("\""), Str("'")]
            l.extra = [46]
            l.upper = false
        }
        add("nix") { l in
            l.kw = set("assert else if in inherit let or rec then with import")
            l.consts = set("true false null")
            l.builtins = set(
                "builtins derivation fetchurl fetchTarball fetchGit map toString throw abort baseNameOf dirOf isNull removeAttrs"
            )
            l.comments(["#"], [("/*", "*/")])
            l.strs = [Str("''", multi: true, interp: "${"), Str("\"", multi: true, interp: "${")]
            l.extra = [45, 39]
            l.upper = false
        }
        add("graphql") { l in
            l.kw = set(
                "query mutation subscription fragment on type interface union enum input scalar schema extend directive implements repeatable"
            )
            l.consts = set("true false null")
            l.types = set("Int Float String Boolean ID")
            l.typeKw = set("type interface union enum input scalar fragment")
            l.declKw = set("query mutation subscription")
            l.comments(["#"])
            l.strs = [Str("\"\"\"", multi: true, tok: .doc), Str("\"")]
            l.at = .attr
            l.dollar = true
        }
        add("applescript") { l in
            l.kw = set(
                "about above after against and apart around as aside at back before beginning behind below beneath beside between but by considering contain contains continue copy div does eighth else end equal equals error every exit false fifth first for fourth from front get given global if ignoring in instead into is it its last local me middle mod my ninth not of on onto or out over prop property put ref reference repeat return returning script second set seventh since sixth some tell tenth that the then third through thru timeout times to transaction true try until where while whose with without"
            )
            l.builtins = set(
                "activate quit run launch open close save delete make count exists display dialog notification say do shell log choose"
            )
            l.consts = set("true false missing value me it")
            l.declKw = set("on to")
            l.typeKw = set("script")
            l.types = set("application string text integer real list record date file alias boolean")
            l.comments(["--", "#"], [("(*", "*)")], nest: true)
            l.strs = [Str("\""), Str("«", "»", esc: false)]
            l.ci = true
            l.upper = false
        }
        add("lisp") { l in
            l.kw = set(
                "def defn defn- defun defmacro defvar defparameter defconst defonce fn lambda let let* letfn if when unless cond case do progn loop set! setq setf define define-syntax quote quasiquote var while each for match import use require ns and or not begin"
            )
            l.builtins = set("print println map filter reduce first rest cons car cdr list apply concat str format")
            l.consts = set("nil true false t")
            l.comments([";"], [("#|", "|#")], nest: true)
            l.strs = [Str("\"", multi: true)]
            l.extra = [45, 33, 63, 42, 47, 62, 60, 61, 43, 58]
            l.lisp = true
            l.upper = false
        }
        add("janet") { l in
            l.kw = set(
                "def defn defn- defmacro var fn let if when unless cond case do loop while each for match import use set break"
            )
            l.consts = set("nil true false")
            l.comments(["#"])
            l.strs = [Str("\"", multi: true), Str("`", esc: false, multi: true)]
            l.extra = [45, 33, 63, 42, 47, 62, 60, 61, 43, 58]
            l.lisp = true
            l.upper = false
        }
        add("asm") { l in
            l.kw = set(
                "mov movq movl movb movz movk add adds sub subs mul imul div idiv jmp je jne jz jnz jg jl jge jle ja jb call ret push pop cmp test lea and or xor not neg shl shr sar inc dec nop int syscall svc ldr ldp str stp ldrb strb bl blr br b beq bne blt bgt ble bge cbz cbnz adr adrp"
            )
            l.types = set(
                "rax rbx rcx rdx rsi rdi rbp rsp r8 r9 r10 r11 r12 r13 r14 r15 eax ebx ecx edx esi edi ebp esp al bl cl dl sp lr pc fp xzr wzr"
            )
            l.comments([";", "//", "#"], [("/*", "*/")])
            l.strs = [Str("\""), Str("'")]
            l.upper = false
            l.extra = [46]
            l.ci = true
        }
        add("glsl") { l in
            l.kw = set(
                cKw
                    + " uniform varying attribute in out inout layout fn let var discard precision highp mediump lowp kernel vertex fragment device constant thread threadgroup override loop"
            )
            l.consts = set("true false")
            l.types = set(
                cTypes
                    + " vec2 vec3 vec4 ivec2 ivec3 ivec4 uvec2 uvec3 uvec4 bvec2 mat2 mat3 mat4 sampler2D samplerCube texture2d float2 float3 float4 half half2 half3 half4 float4x4 f32 i32 u32 f16 vec2f vec3f vec4f array ptr atomic"
            )
            l.declKw = set("fn let var")
            l.typeKw = set("struct")
            l.comments(["//"], [("/*", "*/")])
            l.strs = cStrs
            l.preproc = true
            l.at = .attr
        }
        add("typstc") { l in
            l.kw = set("let set show import include if else for in while return break continue and or not as context")
            l.consts = set("none auto true false")
            l.comments(["//"], [("/*", "*/")])
            l.strs = [Str("\"")]
            l.upper = false
            l.extra = [45]
        }
        add("text") { _ in }
        return Dictionary(uniqueKeysWithValues: all.map { ($0.name, $0) })
    }()

    static let special: Set<String> = [
        "json", "yaml", "toml", "ini", "env", "markup", "html", "css", "markdown", "diff", "log", "make",
        "docker", "latex", "typst", "csv",
    ]

    static let titles: [String: String] = [
        "swift": "Swift", "rust": "Rust", "c": "C", "cpp": "C++", "objc": "Objective-C", "go": "Go", "js": "JavaScript",
        "jsx": "JSX",
        "ts": "TypeScript", "tsx": "TSX", "java": "Java", "kotlin": "Kotlin", "scala": "Scala", "groovy": "Groovy",
        "csharp": "C#",
        "dart": "Dart", "php": "PHP", "python": "Python", "ruby": "Ruby", "lua": "Lua", "shell": "Shell",
        "fish": "Fish", "ocaml": "OCaml",
        "fsharp": "F#", "haskell": "Haskell", "elm": "Elm", "elixir": "Elixir", "zig": "Zig", "sql": "SQL", "r": "R",
        "nix": "Nix",
        "graphql": "GraphQL", "applescript": "AppleScript", "lisp": "Lisp", "janet": "Janet", "asm": "Assembly",
        "glsl": "Shader",
        "json": "JSON", "yaml": "YAML", "toml": "TOML", "ini": "Config", "env": "Environment", "markup": "XML",
        "html": "HTML", "css": "CSS",
        "markdown": "Markdown", "diff": "Diff", "log": "Log", "make": "Makefile", "docker": "Dockerfile",
        "latex": "LaTeX", "typst": "Typst",
        "csv": "CSV", "text": "Plain Text",
    ]

    static let byExt: [String: String] = {
        var m: [String: String] = [:]
        let groups: [(String, String)] = [
            ("rust", "rs"), ("c", "c h"), ("cpp", "cc cpp cxx c++ hpp hh hxx ipp tpp inl cu cuh"), ("objc", "m mm"),
            ("swift", "swift swiftinterface"),
            ("go", "go"), ("js", "js mjs cjs"), ("jsx", "jsx"), ("ts", "ts mts cts"), ("tsx", "tsx"), ("java", "java"),
            ("kotlin", "kt kts"),
            ("scala", "scala sc sbt"), ("groovy", "groovy gradle gvy"), ("csharp", "cs csx"), ("dart", "dart"),
            ("php", "php phtml"),
            ("python", "py pyi pyw pyx gyp gypi bzl star"), ("ruby", "rb rake gemspec ru podspec"),
            ("lua", "lua luau rockspec"),
            ("shell", "sh bash zsh ksh command bats"), ("fish", "fish"), ("ocaml", "ml mli mll mly"),
            ("fsharp", "fs fsi fsx"),
            ("haskell", "hs lhs"), ("elm", "elm"), ("elixir", "ex exs heex"), ("zig", "zig zon"),
            ("sql", "sql psql mysql"), ("r", "r rmd"),
            ("nix", "nix"), ("graphql", "graphql gql graphqls"), ("applescript", "applescript"),
            ("lisp", "lisp lsp el scm ss rkt clj cljs cljc edn fnl"),
            ("janet", "janet"), ("asm", "s asm nasm"), ("glsl", "glsl vert frag comp geom wgsl wesl metal hlsl shader"),
            (
                "json",
                "json jsonc json5 jsonl ndjson ipynb webmanifest map har geojson babelrc eslintrc prettierrc xcstrings code-workspace"
            ),
            ("yaml", "yml yaml"), ("toml", "toml"),
            ("ini", "ini cfg conf properties gitconfig editorconfig desktop service inf reg"),
            ("env", "env"),
            (
                "markup",
                "xml plist xib storyboard xsd xsl xslt svg csproj vcxproj resx entitlements xcscheme xcworkspacedata rss atom opml gpx kml dae sdef"
            ),
            ("html", "html htm xhtml vue svelte astro"), ("css", "css scss sass less styl"),
            ("markdown", "md markdown mdx mkd"),
            ("diff", "diff patch rej"), ("log", "log"), ("make", "mk mak make"), ("docker", "dockerfile containerfile"),
            ("latex", "tex sty cls bib ltx dtx"), ("typst", "typ"), ("csv", "csv tsv psv"),
            (
                "text",
                "txt in out text expected stdout stderr rst org adoc asciidoc srt vtt folded l80 lir mir meta changes nfo cmake"
            ),
        ]
        for (lang, exts) in groups { for e in exts.split(separator: " ") { m[String(e)] = lang } }
        return m
    }()

    static let byName: [String: String] = [
        "makefile": "make", "gnumakefile": "make", "justfile": "make", "dockerfile": "docker",
        "containerfile": "docker",
        "rakefile": "ruby", "gemfile": "ruby", "podfile": "ruby", "brewfile": "ruby", "fastfile": "ruby",
        "appfile": "ruby",
        "vagrantfile": "ruby", "procfile": "yaml", "cmakelists.txt": "text", "license": "text", "readme": "markdown",
        "changelog": "markdown",
        ".zshrc": "shell", ".zprofile": "shell", ".zshenv": "shell", ".bashrc": "shell", ".bash_profile": "shell",
        ".profile": "shell",
        ".gitconfig": "ini", ".gitignore": "ini", ".gitattributes": "ini", ".gitmodules": "ini", ".npmrc": "ini",
        ".editorconfig": "ini",
        ".dockerignore": "ini", ".htaccess": "ini", ".env": "env", ".envrc": "shell", "cargo.lock": "toml",
        "flake.lock": "json",
        "package-lock.json": "json", "yarn.lock": "yaml", "pnpm-lock.yaml": "yaml", "go.mod": "text", "go.sum": "text",
        ".swiftlint.yml": "yaml",
        "config.fish": "fish", "pkgbuild": "shell", "apkbuild": "shell", "info.plist": "markup",
        "package.resolved": "json",
    ]

    static let aliases: [String: String] = [
        "javascript": "js", "node": "js", "typescript": "ts", "py": "python", "python3": "python", "rb": "ruby",
        "sh": "shell", "bash": "shell",
        "zsh": "shell", "console": "shell", "shell-session": "shell", "terminal": "shell", "rs": "rust", "c++": "cpp",
        "objective-c": "objc",
        "objectivec": "objc", "golang": "go", "kt": "kotlin", "cs": "csharp", "c#": "csharp", "yml": "yaml",
        "xml": "markup", "plist": "markup",
        "svg": "markup", "md": "markdown", "dockerfile": "docker", "makefile": "make", "tex": "latex", "typ": "typst",
        "patch": "diff",
        "hs": "haskell", "ml": "ocaml", "f#": "fsharp", "ex": "elixir", "exs": "elixir", "gql": "graphql",
        "jsonc": "json", "json5": "json",
        "dotenv": "env", "scss": "css", "sass": "css", "less": "css", "clj": "lisp", "clojure": "lisp",
        "scheme": "lisp", "racket": "lisp",
        "elisp": "lisp", "wgsl": "glsl", "metal": "glsl", "hlsl": "glsl", "plaintext": "text", "txt": "text",
        "conf": "ini", "properties": "ini",
        "vue": "html", "svelte": "html", "apple-script": "applescript", "osascript": "applescript", "text": "text",
    ]

    static func canonical(_ name: String) -> String? {
        let n = name.lowercased()
        if langs[n] != nil || special.contains(n) { return n }
        if let a = aliases[n] { return a }
        return byExt[n]
    }

    static func language(for path: String) -> String? {
        let name = (path as NSString).lastPathComponent.lowercased()
        if let l = byName[name] { return l }
        if name.hasPrefix("dockerfile") || name.hasSuffix(".dockerfile") { return "docker" }
        if name.hasPrefix(".env") { return "env" }
        if name.hasSuffix(".plist.in") || name.hasSuffix(".xml.in") { return "markup" }
        let ext = (name as NSString).pathExtension
        if let l = byExt[ext] { return l }
        if ext.isEmpty, name.hasPrefix(".") {
            return byExt[String(name.dropFirst())] ?? (name.hasSuffix("rc") ? "shell" : nil)
        }
        return nil
    }

    static func sniff(_ head: String) -> String? {
        let t = head.prefix(512)
        if t.hasPrefix("#!") {
            let first = t.prefix { $0 != "\n" }
            for (k, v) in [
                ("python", "python"), ("ruby", "ruby"), ("node", "js"), ("deno", "ts"), ("bun", "ts"), ("lua", "lua"),
                ("fish", "fish"),
                ("perl", "shell"), ("osascript", "applescript"), ("swift", "swift"), ("php", "php"), ("sh", "shell"),
                ("elixir", "elixir"),
            ]
            where first.contains(k) { return v }
            return "shell"
        }
        let s = t.drop { $0 == " " || $0 == "\n" || $0 == "\t" || $0 == "\u{feff}" }
        if s.hasPrefix("<?xml") || s.hasPrefix("<plist") || s.hasPrefix("<svg") { return "markup" }
        if s.lowercased().hasPrefix("<!doctype html") || s.hasPrefix("<html") { return "html" }
        if s.hasPrefix("{\"") || s.hasPrefix("[{") || s.hasPrefix("{\n") { return "json" }
        if s.hasPrefix("diff --git") || s.hasPrefix("--- ") && s.contains("\n+++ ") { return "diff" }
        if s.hasPrefix("---\n") || s.hasPrefix("%YAML") { return "yaml" }
        if s.hasPrefix("<?php") { return "php" }
        return nil
    }

    static func title(_ lang: String?) -> String { lang.flatMap { titles[$0] } ?? "Plain Text" }

    private static func dyn(_ light: String, _ dark: String, _ alpha: CGFloat = 1) -> NSColor {
        let gray = NSColor(srgbRed: 0.557, green: 0.557, blue: 0.576, alpha: 1)
        let l = (NSColor(hex: light)!.blended(withFraction: 0.06, of: gray) ?? NSColor(hex: light)!).withAlphaComponent(
            alpha)
        let d = (NSColor(hex: dark)!.blended(withFraction: 0.14, of: gray) ?? NSColor(hex: dark)!).withAlphaComponent(
            alpha)
        return NSColor(name: nil) { $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? d : l }
    }

    static let colors: [Tok: NSColor] = [
        .plain: .labelColor, .keyword: dyn("#9B2393", "#FC5FA3"), .string: dyn("#C41A16", "#FC6A5D"),
        .escape: dyn("#1C00CF", "#D0BF69"),
        .number: dyn("#1C00CF", "#D0BF69"), .comment: dyn("#5D6C79", "#7E8A96"), .doc: dyn("#5D6C79", "#7E8A96"),
        .docTag: dyn("#4A5560", "#92A1B1"), .preproc: dyn("#643820", "#FD8F3F"), .attr: dyn("#815F03", "#BF8555"),
        .url: dyn("#0E0EFF", "#5482FF"), .typeDecl: dyn("#0B4F79", "#5DD8FF"), .decl: dyn("#0F68A0", "#41A1C0"),
        .type: dyn("#3900A0", "#D0A8FF"), .function: dyn("#6C36A9", "#B386F0"), .constant: dyn("#326D74", "#67B7A4"),
        .variable: dyn("#326D74", "#67B7A4"), .tag: dyn("#9B2393", "#FC5FA3"), .heading: dyn("#0B4F79", "#5DD8FF"),
        .emph: .labelColor, .strong: .labelColor, .code: dyn("#1C00CF", "#D0BF69"), .add: dyn("#1A7F37", "#3FB950"),
        .del: dyn("#CF222E", "#F85149"), .hunk: dyn("#0F68A0", "#41A1C0"), .meta: .labelColor,
        .error: dyn("#C41A16", "#FF6961"),
        .warn: dyn("#A65E00", "#FFB340"), .info: dyn("#0F68A0", "#41A1C0"), .debug: .secondaryLabelColor,
        .punct: dyn("#000000", "#FFFFFF", 0.62), .mark: dyn("#4A5560", "#92A1B1"),
    ]
    static func codeBg(_ t: Theme) -> NSColor {
        if let bg = t.background, t.material == "solid", let c = bg.blended(withFraction: 0.05, of: t.text) { return c }
        return NSColor(name: nil) {
            $0.isDark ? NSColor(srgbRed: 0.12, green: 0.12, blue: 0.14, alpha: 0.78) : NSColor(white: 1, alpha: 0.74)
        }
    }
    static let addBg = dyn("#1A7F37", "#3FB950", 0.12), delBg = dyn("#CF222E", "#F85149", 0.14)
    static let bold: Set<Tok> = [.keyword, .docTag, .typeDecl, .heading, .strong, .meta, .error, .warn, .mark]

    static var fontName: String { Preview.context?.font ?? "" }

    static func font(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont {
        let name = fontName
        if !name.isEmpty, let f = NSFont(name: name, size: size) {
            return weight >= .semibold ? NSFontManager.shared.convert(f, toHaveTrait: .boldFontMask) : f
        }
        return .monospacedSystemFont(ofSize: size, weight: weight)
    }

    static func highlight(_ code: String, lang name: String?, size: CGFloat = 12, ink: NSColor = .labelColor)
        -> NSAttributedString
    {
        let regular = font(size), heavy = font(size, .semibold)
        let italic = NSFontManager.shared.convert(regular, toHaveTrait: .italicFontMask)
        let para = NSMutableParagraphStyle()
        para.lineSpacing = 2
        para.lineBreakMode = .byClipping
        let out = NSMutableAttributedString(
            string: code, attributes: [.font: regular, .foregroundColor: ink, .paragraphStyle: para])
        guard !Preview.cancelled, Preview.context?.highlight != false else { return out }
        let spans = tokens(code, lang: name)
        out.beginEditing()
        let n = out.length
        for (index, s) in spans.enumerated() {
            if index % 256 == 0 && Preview.cancelled { break }
            let a = Int(s.a), b = min(Int(s.b), n)
            guard b > a else { continue }
            let r = NSRange(location: a, length: b - a)
            let c = colors[s.t] ?? ink
            out.addAttribute(.foregroundColor, value: c == .labelColor ? ink : c, range: r)
            if bold.contains(s.t) { out.addAttribute(.font, value: heavy, range: r) }
            if s.t == .emph { out.addAttribute(.font, value: italic, range: r) }
            if s.t == .add { out.addAttribute(.backgroundColor, value: addBg, range: r) }
            if s.t == .del { out.addAttribute(.backgroundColor, value: delBg, range: r) }
            if s.t == .url { out.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: r) }
        }
        out.endEditing()
        return out
    }

    static func tokens(_ code: String, lang name: String?) -> [Span] {
        guard let name, name != "text" || code.contains("://") else { return [] }
        let lx = Lexer(Array(code.utf16))
        lx.run(name, 0, lx.n)
        return lx.spans
    }
}
