#!/usr/bin/env python3
from contextlib import ExitStack, contextmanager
import argparse
import errno
from collections import Counter, defaultdict
from datetime import datetime, timezone
import fcntl
import hashlib
import select
import base64
import json
import os
from pathlib import Path
import platform
import re
import shutil
import struct
import subprocess
import tempfile
import time
import traceback


HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
SIZE = (1400, 900)
PLATFORM = {"Darwin": "macos", "Linux": "linux"}.get(platform.system())
ANDROID = {3, 10, 19, 21, *range(71, 80), 86, 54, 119, 131, 132}
CHROME = Path("/Applications/Google Chrome.app/Contents/MacOS/Google Chrome")


class Blocked(Exception):
    pass


class AppLaunchBlocked(Blocked):
    pass


PROTOTYPE_BLOCKED = {
    112: "浏览器原生 prompt 位于网页渲染区域之外，CDP 页面截图无法截取",
    119: "Android 原型终端辅助键条没有 Snippets、主题和 Autocomplete 入口",
}

# Explicit desktop-state equivalence, reviewed against the published triggers.
# These IDs do not inherit a recipe from their numeric suffix. Keep the whole
# contract so a later baseline edit cannot silently reuse a different state.
SCENE_BINDINGS = {
    "SM-N-001": {"driver": 4, "title": "Hosts初始网格", "trigger": "双桌面：刷新→Vault→Hosts",
                 "baseline_viewport": "双桌面1400×900", "theme": "应用 Harbor 经典 + 终端 Harbor 柔雾"},
    "SM-N-002": {"driver": 5, "title": "Hosts列表", "trigger": "双桌面：Hosts→列表图标",
                 "baseline_viewport": "双桌面1400×900", "theme": "应用 Harbor 经典 + 终端 Harbor 柔雾"},
    "SM-N-003": {"driver": 6, "title": "Hosts零结果", "trigger": "全端：Hosts搜索输入???", "search_query": "???",
                 "baseline_viewport": "双桌面1400×900；Android430×1000", "theme": "应用 Harbor 经典 + 终端 Harbor 柔雾"},
    "SM-N-004": {"driver": 16, "title": "Sessions无会话", "trigger": "全端：Android会话；桌面用Palette后开发工具A.section(\"sessions\")", "session_state": "empty",
                 "baseline_viewport": "双桌面1400×900；Android430×1000", "theme": "应用 Harbor 经典 + 终端 Harbor 柔雾"},
    "SM-N-008": {"driver": 38, "title": "Keychain正常", "trigger": "全端：Vault→Keychain / Android凭据",
                 "baseline_viewport": "双桌面1400×900；Android430×1000", "theme": "应用 Harbor 经典 + 终端 Harbor 柔雾"},
    "SM-N-009": {"driver": 97, "title": "Keychain零匹配", "trigger": "双桌面：Keychain搜索???", "search_query": "???",
                 "baseline_viewport": "双桌面1400×900", "theme": "应用 Harbor 经典 + 终端 Harbor 柔雾"},
    "SM-N-012": {"driver": 98, "title": "Forwarding零匹配", "trigger": "全端：Forwarding搜索???", "search_query": "???",
                 "baseline_viewport": "双桌面1400×900；Android430×1000", "theme": "应用 Harbor 经典 + 终端 Harbor 柔雾"},
    "SM-N-013": {"driver": 42, "title": "Snippets默认", "trigger": "全端：Vault→Snippets / 我的→Snippets", "snippet_state": "default",
                 "baseline_viewport": "双桌面1400×900；Android430×1000", "theme": "应用 Harbor 经典 + 终端 Harbor 柔雾"},
    "SM-N-014": {"driver": 99, "title": "Snippets零匹配", "trigger": "全端：Snippets搜索???", "search_query": "???",
                 "baseline_viewport": "双桌面1400×900；Android430×1000", "theme": "应用 Harbor 经典 + 终端 Harbor 柔雾"},
    "SM-N-015": {"driver": 136, "title": "Known默认网格", "trigger": "双桌面：Vault→Known Hosts",
                 "baseline_viewport": "双桌面1400×900", "theme": "应用 Harbor 经典 + 终端 Harbor 柔雾"},
    "SM-N-016": {"driver": 140, "title": "Known列表", "trigger": "双桌面：Known→切换列表",
                 "baseline_viewport": "双桌面1400×900", "theme": "应用 Harbor 经典 + 终端 Harbor 柔雾"},
    "SM-N-018": {"driver": 138, "title": "Known搜索过滤", "trigger": "全端：搜索10.88",
                 "baseline_viewport": "双桌面1400×900；Android430×1000", "theme": "应用 Harbor 经典 + 终端 Harbor 柔雾"},
    "SM-N-019": {"driver": 146, "title": "Known空结果", "trigger": "全端：搜索???", "search_query": "???",
                 "baseline_viewport": "双桌面1400×900；Android430×1000", "theme": "应用 Harbor 经典 + 终端 Harbor 柔雾"},
    "SM-N-021": {"driver": 101, "title": "Logs空结果", "trigger": "全端：Logs搜索???", "search_query": "???",
                 "baseline_viewport": "双桌面1400×900；Android430×1000", "theme": "应用 Harbor 经典 + 终端 Harbor 柔雾"},
    "SM-N-022": {"driver": 102, "title": "Shared本机空与固定Pixel", "trigger": "全端：Vault→共享会话 / 我的→共享会话",
                 "baseline_viewport": "双桌面1400×900；Android430×1000", "theme": "应用 Harbor 经典 + 终端 Harbor 柔雾"},
    "SM-N-054": {"driver": 7, "title": "Hosts分组 全部", "trigger": "双桌面：Hosts→全部 chip", "host_group": "all",
                 "baseline_viewport": "双桌面1400×900", "theme": "应用 Harbor 经典 + 终端 Harbor 柔雾"},
    "SM-N-055": {"driver": 7, "title": "Hosts分组 prod", "trigger": "双桌面：Hosts→prod chip",
                 "baseline_viewport": "双桌面1400×900", "theme": "应用 Harbor 经典 + 终端 Harbor 柔雾"},
    "SM-N-056": {"driver": 7, "title": "Hosts分组 lab", "trigger": "双桌面：Hosts→lab chip", "host_group": "lab",
                 "baseline_viewport": "双桌面1400×900", "theme": "应用 Harbor 经典 + 终端 Harbor 柔雾"},
    "SM-N-057": {"driver": 7, "title": "Hosts分组 local", "trigger": "双桌面：Hosts→local chip", "host_group": "local",
                 "baseline_viewport": "双桌面1400×900", "theme": "应用 Harbor 经典 + 终端 Harbor 柔雾"},
    "SM-N-058": {"driver": 7, "title": "Hosts分组 SSH 隧道", "trigger": "双桌面：Hosts→SSH 隧道 chip", "host_group": "tun",
                 "baseline_viewport": "双桌面1400×900", "theme": "应用 Harbor 经典 + 终端 Harbor 柔雾"},
    "SM-N-059": {"driver": 8, "title": "Hosts排序 按名称", "trigger": "双桌面：Hosts→排序→按名称", "host_sort": "name",
                 "baseline_viewport": "双桌面1400×900", "theme": "应用 Harbor 经典 + 终端 Harbor 柔雾"},
    "SM-N-060": {"driver": 8, "title": "Hosts排序 按最近连接", "trigger": "双桌面：Hosts→排序→按最近连接", "host_sort": "recent",
                 "macos_blocker": "capture_fixture_incomplete: Hosts夹具未配置真实连接历史，不能以全部日期为空的排序冒充基线最近连接状态",
                 "baseline_viewport": "双桌面1400×900", "theme": "应用 Harbor 经典 + 终端 Harbor 柔雾"},
    "SM-N-061": {"driver": 8, "title": "Hosts排序 按协议", "trigger": "双桌面：Hosts→排序→按协议",
                 "baseline_viewport": "双桌面1400×900", "theme": "应用 Harbor 经典 + 终端 Harbor 柔雾"},
    "SM-N-070": {"driver": 81, "title": "New初始", "trigger": "全端：+ / Cmd或CtrlT", "new_tab_state": "initial",
                 "baseline_viewport": "双桌面1400×900；Android430×1000", "theme": "应用 Harbor 经典 + 终端 Harbor 柔雾"},
    "SM-N-071": {"driver": 81, "title": "New过滤有结果", "trigger": "全端：New搜索10.88", "new_tab_state": "filtered",
                 "baseline_viewport": "双桌面1400×900；Android430×1000", "theme": "应用 Harbor 经典 + 终端 Harbor 柔雾"},
    "SM-N-072": {"driver": 81, "title": "New非法零结果", "trigger": "全端：New搜索???（必须非法hostname）", "new_tab_state": "empty",
                 "baseline_viewport": "双桌面1400×900；Android430×1000", "theme": "应用 Harbor 经典 + 终端 Harbor 柔雾"},
    "SM-N-073": {"driver": 81, "title": "New快速无用户名", "trigger": "全端：New搜索new-host.example:2222", "new_tab_state": "quick-host",
                 "baseline_viewport": "双桌面1400×900；Android430×1000", "theme": "应用 Harbor 经典 + 终端 Harbor 柔雾"},
    "SM-N-074": {"driver": 81, "title": "New快速含用户名", "trigger": "全端：New搜索ssh demo@new-host.example:2222", "new_tab_state": "quick-user",
                 "baseline_viewport": "双桌面1400×900；Android430×1000", "theme": "应用 Harbor 经典 + 终端 Harbor 柔雾"},
    "SM-N-075": {"driver": 81, "title": "New搜索focus", "trigger": "全端：打开New自动focus搜索", "new_tab_state": "focus",
                 "baseline_viewport": "双桌面1400×900；Android430×1000", "theme": "应用 Harbor 经典 + 终端 Harbor 柔雾"},
    "SM-N-164": {"driver": 39, "title": "New key默认", "trigger": "全端：Keychain/Android凭据→+ New key",
                 "baseline_viewport": "双桌面1400×900；Android430×1000", "theme": "应用 Harbor 经典 + 终端 Harbor 柔雾"},
    "SM-N-167": {"driver": 41, "title": "New forwarding默认", "trigger": "全端：转发→New forwarding",
                 "baseline_viewport": "双桌面1400×900；Android430×1000", "theme": "应用 Harbor 经典 + 终端 Harbor 柔雾"},
    "SM-N-168": {"driver": 41, "title": "New forwarding类型列表", "trigger": "全端：新建转发→类型下拉",
                 "popup_control": "fwdf-kind",
                 "proto_blocker": "native_popup_capture_unavailable: 原型驱动尚未接入Chrome原生select弹层取证，不能以关闭表单的页面截图冒充展开列表",
                 "baseline_viewport": "双桌面1400×900；Android430×1000", "theme": "应用 Harbor 经典 + 终端 Harbor 柔雾"},
    "SM-N-169": {"driver": 43, "title": "New snippet空字段", "trigger": "全端：Snippets→New snippet", "snippet_state": "new",
                 "baseline_viewport": "双桌面1400×900；Android430×1000", "theme": "应用 Harbor 经典 + 终端 Harbor 柔雾"},
    "SM-N-170": {"driver": 43, "title": "Edit snippet预填", "trigger": "全端：Snippets卡片→wand编辑",
                 "baseline_viewport": "双桌面1400×900；Android430×1000", "theme": "应用 Harbor 经典 + 终端 Harbor 柔雾"},
    "SM-N-171": {"driver": 148, "title": "Known详情", "trigger": "双桌面：桌面Known卡/表格行→详情；Android无此入口",
                 "baseline_viewport": "双桌面1400×900", "theme": "应用 Harbor 经典 + 终端 Harbor 柔雾"},
    "SM-N-176": {"driver": 154, "title": "PromptKnown", "trigger": "全端：Known→Import",
                 "baseline_viewport": "双桌面1400×900；Android430×1000", "theme": "应用 Harbor 经典 + 终端 Harbor 柔雾"},
    "SM-N-259": {"driver": 150, "title": "KnownHost确认框", "trigger": "全端：Known→垃圾桶→确认框",
                 "baseline_viewport": "双桌面1400×900；Android430×1000", "theme": "应用 Harbor 经典 + 终端 Harbor 柔雾"},
    "SM-N-260": {"driver": 152, "title": "KnownHost确认后UndoToast", "trigger": "全端：Known→垃圾桶→确认后UndoToast",
                 "baseline_viewport": "双桌面1400×900；Android430×1000", "theme": "应用 Harbor 经典 + 终端 Harbor 柔雾"},
    "SM-N-256": {"driver": 90, "title": "Snippet确认框", "trigger": "全端：Snippets→行垃圾桶→确认框", "snippet_state": "delete-confirm",
                 "baseline_viewport": "双桌面1400×900；Android430×1000", "theme": "应用 Harbor 经典 + 终端 Harbor 柔雾"},
    "SM-N-257": {"driver": 90, "title": "Snippet确认后UndoToast", "trigger": "全端：Snippets→行垃圾桶→确认后UndoToast", "snippet_state": "delete-undo",
                 "baseline_viewport": "双桌面1400×900；Android430×1000", "theme": "应用 Harbor 经典 + 终端 Harbor 柔雾"},
    "SM-N-258": {"driver": 90, "title": "Snippet点击撤销恢复", "trigger": "全端：Snippets→行垃圾桶→点击撤销恢复", "snippet_state": "delete-restored",
                 "baseline_viewport": "双桌面1400×900；Android430×1000", "theme": "应用 Harbor 经典 + 终端 Harbor 柔雾"},
    "SM-N-267": {"driver": 84, "title": "Forwarding拆分菜单", "trigger": "全端：New forwarding▾",
                 "baseline_viewport": "双桌面1400×900；Android430×1000", "theme": "应用 Harbor 经典 + 终端 Harbor 柔雾"},
    "SM-N-266": {"driver": 83, "title": "Keychain拆分菜单", "trigger": "双桌面：New key▾",
                 "baseline_viewport": "双桌面1400×900", "theme": "应用 Harbor 经典 + 终端 Harbor 柔雾"},
    "SM-N-268": {"driver": 85, "title": "Snippet拆分菜单", "trigger": "全端：New snippet▾",
                 "baseline_viewport": "双桌面1400×900；Android430×1000", "theme": "应用 Harbor 经典 + 终端 Harbor 柔雾"},
    "SM-N-296": {"driver": 158, "title": "Known导入无新增Toast", "trigger": "全端：Import已存在host行→确定",
                 "baseline_viewport": "双桌面1400×900；Android430×1000", "theme": "应用 Harbor 经典 + 终端 Harbor 柔雾"},
}

