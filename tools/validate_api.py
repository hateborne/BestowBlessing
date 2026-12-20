#!/usr/bin/env python3
"""Check the addon's WoW API use against Blizzard's own interface code (wow-ui-source).

Usage (from anywhere):
    python -I tools/validate_api.py            check the addon
    python -I tools/validate_api.py --sync     clone wow-ui-source if missing, check out the pinned commit, then check
    python -I tools/validate_api.py --bump     move the pin to the newest live Forever build, then check
    python -I tools/validate_api.py --ptr      check against the newest Forever test build; the pin does not move

The reference copy lives OUTSIDE this repo, so it can be shared with other addons and never
ends up in a package. Default location: ../wow-ui-source next to this repo; override with the
WOW_UI_SOURCE environment variable. The pinned commit is in
tools/wow-ui-source.lock. Only the Forever branches are fetched, without history.

What it checks (static only; it cannot see runtime engine behaviour):
  errors   - unknown globals, unknown C_ namespace members, unknown Enum values,
             unknown widget/mixin methods, unknown event names,
             argument counts outside a documented function's range, functions reserved
             for Blizzard's own code
  warnings - calls to protected functions (blocked in combat / for addons),
             CVar names that never appear in Blizzard's UI code,
             clone not at the pinned commit
  notes    - globals the code tests for ("if Foo then") that this client lacks, so the
             fallback branch is dead code here
Known gaps: engine globals no file defines (CreateFrame, UIParent, NORMAL_FONT_COLOR) are
accepted because Blizzard's code uses them; argument types and return values are not
checked; minimum argument counts are not checked for widget methods (their docs mark
optional arguments as required).
Suppress a finding by adding its name to tools/api_allowlist.txt (one per line, # comments).
Exit code: 1 if any error, else 0.

Everything read from wow-ui-source is treated as data: its Lua is tokenized, never executed.
"""
import argparse
import os
import re
import subprocess
import sys
import tarfile
import tempfile
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent
LOCK = REPO / "tools" / "wow-ui-source.lock"
ALLOW = REPO / "tools" / "api_allowlist.txt"
UPSTREAM = "https://github.com/Gethe/wow-ui-source.git"
BRANCH, PTR_BRANCH = "forever", "forever_ptr"  # live and test builds
FLAVOUR = "Forever"  # Interface 16001 is the WoW Forever client (product wowf)
ADDONS_SUB = "Interface/AddOns"
DOCS_SUB = ADDONS_SUB + "/Blizzard_APIDocumentationGenerated"

# Lua 5.1 globals plus the aliases the WoW client adds to the global table.
LUA_GLOBALS = set("""
_G _VERSION assert collectgarbage error getfenv getmetatable ipairs next pairs pcall print
rawequal rawget rawset select setfenv setmetatable tonumber tostring type unpack xpcall
coroutine math string table bit os debug load loadstring
strsplit strjoin strconcat strtrim strlower strupper strlen strsub strfind strmatch strrep strrev
strbyte strchar gsub gmatch format tostringall
tinsert tremove tContains wipe sort tAppendAll getn foreach foreachi
floor ceil abs min max random sqrt mod fmod exp log log10 frexp ldexp
sin cos tan asin acos atan atan2 deg rad PI
date time difftime
""".split())

# Lua 5.1 library members (the client documents only its own extensions to these tables).
LUA_STD_MEMBERS = {
    "string": set("byte char dump find format gmatch gsub len lower match rep reverse sub upper".split()),
    "table": set("concat insert maxn remove sort getn setn".split()),
    "math": set("""abs acos asin atan atan2 ceil cos cosh deg exp floor fmod frexp huge ldexp log log10
                   max min mod modf pi pow rad random randomseed sin sinh sqrt tan tanh""".split()),
    "bit": set("band bor bxor bnot lshift rshift arshift mod tobit tohex".split()),
    "coroutine": set("create resume running status wrap yield".split()),
    "os": set("clock date difftime time".split()),
    "debug": set("traceback getinfo".split()),
}

LUA_KEYWORDS = set("""and break do else elseif end false for function if in local nil not or
repeat return then true until while goto""".split())

