#!/usr/bin/env python3
"""i18n coverage check: every C string literal containing CJK characters
in linux/src and core/src must be wrapped in _() / N_() / HB_TR() /
HB_N_() / ngettext(), or be explicitly allowlisted below.

Allowlist entries are (file, substring) pairs for *data* strings —
compared, stored, or protocol text — each with a reason. UI text has no
business here: wrap it instead. Run: scripts/check-i18n.py [srcdir]."""
import re, sys, pathlib

CJK = re.compile(r'[\u4e00-\u9fff\u3000-\u303f\uff01-\uff5e]')

# (file-glob-free exact basename, literal substring, reason)
ALLOWLIST = [
    ("macos/Sources/Harbor/TerminalTaskDelivery.swift", "输入消息...(输入/唤起命令)", "Match MiMoCode's literal Chinese placeholder"),
    *[("macos/Tests/HarborAppTests/AgentCollaborationEntryTests.swift", token, "Literal MiMoCode terminal fixtures")
      for token in ("同意并继续", "输入消息...(输入/唤起命令)")],
    *[("macos/Sources/HarborKit/AgentScreenState.swift", token, "Terminal text matching across UI locales")
      for token in ("是否允许", "是否执行", "需要权限", "请求过于频繁", "已达到速率限制", "上下文已满", "正在思考", "正在执行", "任务已完成")],
    *[("macos/Tests/HarborAppTests/WorkspaceBoardRuntimeTests.swift", token, "Literal terminal output fixtures")
      for token in ("请求过于频繁", "上下文已满", "任务已完成")],
    ('macos/Tests/HarborAppTests/SftpDirectIntegrationTests.swift', '中文\\nfile',
     'literal Unicode/newline filename fixture verifies byte-preserving direct transfer, not UI text'),
    ('macos/Tests/HarborAppTests/AccountLayoutTests.swift', '"生产设备 · "',
     'synthetic device name tests mixed-script truncation without translating user data'),
    ('macos/Tests/HarborAppTests/HostBrowseLayoutTests.swift', '"新建主机"',
     'fixed CJK button specimen tests natural font height independently of the selected locale'),
    ('macos/Tests/HarborAppTests/HostBrowseLayoutTests.swift', '"清除"',
     'fixed CJK small-button specimen tests natural font height independently of translations'),
    ('macos/Tests/HarborAppTests/HostFormLayoutTests.swift', '"生成"',
     'literal msgid key in a synthetic English catalog used to exercise localized form reflow'),
    ('macos/Tests/HarborAppTests/HostFormLayoutTests.swift', '"导入"',
     'literal msgid key in a synthetic English catalog used to exercise localized form reflow'),
    ('macos/Tests/HarborAppTests/HostFormLayoutTests.swift', '"选择…"',
     'literal msgid key in a synthetic English catalog used to exercise localized form reflow'),
    ('macos/Tests/HarborAppTests/HostFormLayoutTests.swift', '"生成配套转发规则"',
     'literal msgid key in a synthetic English catalog; translating a dictionary key would change the fixture'),
    ('macos/Tests/HarborAppTests/SftpQueueTests.swift', '资料-',
     'synthetic CJK filename tests real copy and retention; user filenames are not translatable UI'),
    ('macos/Tests/HarborAppTests/ShareLayoutTests.swift', 'Updated actual name · 生产设备',
     'synthetic participant name tests a retained row update independently of the UI locale'),
    ('macos/Tests/HarborAppTests/SnippetBodyEditorTests.swift', 'SHA256:服务器指纹',
     'fixed mixed-script fingerprint specimen tests cell shaping and middle truncation'),
    ('macos/Tests/HarborAppTests/VaultTableLayoutTests.swift', '"指纹 (SHA256)"',
     'fixed mixed-script table header tests legal line breaks under column resizing'),
    ('macos/Tests/HarborAppTests/VaultTableLayoutTests.swift', '"添加时间"',
     'fixed CJK table header tests natural wrapped height independently of the UI locale'),
    ('macos/Tests/HarborAppTests/PanelHeadingTextTests.swift', '"软件外观主题"',
     'fixed CJK heading specimen verifies public fallback line metrics independently of the UI locale'),
    ('macos/Tests/HarborAppTests/PanelHeadingTextTests.swift', '"登录 Harbor 账号"',
     'fixed mixed-script heading specimen verifies CJK fallback without replacing the Latin font runs'),
    ('macos/Tests/HarborAppTests/SftpTargetTypographyTests.swift', '"中文目标"',
     'fixed synthetic CJK host name verifies natural target line metrics independently of the UI locale'),
    ('macos/Tests/HarborAppTests/VMenuLayoutTests.swift', '"打开"',
     'fixed CJK menu glyph fixture tests fallback line metrics independently of translations'),
    ('macos/Tests/HarborAppTests/VMenuLayoutTests.swift', '"连接 SSH…"',
     'fixed mixed-script menu glyph fixture tests fallback line metrics independently of translations'),
    ('macos/Tests/HarborAppTests/AppearancePreviewSemanticTests.swift', '中文 / 日本語 / 한국어',
     'fixed mixed-script preview fixture tests fallback shaping rather than a product message'),
    ('macos/Tests/HarborAppTests/HostBrowseLayoutTests.swift', 'Long 主机 ',
     'synthetic mixed-script host name tests truncation independently of the UI locale'),
    ('macos/Tests/HarborAppTests/StatusPillLayoutTests.swift', '"关闭"',
     'fixed CJK status glyphs test fallback line metrics independently of translations'),
    ('macos/Tests/HarborAppTests/StatusPillLayoutTests.swift', '"认证失败"',
     'fixed CJK status glyphs test fallback line metrics independently of translations'),
    ('macos/Tests/HarborAppTests/StatusPillLayoutTests.swift', '"已停止"',
     'fixed CJK status glyphs test fallback line metrics independently of translations'),
    ('macos/Tests/HarborAppTests/TerminalLineHeightTests.swift', '中🙂e',
     'raw CJK/emoji/combining VT fixture tests grid columns and cursor placement'),
    ('macos/Tests/HarborAppTests/TerminalLineHeightTests.swift', '"中"',
     'raw CJK glyph lookup tests the terminal grid without locale-dependent substitution'),
    ('macos/Tests/HarborAppTests/ModalLayoutTests.swift', '远程桌面显示与转发 · ',
     'synthetic long modal title fixture exercises mixed-script layout, not a product message'),
    ('macos/Tests/HarborAppTests/ModalLayoutTests.swift', 'Long remote host 上海可用区 ',
     'synthetic mixed-script host label fixture must not vary with the test locale'),
    ('macos/Tests/HarborAppTests/HostGroupChipsTests.swift', '"全部"',
     'short CJK glyph fixture for measuring chip borders at the wrap boundary'),
    ('macos/Tests/HarborAppTests/SSHOnboardingTests.swift', '解析: localized TCP fixture',
     'deliberately misleading protocol text and copied-text assertion; glyphs must follow stage codes'),
    ('macos/Tests/HarborAppTests/SingleLineFieldAlignmentTests.swift', '主机 Search 123',
     'mixed CJK/Latin editor fixture testing native line metrics and selection'),
    ('macos/Tests/HarborAppTests/SingleLineFieldAlignmentTests.swift', '搜索 Search',
     'mixed CJK/Latin placeholder fixture testing native single-line alignment'),
    ('macos/Tests/HarborAppTests/TerminalGridAlignmentTests.swift', '沙箱检测流量',
     'raw UTF-8 VT fixture; translating filenames would change terminal columns'),
    ('macos/Tests/HarborAppTests/TerminalGridAlignmentTests.swift', '中文🙂',
     'raw CJK/emoji VT fixture for font fallback and application tab stops'),
    ('core/src/session.c', '"密码"',
     'secret-prompt detection keyword, matched against terminal text'),
    ('core/src/session.c', '"口令"',
     'secret-prompt detection keyword, matched against terminal text'),
    ('linux/src/hb-settings-view.c', '"简体中文"',
     'language autonym, shown untranslated like "English"'),
    ('macos/Sources/Harbor/AppearancePanel.swift', '"简体中文"',
     'language autonym, shown untranslated like "English"'),
    ('macos/Tests/HarborAppTests/LanguageSettingsTests.swift', '"简体中文"',
     'language autonym assertion mirroring AppearancePanel language menu'),
    ('core/src/ssh.c', '"密码"',
     'kbi password-prompt detection keyword, matched against server text'),
    ('macos/Sources/HarborKit/PaletteRank.swift', '"全局"',
     'snippet scope value written by the vault, matched as data not UI'),
    ('macos/Tests/HarborTests/PaletteRankTests.swift', '"全局"',
     'test data mirroring the vault snippet scope value'),
    ('macos/Tests/HarborTests/M2bVaultTests.swift', '"管理员"',
     'CSV test data verifying Chinese UTF-8 round-trips through core'),
    ('macos/Tests/HarborTests/FwdKitTests.swift', '服务器 0.0.0.0:40001',
     'expected localized output of FwdKit.bindText (remote)'),
    ('macos/Tests/HarborTests/FwdKitTests.swift', '2 连接',
     'expected localized output of FwdKit.trafficText'),
    ('macos/Tests/HarborTests/SyncKitTests.swift', '"ＡＢＣ"',
     'fullwidth input data for the NFKC normalisation test'),
    ('macos/Tests/HarborTests/LangTests.swift', '"主机"',
     'msgid passthrough assertion compares output to the raw msgid'),
    ('macos/Tests/HarborTests/LangTests.swift', '"中文"',
     'msgid passthrough assertion compares output to the raw msgid'),
    ('macos/Tests/HarborTests/HostGroupsTests.swift', '"全部"',
     'persisted user group name testing collisions with a built-in filter label'),
    ('macos/Tests/HarborTests/HostGroupsTests.swift', '"SSH 隧道"',
     'persisted user group name testing collisions with a built-in filter label'),
]