# Each published theme row requires all five independently captured states.
for _number, _name, _theme in (
        (11, 'Harbor经典', 'harbor-light'), (44, '极地白霜', 'nordic-mist'),
        (77, '暖砂纸韵', 'warm-sand'), (110, '午夜深蓝', 'midnight-slate'),
        (143, '石墨极客', 'graphite-pro'), (176, '松林夜色', 'forest-night')):
    SCENE_BINDINGS[f'SM-V4-{_number:03d}'] = {
        'driver': 136, 'title': _name + ' / Known网格列表详情',
        'trigger': '当前应用→Known grid/card-hover→list/row-hover→detail，逐一截；每个列出子态独立取图。',
        'baseline_viewport': '双桌面1400×900；Android430×1000',
        'theme': f'应用 {_name}（{_theme}）+ 终端 Harbor 柔雾（harbor）',
        'app_theme': _theme, 'variants': ['grid', 'card-hover', 'list', 'row-hover', 'detail'],
    }
    SCENE_BINDINGS[f'SM-V4-{_number-1:03d}'] = {
        'driver': 42, 'title': _name + ' / Snippets',
        'trigger': '当前应用→Snippets，卡hover/active/scope tag/代码块/空搜索分别截；每个列出子态独立取图。',
        'baseline_viewport': '双桌面1400×900；Android430×1000',
        'theme': f'应用 {_name}（{_theme}）+ 终端 Harbor 柔雾（harbor）',
        'app_theme': _theme, 'variant_parameter': 'snippet_state',
        'variants': ['card-hover', 'card-active', 'scope-tag', 'code-block', 'empty-search'],
    }
    for _offset, _driver, _title, _trigger, _states in (
            (5, 5, 'Hosts列表状态', '当前应用→Hosts list→整行hover/操作按钮hover/分组tag，分别截；每个列出子态独立取图。', ['row-hover', 'action-hover', 'group-tag']),
            (4, 4, 'Hosts搜索与空态', '当前应用→搜索框focus/输入无匹配/清除筛选分别截；每个列出子态独立取图。', ['search-focus', 'no-match', 'clear-filter'])):
        SCENE_BINDINGS[f'SM-V4-{_number-_offset:03d}'] = {
            'driver': _driver, 'title': _name + ' / ' + _title, 'trigger': _trigger,
            'baseline_viewport': '双桌面1400×900；Android430×1000',
            'theme': f'应用 {_name}（{_theme}）+ 终端 Harbor 柔雾（harbor）',
            'app_theme': _theme, 'variant_parameter': 'host_variant', 'variants': _states,
        }