# ---------------------------------------------------------------------------
# Lua lexer (shared by doc parsing and addon analysis)
# ---------------------------------------------------------------------------
LEX = re.compile(
    r"""(?P<ws>\s+)
    |(?P<lcomment>--\[(?P<lceq>=*)\[.*?\](?P=lceq)\])
    |(?P<comment>--[^\n]*)
    |(?P<lstr>\[(?P<lseq>=*)\[.*?\](?P=lseq)\])
    |(?P<str>"(?:[^"\\\n]|\\.)*"|'(?:[^'\\\n]|\\.)*')
    |(?P<num>0[xX][0-9a-fA-F]+|\d+\.?\d*(?:[eE][-+]?\d+)?|\.\d+(?:[eE][-+]?\d+)?)
    |(?P<name>[A-Za-z_][A-Za-z_0-9]*)
    |(?P<op>\.\.\.|\.\.|==|~=|<=|>=|::|[-+*/%^#<>=(){}\[\];:,.])
    """,
    re.X | re.S,
)


class Tok:
    __slots__ = ("kind", "text", "line")

    def __init__(self, kind, text, line):
        self.kind, self.text, self.line = kind, text, line

    def __repr__(self):
        return "%s:%r@%d" % (self.kind, self.text, self.line)


def lex(text):
    out, pos, line = [], 0, 1
    while pos < len(text):
        m = LEX.match(text, pos)
        if not m:
            raise ValueError("cannot lex line %d: %r" % (line, text[pos:pos + 30]))
        kind = m.lastgroup
        if kind in ("lceq", "lseq"):
            kind = "lcomment" if m.group("lcomment") else "lstr"
        val = m.group(0)
        if kind not in ("ws", "comment", "lcomment"):
            out.append(Tok("str" if kind == "lstr" else kind, val, line))
        line += val.count("\n")
        pos = m.end()
    return out


def str_value(tok):
    """Literal value of a short string token (escapes left as-is; names never need them)."""
    if tok.text.startswith("["):
        return tok.text[tok.text.index("[", 1) + 1:tok.text.rindex("]", 0, -1)]
    return tok.text[1:-1]


# ---------------------------------------------------------------------------
# Generated documentation: parse the Lua table constructors into dicts/lists
# ---------------------------------------------------------------------------
def parse_table(toks, i):
    """Parse a table constructor starting at toks[i] == '{'. Returns (value, next_index)."""
    assert toks[i].text == "{"
    i += 1
    arr, rec = [], {}
    while toks[i].text != "}":
        if toks[i].kind == "name" and toks[i + 1].text == "=":
            key = toks[i].text
            val, i = parse_value(toks, i + 2)
            rec[key] = val
        elif toks[i].text == "[":
            k, i = parse_value(toks, i + 1)
            i += 2  # ']' '='
            val, i = parse_value(toks, i)
            rec[k] = val
        else:
            val, i = parse_value(toks, i)
            arr.append(val)
        if toks[i].text in (",", ";"):
            i += 1
    rec["__array"] = arr
    return rec, i + 1


def parse_value(toks, i):
    t = toks[i]
    if t.text == "{":
        return parse_table(toks, i)
    if t.kind == "str" and toks[i + 1].text in (",", ";", "}", "]"):
        return str_value(t), i + 1
    # Any other expression (true, 3, -1, Enum.X.Y, 2 ^ 31 - 1, ...): keep its source text.
    parts, depth = [], 0
    while depth > 0 or toks[i].text not in (",", ";", "}", "]"):
        if toks[i].text in ("(", "{", "["):
            depth += 1
        elif toks[i].text in (")", "}", "]"):
            depth -= 1
        parts.append(toks[i].text)
        i += 1
    return "".join(parts), i


class Fn:
    """One documented function: its arity and flags."""

    def __init__(self, name, owner, spec, environment=None):
        self.name, self.owner = name, owner
        args = spec.get("Arguments", {}).get("__array", []) if isinstance(spec.get("Arguments"), dict) else []
        self.max_args = len(args)
        required = [n for n, a in enumerate(args, 1)
                    if a.get("Nilable") != "true" and "Default" not in a]
        self.min_args = required[-1] if required else 0
        self.variadic = any(a.get("StrideIndex") or a.get("Type") == "..." for a in args)
        self.protected = spec.get("IsProtectedFunction") == "true"
        # Reserved for Blizzard's own code; a function can override its system's setting.
        self.secure_only = spec.get("Environment", environment) == "SecureOnly"