def scan(src):
    """Yield (start, end) spans of string literals outside comments."""
    i, n = 0, len(src)
    while i < n:
        c = src[i]
        if c == '/' and i + 1 < n and src[i+1] == '/':
            j = src.find('\n', i)
            i = n if j < 0 else j
        elif c == '/' and i + 1 < n and src[i+1] == '*':
            j = src.find('*/', i + 2)
            i = n if j < 0 else j + 2
        elif c == '"':
            s = i
            i += 1
            while i < n and src[i] != '"':
                i += 2 if src[i] == '\\' else 1
            yield (s, i + 1)
            i += 1
        elif c == "'":
            i += 1
            while i < n and src[i] != "'":
                i += 2 if src[i] == '\\' else 1
            i += 1
        else:
            i += 1

WRAP_MACROS = ('_', 'N_', 'HB_TR', 'HB_N_', 'ngettext',
               'Q_', 'C_', 'g_dgettext', 'dgettext', 'gettext',
               'L',)  # L() = macOS Swift NSLocalizedString 封装
C_CATALOG_MACROS = ('_', 'N_', 'HB_TR', 'HB_N_', 'ngettext')

def enclosing_macro(src, s):
    """Return the enclosing call macro name at paren depth 0, or None."""
    j, depth = s - 1, 0
    while j >= 0:
        c = src[j]
        if c in ')]':
            depth += 1
        elif c in '([':
            if depth == 0:
                k = j - 1
                while k >= 0 and src[k] in ' \t\n':
                    k -= 1
                e = k + 1
                while k >= 0 and (src[k].isalnum() or src[k] == '_'):
                    k -= 1
                return src[k+1:e]
            depth -= 1
        j -= 1
    return None