def read_matrix(path):
    parts = path.read_text(encoding="utf-8").split("## 截图矩阵表\n", 1)
    if len(parts) != 2:
        raise ValueError(f"{path}: missing screenshot matrix section")
    matrix = parts[1]
    rows = []
    details = {}
    for line in matrix.splitlines():
        if not line.lstrip().startswith("| SM-"):
            continue
        cells = re.split(r"\s+\|\s+", line.strip().strip("|").strip())
        if len(cells) != 5:
            raise ValueError(f"{path}: malformed screenshot matrix row: {line}")
        key, title = cells[0].split(" ", 1)
        if not re.fullmatch(r"SM-(?:\d{2,}|[A-Z][A-Z0-9]*-\d+)", key) or not title.strip():
            raise ValueError(f"{path}: invalid scene ID or title: {cells[0]}")
        if key in details:
            raise ValueError(f"{path}: duplicate screenshot scene ID: {key}")
        rows.append((key, title, cells[1]))
        details[key] = {"baseline_viewport": cells[2], "theme": cells[3], "source": cells[4]}
    if not rows:
        raise ValueError(f"{path}: empty screenshot matrix")
    # Legacy releases published a complete numeric range. New baselines retain
    # only applicable legacy rows and add independent N/V4 namespaces.
    if all(re.fullmatch(r"SM-\d+", key) for key, _, _ in rows):
        maximum = max(int(key[3:]) for key, _, _ in rows)
        expected = [f"SM-{n:02d}" for n in range(1, maximum+1)]
        if maximum not in (135, 159, 191) or [row[0] for row in rows] != expected:
            raise ValueError(f"{path}: expected an ordered legacy SM-01–135, SM-01–159 or SM-01–191 matrix")
    return {key: {"title": title.strip(), "trigger": trigger.strip(), **details[key]} for key, title, trigger in rows}


def recipe_number(scene_id, scene=None, target=None):
    if scene_id in SCENE_BINDINGS:
        binding = SCENE_BINDINGS[scene_id]
        if target not in (None, "macos", "proto-mac"):
            raise Blocked("recipe_platform_unverified: 本轮绑定只核对macOS，另一平台仍待接入")
        if scene is not None and any(scene.get(key) != binding[key]
                                     for key in ("title", "trigger", "baseline_viewport", "theme")):
            raise Blocked("capture_recipe_baseline_mismatch: 场景标题、触发路径、视口或主题已变化，需重新核对配方绑定")
        return binding["driver"]
    if re.fullmatch(r"SM-\d+", scene_id):
        number = int(scene_id[3:])
        if 1 <= number <= 191 and scene_id == f"SM-{number:02d}":
            return number
    raise Blocked("missing_capture_recipe: 该场景尚无独立且已核验的截图驱动配方；不得复用同尾号的旧场景")


def has_recipe(scene_id, scene, target):
    try:
        recipe_number(scene_id, scene, target)
        return True
    except Blocked:
        return False


def recipe_provenance(scene_id, result):
    if scene_id not in SCENE_BINDINGS:
        return result
    return {**result, "recipe_binding": {"scene_id": scene_id,
            "driver_scene_id": f"SM-{SCENE_BINDINGS[scene_id]['driver']:02d}",
            "parameters": recipe_parameters(scene_id),
            "basis": "explicit desktop page-state equivalence; visual audit remains separate",
            **({'required_variants': SCENE_BINDINGS[scene_id]['variants'],
                'variant_parameter': SCENE_BINDINGS[scene_id].get('variant_parameter', 'known_variant')}
               if 'variants' in SCENE_BINDINGS[scene_id] else {})}}


def recipe_parameters(scene_id):
    binding = SCENE_BINDINGS.get(scene_id, {})
    return {key: binding[key] for key in ("search_query", "host_group", "host_sort", "popup_control", "snippet_state", "session_state", "new_tab_state", "app_theme") if key in binding}


def scene_blocker(scene_id, target):
    return SCENE_BINDINGS.get(scene_id, {}).get(target + '_blocker')


def mac_scope_blocker(scene_id, scene):
    # Approved native variants of old phone references keep their explicit
    # recipe contract (for example SM-72). Only new independent rows use this
    # metadata check before deciding whether a driver is missing.
    if not scene or re.fullmatch(r"SM-\d+", scene_id):
        return None
    viewport = scene.get("baseline_viewport", "")
    if viewport.startswith("Android") and not any(value in viewport for value in ("桌面", "macOS", "Linux")):
        return "platform_out_of_scope: 基线明确为 Android 专属；本轮 macOS 不验收"
    if "Linux模式" in viewport and "macOS" not in viewport and "双桌面" not in viewport:
        return "platform_out_of_scope: 基线明确为 Linux 专属；本轮 macOS 不验收"
    return None


def planned_result(scene_id, target, scene=None, prototype_mode="mac"):
    try:
        if target == "macos" or target == "proto" and prototype_mode == "mac":
            if reason := mac_scope_blocker(scene_id, scene):
                return {"status": "blocked", "reason": reason}
        number = recipe_number(scene_id, scene, "proto-" + prototype_mode if target == "proto" else target)
        reason = scene_blocker(scene_id, target) or (PROTOTYPE_BLOCKED.get(number) if target == "proto" else app_blocker(number, target))
        return recipe_provenance(scene_id, {"status": "blocked", "reason": reason or "not_attempted: 已登记驱动配方，尚未执行截图"})
    except Blocked as error:
        return {"status": "blocked", "reason": str(error)}


