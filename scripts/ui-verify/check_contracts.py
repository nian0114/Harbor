#!/usr/bin/env python3
"""Layer 1 v2. Compare normalized sources, report violations separately from review leads."""
from __future__ import annotations

import argparse
from collections import Counter
import importlib
import json
import os
from pathlib import Path
import re
import xml.etree.ElementTree as ET

from check_tokens import APP_THEME_SELECTORS, ROOT, compare_tokens, parse_css_color, rgba_equal

HERE = Path(__file__).resolve().parent
THEMES = [name for name, _ in APP_THEME_SELECTORS]
WORK_COLORS = {'work-' + name for name in ('amber', 'amber-soft', 'amber-border',
               'violet', 'violet-soft', 'violet-border', 'cobalt')} | {f'work-return-{i}' for i in range(5)}


def load_config(path=None):
    path = path or os.environ.get('PLATFORM_CONFIG') or HERE / 'platform-macos.json'
    config = json.loads(Path(path).read_text(encoding='utf-8'))
    for rule in config['literal_rules']:
        if (rule['kind'] not in ('allow', 'violation') or not rule['file'] or not rule['context']
                or not rule['reason'].strip() or not rule['values'] or not rule['category']):
            raise ValueError(f'Incomplete literal rule: {rule}')
    return config


def scoped_colors(css, scope):
    """Resolve literal component colors, grouped theme selectors and CSS inheritance.

    Fail closed on non-literal values or missing declarations in a required palette.
    Runtime custom properties (coordinates, node aliases, etc.) are not color literals.
    """
    css = re.sub(r'/\*.*?\*/', '', css, flags=re.S)
    values = {name: {} for name in ['base', *THEMES]}
    for selectors, body in re.findall(r'([^{}]+)\{([^{}]*)\}', css):
        for selector in selectors.split(','):
            match = re.fullmatch(r'(?:body\[data-app-theme=["\']([\w-]+)["\']\]\s+)?' + re.escape(scope), selector.strip())
            if not match:
                continue
            theme = match[1] or 'base'
            if theme not in values:
                raise ValueError(f'Unknown theme {theme}')
            for key, raw in re.findall(r'--([\w-]+)\s*:\s*([^;]+)', body):
                color = parse_css_color(raw)
                if color is None:
                    raise ValueError(f'Unsupported scoped color {scope} --{key}: {raw}')
                values[theme][key] = color
    if not values['base']:
        raise ValueError(f'No base palette in {scope}')
    if scope == '.work-canvas':
        for group in ['base', *THEMES[3:]]:
            missing = WORK_COLORS - values[group].keys()
            if missing:
                raise ValueError(f'{scope} {group} missing {sorted(missing)}')
    return {t: {**values['base'], **values[t]} for t in THEMES}


def check_local(css, data, config):
    checks = []
    if '.work-canvas' not in data['uses']:
        raise ValueError('Missing work canvas adapter')
    for scope, uses in data['uses'].items():
        for theme, colors in scoped_colors(css, scope).items():
            for key, expected in colors.items():
                declared = config.get('component_token_bindings', {}).get(scope, {}).get(key, key)
                # Prefer an observed draw-site role over a configured equivalence.
                binding = data.get('bindings', {}).get(scope, {}).get(key, declared)
                referenced = binding in uses
                actual = data['component'].get(theme, {}).get(binding)
                issue = ('missing' if actual is None else 'unused' if not referenced
                         else 'value' if not rgba_equal(expected, actual) else None)
                checks.append(dict(scope=scope, theme=theme, key=key, expected=expected,
                                   actual=actual, binding=binding, referenced=referenced, issue=issue))
    return checks


def svg_signature(fragment):
    geometry, paint = [], []
    for part in list(ET.fromstring('<svg>' + fragment + '</svg>').iter())[1:]:
        attrs = dict(part.attrib)
        paint.append([attrs.pop(k, default) for k, default in (
            ('stroke', 'currentColor'), ('fill', 'none'), ('stroke-width', '1.7'),
            ('stroke-dasharray', 'none'), ('stroke-dashoffset', '0'),
            ('stroke-linejoin', 'round'), ('stroke-linecap', 'round'))])
        geometry.append((part.tag, attrs))
    if not geometry:
        raise ValueError('Empty icon fragment')
    return geometry, paint


def required_block(pattern, text):
    match = re.search(pattern, text, re.S | re.M)
    if not match:
        raise ValueError(f'Missing prototype block {pattern}')
    return match[1]