def wrapped(src, s):
    """True if chain start s sits inside a wrap-macro call."""
    return enclosing_macro(src, s) in WRAP_MACROS

def chains(src, spans):
    out, cur = [], []
    for s, e in spans:
        if cur and src[cur[-1][1]:s].strip() == '':
            cur.append((s, e))
        else:
            if cur:
                out.append(cur)
            cur = [(s, e)]
    if cur:
        out.append(cur)
    return out

def lineno(src, pos):
    return src.count('\n', 0, pos) + 1

def main():
    for stream in (sys.stdout, sys.stderr):
        if hasattr(stream, "reconfigure"):
            stream.reconfigure(encoding="utf-8")
    root = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else '.')
    bad = []
    for sub in ('linux/src', 'core/src'):
        for p in sorted((root / sub).glob('*.c')):
            rel = p.relative_to(root).as_posix()
            src = p.read_text(encoding="utf-8")
            for ch in chains(src, list(scan(src))):
                s0, e0 = ch[0][0], ch[-1][1]
                text = src[s0:e0]
                if not CJK.search(text):
                    continue
                if wrapped(src, s0):
                    continue
                if any(rel == f and sub_ in text for f, sub_, _ in ALLOWLIST):
                    continue
                bad.append((rel, lineno(src, s0), text))
    for p in sorted((root / 'macos').rglob('*.swift')):
        rel = p.relative_to(root).as_posix()
        src = p.read_text(encoding="utf-8")
        for ch in chains(src, list(scan(src))):
            s0, e0 = ch[0][0], ch[-1][1]
            text = src[s0:e0]
            if not CJK.search(text):
                continue
            if wrapped(src, s0):
                continue
            if any(rel == f and sub_ in text for f, sub_, _ in ALLOWLIST):
                continue
            bad.append((rel, lineno(src, s0), text))
    for rel, ln, text in bad:
        print(f'{rel}:{ln}: unwrapped CJK literal {text[:80]}')
    if bad:
        print(f'{len(bad)} unwrapped CJK literal(s) — wrap with _()/N_()/'
              'HB_TR()/ngettext() or add to ALLOWLIST with a reason',
              file=sys.stderr)
        return 1
    print('i18n coverage: all CJK literals wrapped or allowlisted')
    return check_macos_catalog(root)