def png_size(path):
    if path.is_file():
        with path.open("rb") as image:
            header = image.read(24)
        if len(header) == 24 and header[:16] == b"\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR":
            return struct.unpack(">II", header[16:24])
    raise Blocked("截图接口未生成有效 PNG")


class Prototype:
    """Own one headless Chrome and exchange line-delimited requests with CDP."""
    def __init__(self, stack, chrome, mode, foreground=False):
        self.mode = mode
        if not shutil.which("node"):
            raise Blocked("原型截图依赖缺失: Node.js (>=18)")
        if not chrome or not Path(chrome).is_file():
            raise Blocked("找不到 Chrome/Chromium，请设置 --chrome")
        self.logs = stack.enter_context(tempfile.TemporaryFile(mode="w+"))
        self.process = subprocess.Popen(
            ["node", str(HERE / "prototype.mjs"), str(chrome), str(ROOT),
             "foreground" if foreground else "headless"],
            stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=self.logs, text=True)
        stack.callback(self.close)
        result = self.receive(20)
        if not result.get("ready"):
            raise Blocked(result.get("error", "Chrome 调试管道启动失败"))

    def receive(self, timeout=20):
        if not select.select([self.process.stdout], [], [], timeout)[0]:
            raise Blocked("Chrome 调试驱动超时")
        line = self.process.stdout.readline()
        if not line:
            self.logs.seek(0)
            raise Blocked("Chrome 调试驱动已退出: " + self.logs.read(2000))
        return json.loads(line)

    def capture(self, n, output, *, search_query=None, host_group=None, host_sort=None, snippet_state=None, session_state=None, new_tab_state=None, app_theme=None, known_variant=None, host_variant=None):
        mode = ("mac" if n % 2 == 0 else "linux") if 136 <= n <= 191 else "android" if n in ANDROID else {1: "mac", 2: "linux"}.get(n, self.mode)
        request = dict(id=n, mode=mode, output=str(output))
        if search_query is not None:
            request["searchQuery"] = search_query
        if host_group is not None:
            request['hostGroup'] = host_group
        if host_sort is not None:
            request['hostSort'] = host_sort
        if snippet_state is not None:
            request['snippetState'] = snippet_state
        if session_state is not None:
            request['sessionState'] = session_state
        if new_tab_state is not None:
            request['newTabState'] = new_tab_state
        if app_theme is not None:
            request['appTheme'] = app_theme
        if known_variant is not None:
            request['knownVariant'] = known_variant
        if host_variant is not None:
            request['hostVariant'] = host_variant
        self.process.stdin.write(json.dumps(request) + "\n")
        self.process.stdin.flush()
        result = self.receive(30)
        if not result.get("ok"):
            raise Blocked(result.get("error", "Chrome screenshot failed"))
        return {key: value for key, value in result.items() if key != "ok"}

    def close(self):
        if self.process.poll() is None:
            try:
                self.process.stdin.write('{"quit":true}\n')
                self.process.stdin.flush()
                self.process.wait(timeout=4)
            except (BrokenPipeError, subprocess.TimeoutExpired):
                stop(self.process)


def app_env(data):
    return dict(os.environ, HARBOR_DATA_DIR=str(data), HARBOR_DEMO="1", HARBOR_DEV_ACTIONS="1",
                HARBOR_DEK_FILE="1", HARBOR_CAPTURE_PANEL_DIR=str(data), XDG_CONFIG_HOME=str(data / "config"),
                XDG_DATA_HOME=str(data / "xdg"), XDG_CACHE_HOME=str(data / "cache"), ZDOTDIR=str(data))


def run(args, env=None, timeout=12):
    result = subprocess.run(args, env=env, cwd=ROOT, capture_output=True, text=True, timeout=timeout)
    if result.returncode:
        raise Blocked(f"{Path(args[0]).name}: {result.stderr.strip() or result.stdout.strip() or result.returncode}")
    return result.stdout.strip()


def stop(process):
    if process.poll() is None:
        process.terminate()
        try:
            process.wait(timeout=3)
        except subprocess.TimeoutExpired:
            process.kill()
            process.wait()


def capture_native_window_from_desktop(dev, output, env):
    """Keep the system window PNG's pixels and ICC profile for color checks."""
    windows = json.loads(dev('ui-windows'))
    main = next((w for w in windows if w['class'] == 'MainWindow' and w['visible']), None)
    if main is None:
        raise Blocked('Desktop color capture requires a visible Harbor main window')
    number = main['number']
    if not isinstance(number, int) or not 0 < number < 2**32:
        raise Blocked('Invalid Harbor main window number')
    # Exclude attached IME/tooltip windows: their family bounds can exceed
    # the main frame by a few pixels even with shadows disabled.
    run(['/usr/sbin/screencapture', '-x', '-o', '-a', '-l', str(number), str(output)], env)
    values = list(map(float, re.findall(r'-?\d+(?:\.\d+)?', main['frame'])))
    if len(values) != 4:
        raise Blocked('Invalid Harbor main window frame')
    expected = tuple(round(value) for value in values[2:])
    if png_size(output) not in (expected, tuple(value * 2 for value in expected)):
        raise Blocked('System color capture does not match the Harbor window dimensions')
    return main


def capture_native_panel_from_desktop(dev, output, env):
    return capture_native_overlays_from_desktop(dev, output, env, ('NSSavePanel', 'NSOpenPanel'), 'file panel')


def capture_native_menu_from_desktop(dev, output, env):
    return capture_native_overlays_from_desktop(dev, output, env, ('NSPopupMenuWindow',), 'popup menu')


def prepare_notification_probe(env):
    source = HERE / 'notification-windows.swift'
    cache = ROOT / '.cache/capture-ui-diff'
    cache.mkdir(parents=True, exist_ok=True)
    binary = cache / ('notification-windows-' + hashlib.sha256(source.read_bytes()).hexdigest()[:16])
    if not binary.exists():
        run(['/usr/bin/swiftc', '-module-cache-path', str(cache/'swift-modules'), str(source), '-o', str(binary)], env, timeout=60)
    return binary