def check_icons(js, css, data, config=None):
    table = required_block(r'const P\s*=\s*\{(.*?)\n\};', js)
    entries = re.findall(r"^\s*([\w-]+)\s*:\s*'([^']+)'\s*,?\s*$", table, re.M)
    icons, actual = dict(entries), data['icons']
    if not icons or len(icons) != len([line for line in table.splitlines() if line.strip()]):
        raise ValueError('Unparsed or duplicate prototype icons')
    # Map prototype names to platform names. An exemption only covers absence.
    config = config or {}
    allowed = config.get('icon_missing_allowlist', {})
    aliases = config.get('icon_aliases', {})
    for mapping in (allowed, aliases):
        if not isinstance(mapping, dict) or any(key not in icons or not isinstance(value, str)
                                               or not value.strip() for key, value in mapping.items()):
            raise ValueError(f'Invalid icon mapping: {mapping}')
    if allowed.keys() & aliases.keys():
        raise ValueError('Aliased icons cannot be exempted')
    errors, missing, exempted, matched = [], [], [], {}
    for name, fragment in sorted(icons.items()):
        candidates = [name] if name in actual else []
        if name in aliases and aliases[name] in actual:
            matched[name] = aliases[name]
            candidates.append(aliases[name])
        if not candidates:
            (exempted if name in allowed else missing).append(name)
            continue
        reference = svg_signature(fragment)
        for key in candidates:
            for field, expected, observed in zip(('geometry', 'paint'), reference, svg_signature(actual[key])):
                if expected != observed:
                    errors.append(dict(name=name, catalog_name=key, field=field, expected=expected, actual=observed))
    for name, svg in sorted(actual.items()):
        geometry, _ = svg_signature(svg)
        for tag in sorted({tag for tag, _ in geometry} - data['elements']):
            errors.append(dict(name=name, field='unsupported_element', actual=tag))
    wrapper = required_block(r'const I = [^\n]*?<svg ([^>]+)>', js)
    for attr in ('viewBox="0 0 24 24"', 'stroke-width="1.7"', 'stroke="currentColor"', 'fill="none"',
                 'stroke-linecap="round"', 'stroke-linejoin="round"'):
        if attr not in wrapper:
            errors.append(dict(name='svg', field=attr))
    for field in ('round', 'fill', 'stroke', 'width', 'dash', 'currentColor', 'scale', 'sidebar'):
        if not data['features'].get(field):
            errors.append(dict(name='renderer', field=field))
    sizes = {'regular': ('.ic', 16), 'medium': ('.ic.md', 18), 'small': ('.ic.sm', 13),
             'large': ('.ic.lg', 20), 'extraLarge': ('.ic.xl', 26), 'iconSize': ('.side-item .s-ico .ic', 17)}
    for metric, (selector, size) in sizes.items():
        blocks = re.findall('^' + re.escape(selector) + r'\s*\{([^}]+)\}', css, re.M)
        declarations = dict(re.findall(r'([\w-]+)\s*:\s*([^;]+)', ';'.join(blocks)))
        rule = ';'.join(f'{k}: {v.strip()}' for k, v in declarations.items())
        if not all(re.search(rf'\b{axis}:\s*{size}px', rule) for axis in ('width', 'height')) or (
                metric == 'iconSize' and 'stroke-width: 1.85' not in rule):
            errors.append(dict(name=selector, field='CSS size or stroke'))
    metrics = {key: size for key, (_, size) in sizes.items()}
    metrics.update(viewBox=24, strokeWidth=1.7, iconStroke=1.85)
    for key, expected in metrics.items():
        got = data['metrics'].get(key)
        if expected != got:
            errors.append(dict(name='metrics', field=key, expected=expected, actual=got))
    return dict(reference=len(icons), catalog=len(actual), missing=missing, exempted=exempted,
                aliases=matched, extra=sorted(actual.keys()-icons.keys()-set(matched.values())), errors=errors)


def in_case(lines, number, label):
    # Restrict literal exceptions to a simple case body. Stop at a sibling
    # case or the end of a block, even if that block was nested.
    for index in range(number - 2, -1, -1):
        line = lines[index].strip()
        if line.startswith(('case ', 'default:', '}')):
            return line == label
    return False


def scan(config, adapter, sources):
    items = []
    catalogs = config['token_sources'] + config.get('palette_sources', [])
    for file, body in sources.items():
        lines = body.splitlines()
        for line, context, category, value in adapter.candidates(body):
            kind = 'catalog' if file in catalogs and category == 'color' else 'review'
            if category == 'emoji':
                kind = 'violation'
            reason = ''
            for rule in config['literal_rules']:
                if (file == rule['file'] and category == rule['category']
                        and value in rule['values'] and rule['context'] in context
                        and ('case_label' not in rule or in_case(lines, line, rule['case_label']))):
                    kind, reason = rule['kind'], rule['reason']
                    break
            items.append(dict(file=file, line=line, category=category, value=value, kind=kind, reason=reason))
    counts = Counter(f"{x['category']}.{x['kind']}" for x in items)
    return dict(counts=dict(sorted(counts.items())), items=items)


def audit(config, root=ROOT):
    adapter = importlib.import_module(config['adapter'])
    data = adapter.extract(root, config)
    css = (root / 'prototype/styles.css').read_text(encoding='utf-8')
    js = (root / 'prototype/app.js').read_text(encoding='utf-8')
    if not data['sources']:
        raise ValueError('Adapter returned empty source inventory')
    tokens = compare_tokens(css, data['roles'], data['app'], data['term'])
    local = check_local(css, data, config)
    icons = check_icons(js, css, data, config)
    literals = scan(config, adapter, data['sources'])
    errors = (tokens['error_count'] + sum(bool(x['issue']) for x in local) + len(icons['missing']) +
              len(icons['errors']) + sum(x['kind'] == 'violation' for x in literals['items']))
    return dict(platform=config['platform'], files=len(data['sources']), tokens=tokens, local=local,
                icons=icons, literals=literals, error_count=errors, status='failed' if errors else 'passed')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--config', type=Path)
    parser.add_argument('--json', action='store_true')
    args = parser.parse_args()
    try:
        result = audit(load_config(args.config))
    except (ImportError, KeyError, ValueError, OSError, RuntimeError, ET.ParseError) as error:
        message = dict(status='invalid_input', error=str(error))
        print(json.dumps(message, ensure_ascii=False) if args.json else str(error))
        return 2
    if args.json:
        print(json.dumps(result, ensure_ascii=False, indent=2))
    else:
        print(result['platform'], result['files'], 'files, contract errors:', result['error_count'])
        print('Global:', result['tokens'])
        print('Scoped:', Counter(x['issue'] or 'matched' for x in result['local']))
        print('SVG:', result['icons'])
        print('Literals:', result['literals']['counts'])
        for row in result['literals']['items']:
            if row['kind'] == 'violation':
                print(f"{row['file']}:{row['line']} {row['value']} {row['reason']}")
    return int(result['error_count'] > 0)


if __name__ == '__main__':
    raise SystemExit(main())
