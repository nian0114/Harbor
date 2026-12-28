"""Normalize the Harbor Swift catalog and collect source-level review candidates."""
import json
import re

from check_tokens import parse_swift_app_themes, parse_swift_term_themes


# Retain strings for the emoji and semantic role checks. Ignore commented code.
def uncomment(text):
    token = re.compile(r'"(?:\\.|[^"\\])*"|//[^\n]*|/\*.*?\*/', re.S)
    return token.sub(lambda m: '\n' * m[0].count('\n') if m[0].startswith('/') else m[0], text)


def parse_icons(table):
    icons = {}
    for key, svg, raw in re.findall(r'^\s*"([\w-]+)"\s*:\s*(?:("<.*>")|#"(<.*>)"#)\s*,?$', table, re.M):
        if key in icons:
            raise ValueError(f'duplicate icon {key}')
        icons[key] = raw or json.loads(svg)
    if not icons or len(icons) != len(re.findall(r'^\s*"[\w-]+"\s*:', table, re.M)):
        raise ValueError('Incomplete Swift icon table')
    return icons


def extract(root, config):
    sources = {}
    for folder in config['ui_source_roots']:
        paths = sorted((root / folder).rglob('*.swift'))
        if not paths:
            raise ValueError(f'No Swift sources in {folder}')
        for path in paths:
            sources[path.relative_to(root).as_posix()] = uncomment(path.read_text(encoding='utf-8'))
    app, term = (sources[p] for p in config['token_sources'])
    roles, palettes = parse_swift_app_themes(app)
    if not roles:
        raise ValueError('Empty Swift theme role mapping')
    theme_source = sources[config['component_palette_source']]
    component = parse_component_palette(theme_source, palettes, roles)
    table, renderer, image = (sources[p] for p in config['icon_sources'])
    icons = parse_icons(table)
    elements = set(re.findall(r'tag\.hasPrefix\("(\w+)"\)', renderer))
    sidebar = sources[config['sidebar_source']]
    metrics = {key: float(value) for key, value in
               re.findall(r'(\w+):\s*CGFloat\s*=\s*([\d.]+)', renderer + '\n' + sidebar)}
    # Verify the actual draw path as well as the metric declarations.
    features = {
        'round': all(x in renderer for x in ['setLineCap(.round)', 'setLineJoin(.round)']),
        'fill': 'attr("fill").map { $0 != "none" }' in renderer and 'if sub.fill {' in renderer,
        'stroke': 'stroke: attr("stroke") != "none"' in renderer and 'if sub.stroke {' in renderer,
        'width': 'sub.strokeWidth ?? strokeWidth' in renderer and 'attr("stroke-width")' in renderer,
        'dash': 'attr("stroke-dasharray")' in renderer and 'lengths: sub.dash' in renderer,
        'currentColor': 'tint.set()' in image and 'Icons.icon(name).draw(' in image,
        'scale': all(f'rect.{axis} / IconMetrics.viewBox' in image for axis in ('width', 'height')),
        'sidebar': all(x in sidebar for x in ('size:Self.iconSize', 'strokeWidth:Self.iconStroke',
                                              'width: 20,height: 20', 'width:17,height:17')),
    }
    uses, bindings = {}, {}
    for scope, globs in config['component_sources'].items():
        body = '\n'.join(sources[path.relative_to(root).as_posix()] for glob in globs for path in root.glob(glob))
        if not body:
            raise ValueError(f'No component sources for {scope}')
        uses[scope] = set(re.findall(r'(?:Theme\.(?:c|color|dyn)\(|color:\s*)"([\w-]+)"', body))
        uses[scope].update(roles.keys() & set(re.findall(r'\bTheme\.(\w+)\b', body)))
        if scope == '.work-canvas':
            # Read role names from the actual node and return drawing paths. No inferred soft/border colors.
            tone = re.search(r'func tone\(.*?\{([^}]+)\}', body)
            returns = re.search(r'return \[([^\]]+)\]\[\(targets\.firstIndex', body)
            observed = {}
            if tone and 'Theme.color(tone(work.kind))' in body:
                for kind, role in re.findall(r'\.(review|audit)\s*\?\s*"([\w-]+)"', tone[1]):
                    observed['work-amber' if kind == 'review' else 'work-violet'] = role
            if returns and re.search(r'\b(?:color|tone)\s*=\s*(?:Theme\.color\()?returnTone\(', body):
                for i, role in enumerate(re.findall(r'"([\w-]+)"', returns[1])):
                    observed[f'work-return-{i}'] = role
            bindings[scope] = observed
            uses[scope].update(observed.values())
    return dict(roles=roles, app=palettes, term=parse_swift_term_themes(term),
                icons=icons, elements=elements, metrics=metrics, features=features, uses=uses, bindings=bindings,
                component=component, sources=sources)