def capture_native_notification_from_desktop(dev, output, env, probe):
    """Capture actual OS windows via the desktop parent's existing consent."""
    from PIL import Image
    windows = json.loads(dev('ui-windows'))
    main = next((w for w in windows if w['class']=='MainWindow' and w['visible']), None)
    if main is None:raise Blocked('No visible Harbor main window for notification capture')
    deadline = time.monotonic()+8
    while True:
        rows = json.loads(run([str(probe), str(main['number'])], env))
        parent = next((w for w in rows if w['role']=='main'), None)
        # Notification Center also owns desktop widgets and full-display
        # surfaces. Those must never stand in for the expected OS banner.
        banners = [w for w in rows if w['role']=='notification' and w.get('layer',0)>=0 and 280<=w['frame'][2]<=800 and 30<=w['frame'][3]<=400]
        if parent is not None and len(banners)==1:break
        if time.monotonic()>=deadline:break
        time.sleep(.1)
    evidence = ROOT/'.shots/ui-fixes-macos/macos/SM-134-system-windows.json'
    evidence.parent.mkdir(parents=True,exist_ok=True)
    evidence.write_text(json.dumps({'coordinate_system':'Quartz global points','windows':rows,
        'authorization':dev('notif-auth'),'system_post_calls':dev('sysnotifs')},indent=2)+'\n')
    if parent is None or len(banners)!=1:raise Blocked('Actual Notification Center banner is not visible or is ambiguous: '+json.dumps(rows))
    mx,my,mw,mh = parent['frame'];bx,by,bw,bh = banners[0]['frame']
    if bx<mx or by<my or bx+bw>mx+mw or by+bh>my+mh:
        raise Blocked('Actual system banner lies outside the Harbor capture frame: '+json.dumps(rows))
    canvas = None; profile = None
    for index,window in enumerate([parent,banners[0]]):
        number=window['number']
        if not isinstance(number,int) or not 0<number<2**32:raise Blocked('Invalid native notification window ID')
        path=output.parent/f'notification-window-{index}.png'
        run(['/usr/sbin/screencapture','-x','-o','-a','-l',str(number),str(path)],env)
        x,y,w,h=window['frame'];size=(round(w),round(h));actual=png_size(path)
        if actual not in (size,tuple(v*2 for v in size)):raise Blocked('Native notification window size mismatch')
        with Image.open(path) as source:
            image=source.convert('RGBA').resize(size,Image.Resampling.LANCZOS)
            if index==0:canvas=image;profile=source.info.get('icc_profile')
            else:canvas.alpha_composite(image,(round(x-mx),round(y-my)))
    canvas.save(output,**({'icc_profile':profile} if profile else {}))


def capture_native_overlays_from_desktop(dev, output, env, classes, description):
    """Use the desktop parent's existing capture consent, for these windows only.

    Ad-hoc app rebuilds change the code hash used by TCC. This does not change
    permissions or capture the display: each image is addressed by a window ID
    reported by this isolated app's own DEBUG socket.
    """
    from PIL import Image
    windows = json.loads(dev('ui-windows'))
    main = next((w for w in windows if w['class'] == 'MainWindow' and w['visible']), None)
    panels = [w for w in windows if w['class'] in classes and w['visible']]
    if main is None or not panels:
        raise Blocked('Desktop window capture requires a visible Harbor main window and native ' + description)
    def frame(window):
        values = list(map(float, re.findall(r'-?\d+(?:\.\d+)?', window['frame'])))
        if len(values) != 4: raise Blocked('Invalid native window frame')
        return values
    mx, my, mw, mh = frame(main)
    canvas = None
    for index, window in enumerate([main, *panels]):
        number = window['number']
        if not isinstance(number, int) or not 0 < number < 2**32:
            raise Blocked('Invalid Harbor native window number')
        path = output.parent / f'native-window-{index}.png'
        run(['/usr/sbin/screencapture', '-x', '-o', '-l', str(number), str(path)], env)
        actual = png_size(path)
        x, y, width, height = frame(window)
        expected = (round(width), round(height))
        main_size = (round(mw), round(mh))
        # macOS may resolve a remote file-panel window ID to its complete
        # parent-window family. That image is already in the main frame.
        family = index > 0 and actual in (main_size, tuple(value * 2 for value in main_size))
        if family: expected = main_size
        if actual not in (expected, tuple(value * 2 for value in expected)):
            raise Blocked(f'Native window capture has unexpected dimensions: {actual} vs {expected}')
        with Image.open(path) as source:
            image = source.convert('RGBA').resize(expected, Image.Resampling.LANCZOS)
        if index == 0 or family: canvas = image
        else: canvas.alpha_composite(image, (round(x - mx), round(mh - (y - my) - height)))
    canvas.save(output)


def wait_for(check, reason, timeout=8):
    end = time.monotonic() + timeout
    while time.monotonic() < end:
        if result := check():
            return result
        time.sleep(0.05)
    raise Blocked(reason)


def compose_narrow_mac_capture(output):
    """Place an unscaled 900pt window on the same 1400pt canvas as SM-80's iframe."""
    from PIL import Image
    with Image.open(output) as source:
        if source.size not in ((900, 900), (1800, 1800)):
            raise Blocked(f"SM-80 actual window capture is {source.size}, expected 900x900 points")
        window = source.convert('RGB')
        if window.size == (1800, 1800):
            window = window.resize((900, 900), Image.Resampling.LANCZOS)
        canvas = Image.new('RGB', SIZE, (237, 241, 244))
        canvas.paste(window, (250, 0))
        canvas.save(output)


def ensure_mac_foreground(bundle, read_focus, reactivate, env):
    """Confirm actual AppKit state; NSApp.activate alone can be refused."""
    focus = {}
    for attempt in range(12):
        focus = read_focus()
        if focus.get('appActive') and focus.get('keyWindow'):
            return
        if attempt == 11:
            break
        if attempt == 0 and bundle.suffix == '.app' and bundle.is_dir():
            run(['/usr/bin/open', '-a', str(bundle)], env)
        reactivate()
        time.sleep(.15)
    raise Blocked('Harbor did not become the actual active/key application: ' + json.dumps(focus))


def verify_mac_bundle_signature(bundle, env):
    if bundle.suffix == '.app':
        try:
            run(['/usr/bin/codesign','--verify','--deep','--strict',str(bundle)],env)
        except Blocked as error:
            raise Blocked('Invalid macOS app bundle signature; re-sign the complete bundle after replacing its executable: '+str(error)) from error


def complete_mac_capture(dev, *, verify_components=False):
    # Finalizing the chosen frame is part of capture (e.g. a saved transition
    # frame). The broad checks can navigate, resize and mutate the isolated
    # Vault, so run them only when explicitly requested for a focused batch.
    finalize = getattr(dev, 'finalize_capture', None)
    frame = finalize() if finalize else {}
    if verify_components:
        checks = dev.after_capture()
        verification = {**checks, 'status': 'passed'}
    else:
        verification = {'status': 'not_run', 'reason': 'component_checks_not_requested',
                        'note': 'PNG is scene evidence; layout, behavior and visual acceptance remain separate.'}
    return {**verification, **frame}