# --- macOS catalog gate -------------------------------------------------
# L() is the macOS translation entry point: its argument MUST be a plain
# string literal (no \(...) interpolation — format through String(format:)
# instead) and every msgid must have a non-empty msgstr in po/en.po, the
# single catalog consumed by both the Linux .mo build and the macOS
# en.strings generation in build-macos-app.sh.

L_CALL = re.compile(r'\bL\(')
L_LIT  = re.compile(
    r'\bL\(\s*("(?:[^"\\]|\\.)*"(?:\s*\+\s*"(?:[^"\\]|\\.)*")*)\s*\)')
LIT_PART = re.compile(r'"((?:[^"\\]|\\.)*)"')

def unquote_c(t):
    return re.sub(
        r'\\(.)',
        lambda m: {'n': '\n', 't': '\t', '"': '"', '\\': '\\'}.get(
            m.group(1), m.group(1)),
        t[1:-1])

def enpo_msgstrs(path):
    """Parse po/en.po → {msgid: msgstr} honouring continuation lines,
    and return all translated msgstr values for CJK-leak checks."""
    out = {}
    all_strs = []
    cur_key = cur_val = None
    cur_all = []
    field = None
    def flush():
        nonlocal cur_key, cur_val, cur_all
        if cur_key is not None:
            out[cur_key] = cur_val
            for v in cur_all:
                if cur_key:
                    all_strs.append((cur_key, v))
        cur_key = cur_val = None
        cur_all = []
    for line in path.read_text(encoding="utf-8").splitlines():
        if line.startswith('msgid_plural'):
            field = 'plural'
        elif line.startswith('msgid '):
            flush()
            cur_key, cur_val = unquote_c(line[6:].strip()), None
            field = 'id'
        elif line.startswith('msgstr['):
            v = unquote_c(line[line.index(']') + 1:].strip())
            if cur_val is None:
                cur_val = v
            cur_all.append(v)
            field = 'str'
        elif line.startswith('msgstr '):
            v = unquote_c(line[7:].strip())
            cur_val = v
            cur_all.append(v)
            field = 'str'
        elif line.startswith('"') and field == 'str':
            piece = unquote_c(line.strip())
            cur_val = (cur_val or '') + piece
            if cur_all:
                cur_all[-1] += piece
        elif line.startswith('"') and field == 'id':
            cur_key += unquote_c(line.strip())
        elif not line.startswith('#') and line.strip():
            field = None
    flush()
    return out, all_strs