class Docs:
    def __init__(self, docs_dir):
        self.globals = {}      # name -> [Fn]
        self.members = {}      # "C_Foo.Bar" -> [Fn]
        self.namespaces = set()
        self.methods = {}      # widget method name -> [Fn]
        self.events = set()
        self.enums = {}        # "Enum.Name" -> set(members)
        self.tables = set()    # documented table/struct type names (unused, kept for future checks)
        for path in sorted(docs_dir.glob("*Documentation.lua")):
            self._load(path)

    def _load(self, path):
        toks = lex(path.read_text(encoding="utf-8", errors="replace"))
        for i, t in enumerate(toks):
            if t.text == "=" and i + 1 < len(toks) and toks[i + 1].text == "{" and i >= 2 and toks[i - 2].text == "local":
                spec, _ = parse_table(toks, i + 1)
                self._add_system(spec)

    def _add_system(self, spec):
        kind = spec.get("Type")
        ns = spec.get("Namespace")
        owner = spec.get("Name", "?")
        if ns:
            self.namespaces.add(ns)
        for f in spec.get("Functions", {}).get("__array", []):
            fn = Fn(f.get("Name"), owner, f, spec.get("Environment"))
            if kind == "ScriptObject":
                self.methods.setdefault(fn.name, []).append(fn)
            elif ns:
                self.members.setdefault(ns + "." + fn.name, []).append(fn)
            else:
                self.globals.setdefault(fn.name, []).append(fn)
        for e in spec.get("Events", {}).get("__array", []):
            if e.get("LiteralName"):
                self.events.add(e["LiteralName"])
        for t in spec.get("Tables", {}).get("__array", []):
            if t.get("Type") == "Enumeration":
                self.enums["Enum." + t["Name"]] = {f.get("Name") for f in t.get("Fields", {}).get("__array", [])}
            else:
                self.tables.add(t.get("Name"))


# ---------------------------------------------------------------------------
# Blizzard's Lua/XML UI code: what it defines globally, and which strings it uses
# ---------------------------------------------------------------------------
class BlizzLua:
    GLOBAL_FN = re.compile(r"^function\s+([A-Za-z_]\w*)\s*\(", re.M)
    GLOBAL_TBL_FN = re.compile(r"^\s*function\s+([A-Za-z_]\w*)[.:]([A-Za-z_]\w*)", re.M)
    GLOBAL_ASSIGN = re.compile(r"^([A-Za-z_]\w*)\s*=[^=]", re.M)
    GLOBAL_MULTI = re.compile(r"^([A-Za-z_]\w*(?:\s*,\s*[A-Za-z_]\w*)+)\s*=[^=]", re.M)
    FIELD_ASSIGN = re.compile(r"^\s*([A-Za-z_]\w*)\.([A-Za-z_]\w*)\s*=[^=]", re.M)
    KEY_FN = re.compile(r"\b([A-Za-z_]\w*)\s*=\s*function\b")
    XML_NAME = re.compile(r"""\bname\s*=\s*"([A-Za-z_]\w*)\"""")
    XML_MIXIN = re.compile(r"""\bmixin\s*=\s*"([^"]+)\"""")
    STRINGS = re.compile(r"""["']([A-Za-z_][A-Za-z_0-9]{2,})["']""")
    CAPITAL_IDS = re.compile(r"(?<![.:\w])([A-Z][A-Za-z0-9_]*)\b")

    def __init__(self, addons_dir, docs_dir):
        self.globals, self.fields, self.methods, self.strings = set(), set(), set(), set()
        # Capitalised names Blizzard's code uses without a dot/colon in front. Engine globals
        # that no file defines (CreateFrame, UIParent, InCombatLockdown, NORMAL_FONT_COLOR, ...)
        # are accepted on this evidence; a typo will almost never match one.
        self.referenced = set()
        for path in addons_dir.rglob("*"):
            if not path.is_file() or docs_dir in path.parents:
                continue
            suffix = path.suffix.lower()
            if suffix not in (".lua", ".xml"):
                continue
            text = path.read_text(encoding="utf-8", errors="replace")
            self.strings.update(self.STRINGS.findall(text))
            self.referenced.update(self.CAPITAL_IDS.findall(text))
            if suffix == ".xml":
                self.globals.update(self.XML_NAME.findall(text))
                continue
            self.globals.update(self.GLOBAL_FN.findall(text))
            self.globals.update(self.GLOBAL_ASSIGN.findall(text))
            for group in self.GLOBAL_MULTI.findall(text):
                self.globals.update(n.strip() for n in group.split(","))
            for tbl, name in self.GLOBAL_TBL_FN.findall(text):
                self.fields.add(tbl + "." + name)
                self.methods.add(name)
            for tbl, name in self.FIELD_ASSIGN.findall(text):
                self.fields.add(tbl + "." + name)
            self.methods.update(self.KEY_FN.findall(text))