def capture_mac(n, binary, data, output, foreground=False, *, search_query=None, host_group=None, host_sort=None, popup_control=None, snippet_state=None, session_state=None, new_tab_state=None, app_theme=None, known_variant=None, host_variant=None, native_window=False, verify_components=False):
    from native import mac_recipe, fixture_provenance

    env = app_env(data)
    bundle = binary.parent.parent.parent
    verify_mac_bundle_signature(bundle, env)
    notification_probe = prepare_notification_probe(env) if n == 134 and foreground else None
    commands = []
    resources = ExitStack()
    application_pid = None

    def dev(command):
        # Recovery extras use disposable words; keep even these out of manifests.
        recorded = re.sub(r'^(dialog-fill recovery-word-\d+) .*$', r'\1 [redacted disposable recovery fixture]', command)
        commands.append(recorded)
        verb, _, rest = command.partition(" ")
        if verb == "dialog-fill":
            field, _, text = rest.partition(" ")
            rest = field + " " + base64.b64encode(text.encode()).decode()
        result = run([str(ROOT / "scripts/dev-mac.sh"), verb, rest], env)
        if not result or result.startswith("ERR") or "\nTIMEOUT" in result:
            raise Blocked(f"macOS {command}: {result or 'dev.sock 没有响应'}")
        if verb in ('ui-click','ui-menu'):
            time.sleep(.15)
        if verb == 'activate':
            ensure_mac_foreground(bundle,
                lambda: json.loads(dev('ui-focus-info')),
                lambda: run([str(ROOT / 'scripts/dev-mac.sh'), 'activate'], env), env)
        return result.removeprefix("OK ")

    dev.capture_output = output
    dev.resources = resources
    dev.capture_native_panel = lambda destination: capture_native_panel_from_desktop(dev, destination, env)
    dev.capture_native_window = lambda destination: capture_native_window_from_desktop(dev, destination, env)
    with (data / 'app.log').open('w+b') as logs:
        # Lang.loadStartupSetting ignores UserDefaults when HARBOR_DATA_DIR is set.
        (data / "language").write_text("zh_CN\n", encoding="utf-8")
        arguments = ["-NSNavLastRootDirectory", str(data),
                     "-NSNavLastCurrentDirectory", str(data)]
        command = [str(binary), *arguments]
        launch_services = (foreground or n == 134) and bundle.suffix == '.app'
        if launch_services:
            # Use the normal desktop activation path for foreground keyboard
            # captures as well as native notifications. Repeated executable
            # launches can lose activation eligibility during native menus.
            # Keep data/env isolated and track only this instance's socket PID.
            command = ['/usr/bin/open', '-n', '-W', '--stdout', str(data / 'app.log'),
                       '--stderr', str(data / 'app.log')]
            for key in ('HARBOR_DATA_DIR', 'HARBOR_DEMO', 'HARBOR_DEV_ACTIONS',
                        'HARBOR_DEK_FILE', 'HARBOR_CAPTURE_PANEL_DIR', 'XDG_CONFIG_HOME',
                        'XDG_DATA_HOME', 'XDG_CACHE_HOME', 'ZDOTDIR'):
                command.extend(['--env', key + '=' + env[key]])
            command.extend([str(bundle), '--args', *arguments])
        process = subprocess.Popen(command, cwd=ROOT, env=env,
                                   stdin=subprocess.DEVNULL, stdout=logs, stderr=subprocess.STDOUT)
        try:
            def ready():
                nonlocal application_pid
                if process.poll() is not None:
                    raise Blocked(f"Harbor 退出，进程状态为 {process.returncode}")
                if not (data / 'dev.sock').exists():
                    return False
                state = json.loads(dev('state'))
                if not state:
                    return False
                if launch_services:
                    if Path(state.get('bundlePath', '')).resolve() != bundle.resolve():
                        raise AppLaunchBlocked('LaunchServices returned an unexpected application identity')
                    application_pid = int(state['pid'])
                return True

            try:
                wait_for(ready, "Harbor DEBUG 调试窗口或 dev.sock 未就绪")
            except (Blocked, subprocess.TimeoutExpired) as error:
                logs.seek(0)
                details = logs.read(4096).decode(errors="replace").strip().splitlines()
                raise AppLaunchBlocked(f"macOS APP 启动失败: {error}" + (f" ({details[0]})" if details else "")) from error
            dev("resize 1400 900")
            if foreground:
                dev("activate")
                if n in (81,82,83,84,85):
                    for attempt in range(3):
                        try:
                            wait_for(lambda: json.loads(dev('state')).get('appActive'),
                                     'Harbor did not become active before opening its transient menu', timeout=2)
                            break
                        except Blocked:
                            if attempt == 2: raise
                            dev('activate')
            extra = mac_recipe(n, dev, data, search_query=search_query, host_group=host_group, host_sort=host_sort, popup_control=popup_control, snippet_state=snippet_state, session_state=session_state, new_tab_state=new_tab_state, app_theme=app_theme, known_variant=known_variant, host_variant=host_variant)
            if n == 80:
                layout = json.loads(dev('ui-layout'))
                if layout['viewportWidth'] != 900 or layout['viewportHeight'] != 900:
                    raise Blocked('SM-80 did not reach the actual 900x900 viewport: ' + str(layout))
            time.sleep(0.2)
            result = dev(f"snapshot {output}")
            if result.endswith("+sheet"):
                png_size(Path(f"{output}.sheet.png"))
            capture_method = "AppKit view tree and actual child-window frames"
            composite = dev(f"snapshot-ui {output}")
            overlays = int(composite.split('overlays=')[-1])
            if native_window and overlays == 0 and extra not in ('sheet', 'window', 'menu', 'screen', 'notification'):
                extra = 'screen'
            if extra == 'notification' and foreground:
                capture_native_notification_from_desktop(dev, output, env, notification_probe)
                capture_method = 'macOS desktop screencapture of isolated Harbor and actual Notification Center window IDs at their actual frames'
            elif (extra in ("sheet", "window") and overlays == 0) or extra in ("menu", "screen", "notification"):
                capture_method = "ScreenCaptureKit isolated Harbor windows within the main frame"
                screen_command = "snapshot-screen-notification" if extra == "notification" else "snapshot-screen"
                try:
                    dev(f"{screen_command} {output}")
                    deadline = time.monotonic()+60
                    while time.monotonic()<deadline:
                        screen_state=dev('snapshot-screen-state')
                        if screen_state.startswith('OK') or screen_state.startswith('captured'):break
                        if screen_state.startswith('ERR'): raise Blocked(screen_state)
                        time.sleep(.1)
                    else: raise Blocked('System screenshot did not complete: ' + screen_state)
                except Blocked as error:
                    if not foreground or 'ERR screen-recording-permission-required' not in str(error): raise
                    windows = json.loads(dev('ui-windows'))
                    has_panel = any(w.get('visible') and w.get('class') in ('NSOpenPanel', 'NSSavePanel') for w in windows)
                    if extra == 'menu':
                        capture_native_menu_from_desktop(dev, output, env)
                        capture_method = 'macOS screencapture of isolated Harbor main/popup-menu window IDs, composited at actual frames'
                    elif extra == 'screen' and not has_panel:
                        capture_native_window_from_desktop(dev, output, env)
                        capture_method = 'macOS screencapture of isolated Harbor main window ID'
                    else:
                        capture_native_panel_from_desktop(dev, output, env)
                        capture_method = 'macOS screencapture of isolated Harbor main/native-panel window IDs, composited at actual frames'
            actual = png_size(output)
            if n == 80:
                compose_narrow_mac_capture(output)
                capture_method += '; actual 900x900pt window centered unscaled on 1400x900 canvas'
            elif actual == tuple(pixels * 2 for pixels in SIZE):
                run(["sips", "-z", "900", "1400", str(output)])
            verification = complete_mac_capture(dev, verify_components=verify_components)
            if isinstance(verification, dict) and verification.get('transient_frame'):
                capture_method = verification['capture_method']
        except Exception as error:
            evidence = {"commands": commands.copy()}
            for name in ("state", "dialogs", "sftp", "rd", "ui-menu-info", "ui-windows", "hier 18"):
                try: evidence[name] = dev(name)
                except Exception: pass
            logs.seek(0)
            evidence['app_log'] = logs.read().decode(errors='replace')[-8000:]
            error.capture_evidence = evidence
            raise
        finally:
            if launch_services and application_pid is not None and process.poll() is None:
                try:
                    os.kill(application_pid, 15)
                except ProcessLookupError:
                    pass
            stop(process)
            resources.close()
    return {"commands": commands, "composited_overlays": overlays,
            "capture_method": capture_method, "fixtures": fixture_provenance(n),
            "verification": verification,
            "launch_method": 'LaunchServices app bundle' if launch_services else 'executable'}


