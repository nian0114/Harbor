#!/usr/bin/env python3
"""Validate the platform-neutral scene contract or emit a JSONL replay plan.

No GUI or host API is used. Each plan item is a fresh process per side. A skin
sweep reuses that process for both axes. The same plan feeds either adapter.
"""
from __future__ import annotations

import argparse
import hashlib
import json
from pathlib import Path
import re

from check_tokens import APP_THEME_SELECTORS, TERM_THEME_SELECTORS, ROOT

HERE = Path(__file__).resolve().parent
PRIMITIVES = ('launch_isolated', 'resize', 'seed_fixture', 'action', 'query_state', 'snapshot')
PROTOTYPE = ('prototype/index.html', 'prototype/styles.css', 'prototype/app.js')


def blob_id(path):
    data = path.read_bytes()
    return hashlib.sha1(f'blob {len(data)}\0'.encode() + data, usedforsecurity=False).hexdigest()


def require(condition, message):
    if not condition:
        raise ValueError(message)


def validate(suite, root=ROOT):
    require(suite['schema_version'] == 2, 'expected schema 2')
    require(suite['prototype_fingerprint'] == {p: blob_id(root / p) for p in PROTOTYPE},
            'prototype changed: review the contract before updating the fingerprint')
    contract = suite['adapter_contract']
    require(set(contract['required_primitives']) == set(PRIMITIVES), 'invalid adapter contract')
    policy = suite['capture_policy']
    for flag in ('paired_images_required', 'visual_readback_required', 'single_image_never_passes',
                 'pending_when_target_gui_unavailable', 'no_external_service_waiver'):
        require(policy[flag] is True, f'unsafe evidence policy: {flag}')
    ids = set()
    modules = set()
    scenes = suite['core_scenes']
    require(55 <= len(scenes) <= 65, 'core scene count outside phase one range')
    for scene in scenes:
        sid = scene['id']
        require(re.fullmatch(r'UI-M\d{2}-\d{2}', sid) and sid not in ids, f'invalid or duplicate {sid}')
        ids.add(sid)
        variants = scene.get('variants', ['default'])
        require(variants and len(variants) == len(set(variants)), f'bad variants: {sid}')
        for i, predicate in scene.get('reduced_checks', {}).items():
            require(i.isdigit() and 1 <= int(i) <= len(scene['actions']) and predicate,
                    f'invalid reduced motion checkpoint: {sid}')
        modules.add(scene['module'])
        require(sid.split('-')[1] == scene['module'], f'module mismatch: {sid}')
        for field in ('title', 'page', 'fixture', 'actions', 'assertions', 'baseline_ids'):
            require(scene[field], f'{sid}: empty {field}')
        require(len(scene['actions']) == len(scene['assertions']), f'missing checkpoint: {sid}')
        for i, (action, check) in enumerate(zip(scene['actions'], scene['assertions']), 1):
            require(action['op'] == 'action' and action['name'] and action['target']
                    and action['name'] != 'perform_scenario', f'bad action: {sid}/{i}')
            require(check['op'] == 'query_state' and check['after'] == i and check['expect'],
                    f'bad predicate: {sid}/{i}')
    require(modules == {f'M{i:02}' for i in range(1, 12)}, 'incomplete module coverage')
    sweep = suite['skin_sweep']
    require(sweep['processes'] == 1, 'sweep must use a single process per side')
    for axis, selectors in [('application', APP_THEME_SELECTORS), ('terminal', TERM_THEME_SELECTORS)]:
        require(sweep[axis + '_themes'] == [t for t, _ in selectors if t != 'ubuntu'],
                f'wrong {axis} themes')
        require(sweep[axis + '_pages'] and sweep[axis + '_checks'], f'empty {axis} sweep')
    responsive = suite['responsive_scenes']
    require(len(responsive) == 2, 'expected both breakpoint scenarios')
    lengths = {s['id']: len(s['actions']) for s in scenes}
    for scene, size in zip(responsive, [(900, 900), (1400, 600)]):
        view = scene['viewport']
        require((view['width'], view['height']) == size and scene['id'] == 'RESP-%dx%d' % size,
                'unexpected breakpoint')
        require(scene['actions'] == [dict(op='resize', **view)], 'resize must match viewport')
        require(scene['replay'] and set(scene['replay']) <= ids, 'unknown responsive replay')
        require(set(scene['assertions']) == set(scene['replay']) and all(scene['assertions'].values()),
                'responsive checks must be scoped to a replay')
        for sid, check in scene['assertions'].items():
            require(1 <= check['after'] <= lengths[sid] and check['expect'], f'invalid breakpoint: {sid}')


