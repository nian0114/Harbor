"""Publish a compound scene only when every required state produced a valid PNG."""
import hashlib
import json
import re
import shutil


KNOWN_VARIANTS = ('grid', 'card-hover', 'list', 'row-hover', 'detail')
SNIPPET_VARIANTS = ('card-hover', 'card-active', 'scope-tag', 'code-block', 'empty-search')
HOST_LIST_VARIANTS = ('row-hover', 'action-hover', 'group-tag')
HOST_SEARCH_VARIANTS = ('search-focus', 'no-match', 'clear-filter')
APP_THEMES = {
    'harbor-light': ('light', '#eff4f5'), 'nordic-mist': ('light', '#f3f6fa'),
    'warm-sand': ('light', '#f3ede4'), 'midnight-slate': ('dark', '#131a2b'),
    'graphite-pro': ('dark', '#17191e'), 'forest-night': ('dark', '#111d18'),
}


def select_app_theme(dev, theme):
    from native import wait_state
    if theme not in APP_THEMES:
        raise ValueError('Unknown application skin')
    dev('select-sidebar 7')
    wait_state(dev, 'ui-info id=appearance-app-theme-' + theme, lambda raw: len(json.loads(raw)) == 1)
    dev('ui-click id=appearance-app-theme-' + theme)


def capture_variants(scene_id, output, variants, capture_one, render):
    if not variants or len(set(variants)) != len(variants) or any(
            not re.fullmatch(r'[a-z][a-z0-9-]*', name) for name in variants):
        raise ValueError('Compound capture needs unique, safe variant names')
    output.unlink(missing_ok=True)
    output.with_name(output.name + '.sheet.png').unlink(missing_ok=True)
    for previous in output.parent.glob(output.stem + '--*.png'):
        previous.unlink()
    results = {}
    for variant in variants:
        path = output.with_name(output.stem + '--' + variant + '.png')
        results[variant] = capture_one(scene_id, path,
            lambda key, destination, data, phase=variant: render(key, destination, data, variant=phase))
    artifacts = [artifact for result in results.values() for artifact in result.get('artifacts', [])]
    failed = [name for name, result in results.items() if result['status'] != 'captured']
    common = {'required_variants': list(variants), 'variants': results, 'artifacts': artifacts,
              'verification': {'status': 'not_run', 'note': 'Each state is separate evidence; visual and physical acceptance remain pending.'}}
    if failed:
        return {'status': 'blocked', 'reason': 'compound_state_incomplete: ' + ', '.join(failed), **common}
    # The conventional scene path is a copy of its explicitly named first state.
    # It is not used to claim coverage for the other required states.
    source = output.with_name(output.stem + '--' + variants[0] + '.png')
    shutil.copyfile(source, output)
    artifacts.insert(0, {'path': str(output.relative_to(output.parents[1])), 'width': 1400, 'height': 900,
                        'sha256': hashlib.sha256(output.read_bytes()).hexdigest()})
    return {'status': 'captured', 'path': str(output.relative_to(output.parents[1])),
            'primary_variant': variants[0], **common}