def capture_linux(n, binary, data, output):
    from native import LINUX, LINUX_ACTIONS

    actions = LINUX_ACTIONS.get(n, ())
    for command in ("xvfb-run", "xdotool", "dbus-run-session", "gdbus", "timeout"):
        if not shutil.which(command):
            raise AppLaunchBlocked(f"Linux 截图依赖缺失: {command}")
    env = dict(app_env(data), GDK_BACKEND="x11")
    script = '''
set -eu
output=$1
action_count=$2
shift 2
actions=("${@:1:action_count}")
shift "$action_count"
if [ "$action_count" -eq 0 ]; then
    set -- "$@" "--screenshot=$output" --screenshot-delay=2400
fi
"$@" &
app=$!
trap 'kill "$app" 2>/dev/null || true' EXIT
window=$(xdotool search --sync --onlyvisible --pid "$app" | head -n 1)
xdotool windowsize --sync "$window" 1400 900
if [ "$action_count" -eq 0 ]; then
    wait "$app"
else
    gdbus wait --session --timeout 6 dev.harbor.Harbor
    call_action() {
        gdbus call --session --dest dev.harbor.Harbor --object-path /dev/harbor/Harbor \
            --method org.gtk.Actions.Activate "$1" "[<$2>]" "{}" >/dev/null
    }
    for step in "${actions[@]}"; do
        call_action "${step%%=*}" "${step#*=}"
    done
    sleep 0.5
    call_action shot "'$output'"
fi
'''
    run(["timeout", "18", "dbus-run-session", "--", "xvfb-run", "-a", "-s", "-screen 0 1400x900x24",
         "bash", "-c", script, "capture", str(output), str(len(actions)), *actions, str(binary),
         *LINUX.get(n, ())], env, timeout=22)
    return {}


def app_blocker(n, target):
    from native import MAC, MAC_BLOCKED, MAC_NATIVE_EQUIVALENTS, LINUX, LINUX_ACTIONS

    if n in (25,26,28,30,31,32,119):
        return "99ea8d6 已明确退役此界面，不再截图旧入口"
    if 136 <= n <= 191:
        if target == "macos":
            return None if n % 2 == 0 else "基线指定 Linux；本轮仅执行 macOS 场景"
        return "Linux 新场景本轮未执行"
    if n in ANDROID and not (target == "macos" and n in MAC_NATIVE_EQUIVALENTS):
        return "基线要求 Android 原生界面，当前为桌面 APP"
    if (n, target) in {(1, "linux"), (2, "macos")}:
        return "基线指定另一桌面平台"
    if n == 80 and target != "macos":
        return "该断点要求窗口宽度不超过 900，APP 截图固定窗口宽度为 1400"
    if target == "macos" and n not in MAC:
        return MAC_BLOCKED.get(n, "现有 macOS 调试入口缺少该状态的已验证驱动步骤")
    if target == "linux" and n not in LINUX and n not in LINUX_ACTIONS:
        return "现有 Linux 调试入口缺少该状态的已验证驱动步骤"
    return None


def cleanup_capture_directory(directory):
    # PTY children can finish writing isolated shell history just after Harbor
    # exits. Retry that bounded teardown race; surface permissions/other errors.
    deadline = time.monotonic() + 3
    while True:
        try:
            shutil.rmtree(directory)
            return
        except FileNotFoundError:
            if not Path(directory).exists():
                return
        except OSError as error:
            if error.errno not in (errno.ENOTEMPTY, errno.EBUSY):
                raise
            if time.monotonic() >= deadline:
                raise
        if time.monotonic() >= deadline:
            raise OSError(errno.ENOTEMPTY, "Capture directory did not settle", str(directory))
        time.sleep(.05)


@contextmanager
def capture_directory():
    directory = tempfile.mkdtemp(prefix="hb-shot-", dir="/tmp")
    try:
        yield directory
    finally:
        cleanup_capture_directory(directory)


def capture_one(n, output, capture):
    sheet = Path(f"{output}.sheet.png")
    output.unlink(missing_ok=True)
    sheet.unlink(missing_ok=True)
    try:
        with capture_directory() as directory:
            data = Path(directory)
            staged = data / "shot.png"
            extra = capture(n, staged, data)
            actual = png_size(staged)
            if actual != SIZE:
                raise Blocked(f"PNG 实际尺寸 {actual[0]}×{actual[1]}，要求 1400×900")
            shutil.move(staged, output)
            companion = Path(f"{staged}.sheet.png")
            if companion.is_file():
                shutil.move(companion, sheet)
                extra["sheet"] = str(sheet.relative_to(output.parents[1]))
                extra["sheet_note"] = "原生 hook 额外保存的独立 sheet；主 PNG 使用实际子窗口坐标合成或系统窗口区域截图。"
        artifacts = []
        for image in (output, sheet):
            if image.is_file():
                width, height = png_size(image)
                artifacts.append({"path": str(image.relative_to(output.parents[1])),
                                  "width": width, "height": height,
                                  "sha256": hashlib.sha256(image.read_bytes()).hexdigest()})
        return {"status": "captured", "path": str(output.relative_to(output.parents[1])),
                "artifacts": artifacts, **extra}
    except Exception as error:
        output.unlink(missing_ok=True)
        sheet.unlink(missing_ok=True)
        reason = str(error).strip().splitlines()
        return {"status": "blocked", "reason": reason[0] if reason else type(error).__name__, "traceback": traceback.format_exc(), "evidence": getattr(error, "capture_evidence", {})}


def write_blocked(out, matrix):
    groups = defaultdict(list)
    for scene_id, entry in matrix.items():
        for target in ("proto", "macos", "linux"):
            result = entry.get(target, {})
            if result.get("status") == "blocked":
                groups[target, result["reason"]].append(scene_id)
    lines = ["# 截图阻塞清单", ""]
    for (target, reason), ids in sorted(groups.items()):
        lines.extend((f"- **{target} · {len(ids)} 项** {reason}", f"  {', '.join(ids)}"))
    if not groups:
        lines.append("已执行的目标均已生成截图。")
    pending = out / "blocked.tmp"
    pending.write_text("\n".join(lines) + "\n", encoding="utf-8")
    pending.replace(out / "blocked.md")