# ---------------------------------------------------------------------------
# Addon analysis
# ---------------------------------------------------------------------------
class Finding:
    def __init__(self, level, path, line, name, msg):
        self.level, self.path, self.line, self.name, self.msg = level, path, line, name, msg

    def __str__(self):
        return "%s:%d: %s: %s" % (self.path, self.line, self.level, self.msg)


class AddonFile:
    def __init__(self, path):
        self.path = path
        self.rel = path.relative_to(REPO).as_posix() if REPO in path.parents else path.as_posix()
        self.toks = lex(path.read_text(encoding="utf-8-sig"))
        self.locals = {"self"}  # implicit in every function X:Y()
        self.guarded = set()    # globals tested for existence: "if Foo then", "Foo and Foo()"
        self._collect_locals()
        for i, tok in enumerate(self.toks[1:-1], 1):
            if (tok.kind == "name" and self.toks[i - 1].text in ("if", "elseif", "and", "or", "not")
                    and self.toks[i + 1].text in ("then", "and", "or", ")")):
                self.guarded.add(tok.text)
            # Dotted form: "if C_Foo.Bar then" / "C_Foo and C_Foo.Bar and ..."
            if (tok.kind == "name" and self.toks[i - 1].text in ("if", "elseif", "and", "or", "not")
                    and i + 3 < len(self.toks) and self.toks[i + 1].text == "."
                    and self.toks[i + 3].text in ("then", "and", "or", ")")):
                self.guarded.add(tok.text + "." + self.toks[i + 2].text)

    def _collect_locals(self):
        t = self.toks
        for i, tok in enumerate(t):
            if tok.text == "local":
                j = i + 1
                if t[j].text == "function":
                    self.locals.add(t[j + 1].text)
                    continue
                while t[j].kind == "name":
                    self.locals.add(t[j].text)
                    if t[j + 1].text != ",":
                        break
                    j += 2
            elif tok.text == "for":
                j = i + 1
                while t[j].kind == "name":
                    self.locals.add(t[j].text)
                    if t[j + 1].text != ",":
                        break
                    j += 2
            elif tok.text == "function":
                j = i + 1
                while t[j].text != "(":
                    j += 1
                j += 1
                while t[j].text != ")":
                    if t[j].kind == "name":
                        self.locals.add(t[j].text)
                    j += 1


def bracket_context(toks):
    """For each token index, the innermost open bracket character ('', '(', '{', '[')."""
    ctx, stack = [], []
    for tok in toks:
        ctx.append(stack[-1] if stack else "")
        if tok.text in ("(", "{", "["):
            stack.append(tok.text)
        elif tok.text in (")", "}", "]") and stack:
            stack.pop()
    return ctx


BLOCK_OPEN = {"function", "if", "do", "repeat"}  # while/for blocks open with their "do"
BLOCK_CLOSE = {"end", "until"}


def skip_function(toks, i):
    """toks[i] is 'function'. Returns the index just after its matching 'end'."""
    depth = 0
    while i < len(toks):
        t = toks[i]
        if t.kind == "name" and t.text in BLOCK_OPEN:
            depth += 1
        elif t.kind == "name" and t.text in BLOCK_CLOSE:
            depth -= 1
            if depth == 0:
                return i + 1
        i += 1
    return i