def parse_component_palette(text, app_palettes, roles):
    """Resolve Theme.color roles the way the Swift runtime does for each skin."""
    from check_tokens import parse_swift_rgba
    tables = {}
    for mode in ('light', 'dark'):
        match = re.search(rf'public static let {mode}: \[String: RGBA\] = \[(.*?)\n    \]', text, re.S)
        if not match:
            raise ValueError(f'missing Theme.{mode} palette')
        tables[mode] = {key: parse_swift_rgba(value) for key, value in
                        re.findall(r'"([^"]+)"\s*:\s*(\.init\([^)]+\))', match[1])}
    result = {}
    for theme, palette in app_palettes.items():
        mode = 'dark' if theme in ('midnight-slate', 'graphite-pro', 'forest-night') else 'light'
        result[theme] = {}
        for role in set(roles) | set(palette) | set(tables[mode]) | set(tables['light']):
            key = roles.get(role, role)
            result[theme][role] = palette.get(key) or tables[mode].get(role) or tables['light'].get(role)
    return result


COLOR = re.compile(r'\b0[xX]([\da-fA-F]{6}(?:[\da-fA-F]{2})?)\b|'
                   r'(?:NSColor|CGColor)\s*\(\s*(?:srgbRed|calibratedRed|deviceRed|red|white|gray|calibratedWhite|deviceWhite)\s*:\s*[.\d][^)]*\)|'
                   r'\b(?:Theme\.)?RGBA\(\s*(?:r:\s*)?\d[\d.]*\s*(?:,[^)]*)?\)')
MAGIC = re.compile(r'\b(cornerRadius|shadowRadius|borderWidth|shadowOpacity|duration|rowHeight)\s*=\s*([.\d]+)\b')
EMOJI = re.compile(r'[0-9#*]\ufe0f?\u20e3|[\U0001f000-\U0001faff\u2600-\u27bf⌚⌛⏩⏪⏫⏬⏰⏳◽◾⬛⬜⭐⭕]\ufe0f?|.\ufe0f')


# Common default emoji presentation characters below U+1F000.
DEFAULT_EMOJI = '⌚⌛⏩⏪⏫⏬⏰⏳◽◾☔☕♈♉♊♋♌♍♎♏♐♑♒♓♿⚓⚡⚪⚫⚽⚾⛄⛅⛎⛔⛪⛲⛳⛵⛺⛽✅✊✋✨❌❎❓❔❕❗➕➖➗➰➿⬛⬜⭐⭕'


def candidates(text):
    # Find constructors split across lines as well as one-line literals.
    code = re.sub(r'"(?:\\.|[^"\\])*"', lambda m: '\n' * m[0].count('\n') + '""', text)
    lines = text.splitlines()
    last = number = 0
    for m in COLOR.finditer(code):
        number += code.count('\n', last, m.start())
        last = m.start()
        prefix = code[code.rfind('\n', 0, last)+1:last]
        if m[1] and (m[1].lower() == '77676874' or re.search(r'\b(?:style|extendedStyle)\s*&\s*$', prefix)):
            continue  # OpenType wght axis and window style bit masks
        yield number + 1, lines[number], 'color', (m[1] or ' '.join(m[0].split())).lower()
    for number, line in enumerate(lines, 1):
        code = re.sub(r'"(?:\\.|[^"\\])*"', '""', line)
        for m in MAGIC.finditer(code):
            yield number, line, 'metric', f'{m[1]}={m[2]}'
        for string in re.findall(r'"((?:\\.|[^"\\])*)"', line):
            decoded = re.sub(r'\\u\{([\da-fA-F]{1,6})\}', lambda m: chr(int(m[1], 16)), string)
            for emoji in EMOJI.findall(decoded):
                # Text presentation symbols without VS16 (e.g. ✓) need manual review.
                yield number, line, 'emoji' if ord(emoji[0]) >= 0x1f000 or len(emoji) > 1 or emoji in DEFAULT_EMOJI else 'symbol', emoji