def start(view, fixture, page):
    return [dict(op='launch_isolated'), dict(op='resize', **view),
            dict(op='seed_fixture', name=fixture, page=page)]


def scene_jobs(scene, view, prefix='', extra=None):
    for variant in scene.get('variants', ['default']):
        for reduced in ([False, True] if scene.get('reduced_checks') and not extra else [False]):
            ops = start(view, scene['fixture'], scene['page'])
            ops[0]['motion'] = 'reduced' if reduced else 'normal'
            ops[2]['variant'] = variant
            for action, check in zip(scene['actions'], scene['assertions']):
                index = str(check['after'])
                ops.extend([action, check])
                if reduced and index in scene['reduced_checks']:
                    # The reduced predicate replaces timing-specific expectations.
                    expectation = scene['reduced_checks'][index]
                    ops[-1] = dict(check, expect=expectation)
                if extra and check['after'] == extra['after']:
                    ops.extend(dict(op='query_state', expect=p) for p in extra['expect'])
                ops.append(dict(op='snapshot', checkpoint=index))
            sid = prefix + scene['id']
            if variant != 'default':
                sid += '-' + variant
            yield dict(id=sid + ('-reduced' if reduced else ''), ops=ops)


def plans(suite):
    validate(suite)
    core = {s['id']: s for s in suite['core_scenes']}
    for scene in core.values():
        yield from scene_jobs(scene, suite['viewport'])
    sweep = suite['skin_sweep']
    ops = start(suite['viewport'], sweep['fixture'], sweep['application_pages'][0])
    for axis in ('application', 'terminal'):
        for theme in sweep[axis + '_themes']:
            ops.append(dict(op='action', name='set_' + axis + '_theme', target=theme))
            for page in sweep[axis + '_pages']:
                ops.append(dict(op='action', name='navigate', target=page))
                ops.append(dict(op='query_state', expect='selected_theme.matches', value=theme))
                ops.extend(dict(op='query_state', expect=p) for p in sweep[axis + '_checks'][page])
                ops.append(dict(op='snapshot', checkpoint=f'{axis}-{theme}-{page}'))
        ops.append(dict(op='action', name='restore_defaults', target=axis))
    yield dict(id='SKINS', ops=ops)
    for scene in suite['responsive_scenes']:
        for sid in scene['replay']:
            yield from scene_jobs(core[sid], scene['viewport'], scene['id'] + '-', scene['assertions'][sid])


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--suite', type=Path, default=HERE / 'suite-v2.json')
    parser.add_argument('--plan', action='store_true', help='print each isolated replay as JSONL')
    args = parser.parse_args()
    try:
        suite = json.loads(args.suite.read_text(encoding='utf-8'))
        jobs = list(plans(suite))
    except (ValueError, KeyError, TypeError, OSError) as error:
        parser.error(str(error))
    if args.plan:
        for job in jobs:
            print(json.dumps(job, ensure_ascii=False))
    else:
        shots = sum(op['op'] == 'snapshot' for job in jobs for op in job['ops'])
        print(f"{len(suite['core_scenes'])} core scenes, {len(jobs)} plans, {shots} checkpoints per side. No screenshots taken.")


if __name__ == '__main__':
    main()