def call_args(toks, i):
    """toks[i] is '('. Returns (arg_count or None if indeterminate, index after ')')."""
    depth, count, j, saw_any = 0, 0, i, False
    last_start = i + 1
    indeterminate = False
    while True:
        t = toks[j]
        if t.text == "function" and t.kind == "name":
            j = skip_function(toks, j)  # a function argument's body has its own commas
            saw_any = True
            continue
        if t.text in ("(", "{", "["):
            depth += 1
        elif t.text in (")", "}", "]"):
            depth -= 1
            if depth == 0:
                break
        elif depth == 1:
            if t.text == ",":
                count += 1
                last_start = j + 1
            elif t.text == "...":
                indeterminate = True
            saw_any = True
        if depth >= 1 and j > i:
            saw_any = True
        j += 1
    if not saw_any or j == i + 1:
        return 0, j + 1
    # A trailing call or '...' as the last argument expands to any number of values.
    last = toks[j - 1]
    if last.text == ")" and toks[last_start].kind == "name" and not indeterminate:
        k = last_start
        while toks[k].kind == "name" or toks[k].text in (".", ":"):
            k += 1
        if toks[k].text == "(" and call_args(toks, k)[1] == j:
            indeterminate = True
    return (None if indeterminate else count + 1), j + 1


def collect_addon_defs(files):
    """Globals and member names the addon itself defines."""
    globals_, members = set(), set()
    for f in files:
        t, ctx = f.toks, bracket_context(f.toks)
        for i, tok in enumerate(t):
            prev = t[i - 1].text if i else ""
            if tok.text == "function" and t[i + 1].kind == "name" and prev != "local":
                j = i + 1
                if t[j + 1].text in (".", ":"):
                    while t[j + 1].text in (".", ":"):
                        j += 2
                    members.add(t[j].text)
                else:
                    globals_.add(t[j].text)
            elif tok.kind == "name" and t[i + 1].text == "=" if i + 1 < len(t) else False:
                if prev in (".", ":"):
                    members.add(tok.text)
                elif ctx[i] == "{" and prev in ("{", ",", ";"):
                    members.add(tok.text)
                elif prev not in ("local",) and tok.text not in f.locals and ctx[i] == "":
                    globals_.add(tok.text)
            elif tok.kind == "str" and prev == "[" and i + 2 < len(t) and t[i + 1].text == "]":
                members.add(str_value(tok))
    return globals_, members


def toc_globals():
    out = set()
    for toc in REPO.glob("*.toc"):
        for line in toc.read_text(encoding="utf-8").splitlines():
            m = re.match(r"##\s*SavedVariables(?:PerCharacter)?\s*:\s*(.*)", line)
            if m:
                out.update(n.strip() for n in m.group(1).split(",") if n.strip())
    return out


EVENT_METHODS = {"RegisterEvent", "UnregisterEvent", "RegisterUnitEvent", "IsEventRegistered"}
CVAR_FUNCS = {"SetCVar", "GetCVar", "GetCVarBool", "GetCVarDefault", "GetCVarInfo", "RegisterCVar"}