def main():

    parser = argparse.ArgumentParser(description="Capture the Harbor UI baseline matrix.")
    parser.add_argument("target", choices=("all", "proto", "app"))
    parser.add_argument("ids", nargs="*", metavar="SM-ID")
    parser.add_argument("--foreground", action="store_true", help="show Chrome and activate the isolated macOS APP")
    parser.add_argument("--prepare-only", action="store_true", help="inventory every requested scene without launching GUI or changing existing screenshots")
    parser.add_argument("--verify-components", action="store_true", help="macOS only: run the additional component/behavior checks for this selected batch after capturing its scenes")
    parser.add_argument("--baseline", type=Path, default=ROOT / "docs/dev/ui-baseline.md")
    parser.add_argument("--out", type=Path, default=ROOT / ".shots")
    parser.add_argument("--app", type=Path, help="path to the native debug executable or macOS .app bundle")
    parser.add_argument("--chrome", default=str(CHROME) if CHROME.is_file() else shutil.which("chromium") or shutil.which("google-chrome"))
    parser.add_argument("--prototype-mode", choices=("mac", "linux"), default="mac" if PLATFORM == "macos" else PLATFORM or "mac")
    args = parser.parse_intermixed_args()
    if args.target != "proto" and PLATFORM is None:
        parser.error("native capture requires macOS or Linux")
    if args.verify_components and (PLATFORM != 'macos' or args.target == 'proto'):
        parser.error("--verify-components requires a macOS app capture target")
    try:
        matrix = read_matrix(args.baseline)
    except (OSError, ValueError) as error:
        parser.error(str(error))
    unknown = set(args.ids) - matrix.keys()
    if unknown:
        parser.error(f"unknown scene IDs: {', '.join(sorted(unknown))}")
    default_app = ROOT / ("macos/.build/debug/Harbor" if PLATFORM == "macos" else "build/linux/harbor")
    binary = (args.app or default_app).resolve()
    if binary.suffix == ".app":
        binary = binary / "Contents/MacOS/Harbor"

    out = args.out.resolve()
    out.mkdir(parents=True, exist_ok=True)
    with (out / ".capture.lock").open("a") as lock, ExitStack() as stack:
        fcntl.flock(lock, fcntl.LOCK_EX)
        manifest = out / "manifest.json"
        previous = json.loads(manifest.read_text(encoding="utf-8")) if manifest.is_file() else {}
        baseline_sha = hashlib.sha256(args.baseline.read_bytes()).hexdigest()
        scenes = previous.get("scenes", {}) if previous.get("baseline_sha256") == baseline_sha else {}
        for key, entry in matrix.items():
            for target, result in scenes.get(key, {}).items():
                if target in ("proto", "macos", "linux"):
                    retained = dict(result)
                    if retained.get("status") == "captured":
                        retained.setdefault("git_revision", previous.get("git_revision"))
                    entry[target] = retained
        revision = run(["git", "rev-parse", "HEAD"])
        paired_reference = args.target == "app" and (out / 'control/include-prototype').is_file()
        targets = ["proto", PLATFORM] if args.target == "all" or paired_reference else ["proto" if args.target == "proto" else PLATFORM]
        native_window_requested = 'macos' in targets and (out / 'control/native-window').is_file()
        startup_errors = {}
        requested = [key for key in matrix if not args.ids or key in args.ids]
        previous_attempt_archive = None
        if previous and not args.prepare_only:
            history = out / 'attempts'
            history.mkdir(exist_ok=True)
            archive = Path(tempfile.mkdtemp(prefix='before-' + datetime.now(timezone.utc).strftime('%Y%m%dT%H%M%S') + '-', dir=history))
            shutil.copy2(manifest, archive / 'manifest.json')
            for key in requested:
                for target in targets:
                    names = [key + '.png', key + '.png.sheet.png']
                    names.extend(path.name for path in (out / target).glob(key + '--*.png'))
                    for name in names:
                        source = out / target / name
                        if source.is_file():
                            destination = archive / target / name
                            destination.parent.mkdir(parents=True, exist_ok=True)
                            shutil.copy2(source, destination)
            previous_attempt_archive = str(archive.relative_to(out))
        prototype_requested = any(has_recipe(key, matrix[key], "proto-" + args.prototype_mode)
                                  and not scene_blocker(key, 'proto') for key in requested)
        if "proto" in targets and prototype_requested and not args.prepare_only:
            try:
                prototype = Prototype(stack, args.chrome, args.prototype_mode, args.foreground)
            except Exception as error:
                lines = str(error).splitlines()
                for line in lines:
                    if "<process did exit:" in line:
                        lines[0] += " " + line.strip().split("<process did exit: ", 1)[1].rstrip(">")
                        break
                startup_errors["proto"] = lines[0] if lines else type(error).__name__

        def capture(scene_id, output, data, *, variant=None):
            if target == "macos" or target == "proto" and args.prototype_mode == "mac":
                if reason := mac_scope_blocker(scene_id, matrix[scene_id]):
                    raise Blocked(reason)
            n = recipe_number(scene_id, matrix[scene_id], "proto-" + args.prototype_mode if target == "proto" else target)
            if reason := scene_blocker(scene_id, target):
                raise Blocked(reason)
            parameters = recipe_parameters(scene_id)
            if variant is not None:
                if variant not in SCENE_BINDINGS.get(scene_id, {}).get('variants', []):
                    raise Blocked('Unknown compound capture state')
                parameters[SCENE_BINDINGS[scene_id].get('variant_parameter', 'known_variant')] = variant
            if target == "proto":
                if n in PROTOTYPE_BLOCKED:
                    raise Blocked(PROTOTYPE_BLOCKED[n])
                if target in startup_errors:
                    raise Blocked(startup_errors[target])
                return prototype.capture(n, output, **parameters)
            if reason := app_blocker(n, target):
                raise Blocked(reason)
            if target in startup_errors:
                raise Blocked(startup_errors[target])
            if not os.access(binary, os.X_OK):
                raise Blocked(f"找不到可执行的 {target} APP: {binary}")
            backend = capture_mac if target == "macos" else capture_linux
            try:
                options = parameters
                if args.verify_components:
                    options['verify_components'] = True
                if native_window_requested:
                    options['native_window'] = True
                return backend(n, binary, data, output, args.foreground, **options) if target == "macos" else backend(n, binary, data, output)
            except AppLaunchBlocked as error:
                startup_errors[target] = str(error)
                raise

        # Initialize the whole requested batch before work. If interrupted, entries
        # must not continue to advertise an older run's successful screenshot.
        for key, scene in matrix.items():
            if not args.ids or key in args.ids:
                for target in targets:
                    if args.prepare_only:
                        previous_result = scene.get(target, {})
                        if not previous_result or (previous_result.get("status") == "blocked" and
                                                   "attempted_at" not in previous_result):
                            scene[target] = planned_result(key, target, scene, args.prototype_mode)
                    else:
                        scene[target] = {"status": "blocked", "reason": "run_incomplete: 本次尚未执行完成"}
        def persist():
            pending = manifest.with_suffix(".tmp")
            pending.write_text(json.dumps({"schema_version": 1,
                "baseline": str(args.baseline),
                "baseline_sha256": hashlib.sha256(args.baseline.read_bytes()).hexdigest(),
                "viewport": list(SIZE), "foreground": args.foreground,
                "prepare_only": args.prepare_only,
                "paired_reference_requested": paired_reference,
                "native_window_requested": native_window_requested,
                "previous_attempt_archive": previous_attempt_archive,
                "component_verification_requested": args.verify_components,
                "generated_at": datetime.now(timezone.utc).isoformat(),
                "git_revision": revision,
                "scenes": matrix}, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
            pending.replace(manifest)
            write_blocked(out, matrix)
        persist()
        summary = Counter()
        if args.prepare_only:
            for key in requested:
                for target in targets:
                    summary[target, matrix[key][target]["status"]] += 1
            for (target, status), count in summary.items():
                print(f"{target}: {count} {status} (inventory only; no GUI launched)")
            return int(any(status == "blocked" for _, status in summary))
        for key, scene in matrix.items():
            if args.ids and key not in args.ids:
                continue
            for target in targets:
                path = out / target / f"{key}.png"
                path.parent.mkdir(exist_ok=True)
                variants = SCENE_BINDINGS.get(key, {}).get('variants')
                if variants:
                    from variant_capture import capture_variants
                    result = capture_variants(key, path, variants, capture_one, capture)
                else:
                    result = capture_one(key, path, capture)
                result = recipe_provenance(key, result)
                result["attempted_at"] = datetime.now(timezone.utc).isoformat()
                result["git_revision"] = revision
                scene[target] = result
                summary[target, result["status"]] += 1
                print(f"{key} {target} {result['status']} {result.get('reason', '')}", flush=True)
            persist()
        write_blocked(out, matrix)
        for (target, status), count in summary.items():
            print(f"{target}: {count} {status}")
        return int(any(status == "blocked" for _, status in summary))


if __name__ == "__main__":
    raise SystemExit(main())