def check_macos_catalog(root):
    bad = []
    for p in sorted((root / 'macos' / 'Sources').rglob('*.swift')):
        rel = p.relative_to(root).as_posix()
        src = p.read_text(encoding="utf-8")
        for m in L_CALL.finditer(src):
            if src[max(0, m.start() - 5):m.start()] == 'func ':
                continue  # the func L( declaration itself
            line_start = src.rfind('\n', 0, m.start()) + 1
            prev_nl = src.rfind('\n', 0, max(0, line_start - 1)) + 1
            line_end = src.find('\n', m.end())
            whole = src[prev_nl:line_end if line_end > 0 else len(src)]
            rest = src[m.end():].lstrip()
            if not rest.startswith('"') and 'i18n-dynamic' not in whole:
                bad.append((rel, lineno(src, m.start()),
                            'L() argument is not a string literal'))
    msgids = set()
    for p in sorted((root / 'macos' / 'Sources').rglob('*.swift')):
        rel = p.relative_to(root).as_posix()
        src = p.read_text(encoding="utf-8")
        for m in L_LIT.finditer(src):
            parts = LIT_PART.findall(m.group(1))
            if any('\\(' in part for part in parts):
                bad.append((rel, lineno(src, m.start()),
                            'L() argument contains \\(...) interpolation — '
                            'use String(format: L("…"), …)'))
                continue
            lit = ''.join(parts)
            msgids.add((rel, lineno(src, m.start()),
                        lit.replace('\\"', '"').replace('\\\\', '\\')
                           .replace('\\n', '\n')))
    en, all_strs = enpo_msgstrs(root / 'po' / 'en.po')
    seen = set()
    for rel, ln, mid in sorted(msgids):
        if mid in seen:
            continue
        seen.add(mid)
        if mid not in en or not en[mid]:
            bad.append((rel, ln,
                        f'macOS msgid untranslated in po/en.po: {mid!r}'))
    # C (linux/src + core/src) gettext catalog check
    c_seen = set()
    for sub in ('linux/src', 'core/src'):
        for p in sorted((root / sub).glob('*.c')):
            rel = p.relative_to(root).as_posix()
            src = p.read_text(encoding="utf-8")
            for ch in chains(src, list(scan(src))):
                s0 = ch[0][0]
                if enclosing_macro(src, s0) not in C_CATALOG_MACROS:
                    continue
                mid = ''.join(unquote_c(src[a:b]) for a, b in ch)
                if mid in c_seen:
                    continue
                c_seen.add(mid)
                if mid not in en or not en[mid]:
                    bad.append((rel, lineno(src, s0),
                                f'C msgid untranslated in po/en.po: {mid!r}'))
    # English catalog must not leak CJK characters
    for mid, val in all_strs:
        if CJK.search(val):
            bad.append(('po/en.po', 0,
                        f'CJK character in English msgstr for {mid!r}: {val!r}'))
    for rel, ln, text in bad:
        print(f'{rel}:{ln}: {text}')
    if bad:
        print(f'{len(bad)} catalog i18n problem(s)', file=sys.stderr)
        return 1
    print(f'macOS catalog: {len(seen)} L() msgids all translated in en.po')
    print(f'C catalog: {len(c_seen)} gettext msgids all translated in en.po')
    return 0

if __name__ == '__main__':
    sys.exit(main())