def analyse(files, docs, blz, addon_globals, addon_members, allow):
    found = []
    known_globals = (LUA_GLOBALS | set(docs.globals) | docs.namespaces | blz.globals | blz.referenced
                     | addon_globals | toc_globals() | {"Enum"})
    known_methods = set(docs.methods) | blz.methods | addon_members | LUA_STD_MEMBERS["string"]

    def add(level, f, tok, name, msg):
        if name not in allow:
            found.append(Finding(level, f.rel, tok.line, name, msg))

    def check_arity(f, tok, name, fns, paren_index, upper_only=False):
        # Widget docs mark optional arguments as required (SetPoint, SetAllPoints), so for
        # methods only "too many arguments" is trusted.
        count, _ = call_args(f.toks, paren_index)
        if count is None or any(fn.variadic for fn in fns):
            return
        lo = 0 if upper_only else min(fn.min_args for fn in fns)
        hi = max(fn.max_args for fn in fns)
        if not lo <= count <= hi:
            want = str(lo) if lo == hi else "%d-%d" % (lo, hi)
            add("error", f, tok, name, "%s called with %d argument(s), documented %s" % (name, count, want))

    for f in files:
        t, ctx = f.toks, bracket_context(f.toks)
        for i, tok in enumerate(t):
            prev = t[i - 1].text if i else ""
            nxt = t[i + 1].text if i + 1 < len(t) else ""
            if tok.kind != "name" or tok.text in LUA_KEYWORDS:
                # Event and CVar name literals passed to known calls.
                if tok.kind == "str" and prev == "(" and i >= 2:
                    callee = t[i - 2].text
                    val = str_value(tok)
                    if callee in EVENT_METHODS and val not in docs.events:
                        add("error", f, tok, val, "unknown event %s" % val)
                    elif callee in CVAR_FUNCS and val not in blz.strings:
                        add("warning", f, tok, val, "CVar %s is never named in Blizzard's UI code; cannot confirm it exists" % val)
                if tok.kind == "str" and prev in ("==", "~=") and val_is_event_name(str_value(tok)) and t[i - 2].text == "event":
                    val = str_value(tok)
                    if val not in docs.events:
                        add("error", f, tok, val, "unknown event %s" % val)
                continue
            name = tok.text
            if prev in (".", ":"):
                if prev == ":" and nxt == "(":
                    if name not in known_methods:
                        add("error", f, tok, name, "unknown method :%s()" % name)
                    elif name in docs.methods and name not in addon_members:
                        # Protected methods only matter on protected frames, so no warning here.
                        check_arity(f, tok, name, docs.methods[name], i + 1, upper_only=True)
                continue
            if ctx[i] == "{" and prev in ("{", ",", ";") and nxt == "=":
                continue  # table constructor key
            if name in f.locals:
                continue
            if name not in known_globals:
                if name in f.guarded:
                    add("note", f, tok, name, "%s is not in the %s client; its guarded fallback never runs" % (name, FLAVOUR))
                else:
                    add("error", f, tok, name, "unknown global %s" % name)
                continue
            # Namespace members: C_Foo.Bar and Enum.Foo.Bar
            if nxt == "." and i + 2 < len(t) and t[i + 2].kind == "name":
                member = name + "." + t[i + 2].text
                if name == "Enum":
                    if member not in docs.enums:
                        add("error", f, tok, member, "unknown enum %s" % member)
                    elif i + 4 < len(t) and t[i + 3].text == "." and t[i + 4].kind == "name":
                        value = t[i + 4].text
                        if value not in docs.enums[member]:
                            add("error", f, tok, member + "." + value, "unknown enum value %s.%s" % (member, value))
                elif name in docs.namespaces:
                    fns = docs.members.get(member)
                    if fns is None:
                        if member in f.guarded:
                            add("note", f, tok, member, "%s is not in the %s client; its guarded fallback never runs" % (member, FLAVOUR))
                        elif member not in blz.fields and t[i + 2].text not in LUA_STD_MEMBERS.get(name, ()):
                            add("error", f, tok, member, "unknown API %s" % member)
                    elif i + 3 < len(t) and t[i + 3].text == "(":
                        check_arity(f, tok, member, fns, i + 3)
                        if all(fn.secure_only for fn in fns):
                            add("error", f, tok, member, "%s is reserved for Blizzard's own code" % member)
                        if all(fn.protected for fn in fns):
                            add("warning", f, tok, member, "%s is protected (blocked in combat)" % member)
                continue
            if nxt == "(" and name in docs.globals and name not in addon_globals:
                fns = docs.globals[name]
                check_arity(f, tok, name, fns, i + 1)
                if all(fn.secure_only for fn in fns):
                    add("error", f, tok, name, "%s is reserved for Blizzard's own code" % name)
                if all(fn.protected for fn in fns):
                    add("warning", f, tok, name, "%s is protected (blocked in combat)" % name)
    return found


def val_is_event_name(s):
    return bool(re.fullmatch(r"[A-Z][A-Z0-9_]+", s))


# ---------------------------------------------------------------------------
# Reference copy management
# ---------------------------------------------------------------------------
def git(root, *args):
    return subprocess.run(["git", "-C", str(root), *args], capture_output=True, text=True, check=True).stdout.strip()


def reference_root():
    env = os.environ.get("WOW_UI_SOURCE")
    return Path(env).resolve() if env else (REPO.parent / "wow-ui-source")


def read_pin():
    """The pinned commit; the lock's text after it is only the build, for people."""
    words = LOCK.read_text(encoding="utf-8").split() if LOCK.exists() else []
    return words[0] if words else ""


def build_name(root, rev):
    """Game version and build, which upstream uses as the commit subject: "1.60.1 (71542)"."""
    return git(root, "log", "-1", "--format=%s", rev)


def fetch(root, ref):
    """Fetch one branch or commit without history; returns its commit."""
    git(root, "fetch", "--quiet", "--depth", "1", "origin", ref)
    return git(root, "rev-parse", "FETCH_HEAD")


def ensure_clone(root):
    if not (root / ".git").exists():
        print("cloning %s (%s) -> %s" % (UPSTREAM, BRANCH, root))
        subprocess.run(["git", "clone", "--quiet", "--depth", "1", "--single-branch", "--branch", BRANCH,
                        "-c", "core.longpaths=true", UPSTREAM, str(root)], check=True)


def sync(root, bump):
    ensure_clone(root)
    if bump:
        sha = fetch(root, BRANCH)
        LOCK.write_text("%s %s\n" % (sha, build_name(root, sha)), encoding="utf-8")
        print("pin moved to %s, %s" % (sha[:12], build_name(root, sha)))
    pin = read_pin()
    try:
        git(root, "cat-file", "-e", pin + "^{commit}")
    except subprocess.CalledProcessError:
        fetch(root, pin)
    git(root, "checkout", "--quiet", "--detach", pin)


def export_ptr(root, dest):
    """Unpack the newest test build into dest, leaving the checked-out copy alone. Returns its commit."""
    ensure_clone(root)
    sha = fetch(root, PTR_BRANCH)
    archive = Path(dest) / "ptr.tar"
    git(root, "archive", "--output", str(archive), sha, ADDONS_SUB)
    with tarfile.open(archive) as tar:
        tar.extractall(Path(dest) / "src", filter="data")
    return sha


def load_reference(root):
    docs_dir = root / DOCS_SUB
    return Docs(docs_dir), BlizzLua(root / ADDONS_SUB, docs_dir)


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--sync", action="store_true", help="clone if missing and check out the pinned commit")
    ap.add_argument("--bump", action="store_true", help="pin the newest live Forever build (implies --sync)")
    ap.add_argument("--ptr", action="store_true", help="check against the newest Forever test build, without moving the pin")
    ap.add_argument("files", nargs="*", help="Lua files to check instead of the TOC's list")
    opts = ap.parse_args()

    root = reference_root()
    if opts.sync or opts.bump:
        sync(root, opts.bump)

    warnings_head = []
    if opts.ptr:
        with tempfile.TemporaryDirectory(ignore_cleanup_errors=True) as tmp:
            head = export_ptr(root, tmp)
            docs, blz = load_reference(Path(tmp) / "src")
    else:
        if not (root / DOCS_SUB).exists():
            print("wow-ui-source not found at %s. Run with --sync, or set WOW_UI_SOURCE." % root)
            return 2
        pin = read_pin()
        head = git(root, "rev-parse", "HEAD")
        if pin and head != pin:
            warnings_head.append("reference copy is at %s but the pin is %s (run --sync)" % (head[:12], pin[:12]))
        docs, blz = load_reference(root)
    if not docs.members or not docs.events:
        print("no API documentation found in the reference copy; its layout may have changed")
        return 2

    allow = set()
    if ALLOW.exists():
        for line in ALLOW.read_text(encoding="utf-8").splitlines():
            line = line.split("#", 1)[0].strip()
            if line:
                allow.add(line)

    toc = next(REPO.glob("*.toc"))
    files = [AddonFile(Path(p).resolve()) for p in opts.files]
    for line in ([] if files else toc.read_text(encoding="utf-8").splitlines()):
        line = line.strip()
        if line and not line.startswith("#") and line.lower().endswith(".lua"):
            files.append(AddonFile(REPO / line.replace("\\", "/")))

    addon_globals, addon_members = collect_addon_defs(files)
    found = analyse(files, docs, blz, addon_globals, addon_members, allow)

    print("wow-ui-source %s %s%s: %d functions, %d methods, %d events, %d enums" % (
        FLAVOUR, build_name(root, head), " test build" if opts.ptr else "", len(docs.globals) + len(docs.members), len(docs.methods), len(docs.events), len(docs.enums)))
    for w in warnings_head:
        print("warning: " + w)
    rank = {"error": 0, "warning": 1, "note": 2}
    for f in sorted(found, key=lambda x: (rank[x.level], x.path, x.line)):
        print(f)
    errors = sum(1 for f in found if f.level == "error")
    notes = sum(1 for f in found if f.level == "note")
    warns = len(found) - errors - notes + len(warnings_head)
    print("%d error(s), %d warning(s), %d note(s)" % (errors, warns, notes))
    return 1 if errors else 0


if __name__ == "__main__":
    sys.exit(main())
