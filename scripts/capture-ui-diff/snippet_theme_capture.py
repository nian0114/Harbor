"""Actual Snippet hover/hold/content states without sending any command."""
import json
import re


def prepare_snippet_theme(dev, data, theme, phase):
    from native import mac_recipe, SNIPPET_CATALOG, wait_state
    from variant_capture import APP_THEMES, SNIPPET_VARIANTS, select_app_theme
    if theme not in APP_THEMES or phase not in SNIPPET_VARIANTS:
        raise ValueError('Unknown Snippet theme state')
    select_app_theme(dev, theme)
    mac_recipe(42, dev, data, snippet_state='default')
    wait_state(dev, 'snip-state', lambda raw: len(json.loads(raw)) == 3)
    rows = json.loads(dev('snip-state'))
    if sorted((r['title'], r['scope']) for r in rows) != sorted((t, s) for t, _, s in SNIPPET_CATALOG):
        raise RuntimeError('Snippet theme fixture is incomplete')
    target = next(row for row in rows if row['scope'] == 'group:prod')
    selector = 'id=snip-card-' + target['id']
    held = False
    window = None
    captured = {}
    def info(query): return json.loads(dev('ui-info ' + query))
    if phase == 'empty-search':
        dev('dialog-fill snip-search ???')
        wait_state(dev, 'snip-state', lambda raw: not json.loads(raw))
    elif phase in ('card-hover', 'card-active'):
        dev('ui-hover ' + selector)
        if phase == 'card-active':
            card = info(selector)[0]
            frame = [float(v) for v in re.findall(r'-?\d+(?:\.\d+)?', card['frame'])]
            if len(frame) != 4 or frame[2] <= 0 or frame[3] <= 0:
                raise RuntimeError('Snippet press target has no actual window frame')
            window = card['window']
            dev(f'ui-pointer-phase down {window} {frame[0]+frame[2]/2} {frame[1]+frame[3]/2}')
            held = True
            wait_state(dev, 'ui-info ' + selector, lambda raw: any(r.get('tactilePressed') for r in json.loads(raw)))
    else:
        for row in rows: dev('ui-hover id=snip-card-' + row['id'] + ' --leave')

    def verify():
        fields = info('id=snip-search')
        if len(fields) != 1 or fields[0].get('text') != ('???' if phase == 'empty-search' else ''):
            raise RuntimeError('Snippet search query differs from requested state')
        visible = json.loads(dev('snip-state'))
        if sorted((r['id'], r['title'], r['scope']) for r in visible) != sorted(
                (r['id'], r['title'], r['scope']) for r in ([] if phase == 'empty-search' else rows)):
            raise RuntimeError('Snippet theme capture changed the requested catalog')
        cards = info('class=SnippetCard')
        if len(cards) != (0 if phase == 'empty-search' else 3):
            raise RuntimeError('Snippet card visibility differs from requested state')
        if json.loads(dev('dialogs')) or json.loads(dev('toast-state')):
            raise RuntimeError('Snippet capture unexpectedly activated an action')
        if phase != 'empty-search':
            bodies = info('id=snippet-code')
            if sorted(r['text'] for r in bodies) != sorted(body for _, body, _ in SNIPPET_CATALOG):
                raise RuntimeError('Snippet code blocks lost the exact fixture text')
            tags = info('class=HostTagLabel')
            if len(tags) != 3 or not any('prod' in r['text'] for r in tags):
                raise RuntimeError('Snippet scope tags are missing')
        card = info(selector)[0] if phase != 'empty-search' else {}
        if phase == 'card-active' and not card.get('tactilePressed'):
            raise RuntimeError('Snippet active capture is no longer held')
        if phase == 'card-hover' and not card.get('tactileHovered'):
            raise RuntimeError('Snippet hover target was lost')
        page = info('class=SnippetsPage')
        if len(page) != 1: raise RuntimeError('Snippet page is missing')
        return {'app_theme': theme, 'snippet_state': phase, 'visible_count': len(visible),
                'content_color': page[0].get('backgroundColor'), 'reference_content_color': APP_THEMES[theme][1],
                'pressed': card.get('tactilePressed', False), 'hovered': card.get('tactileHovered', False),
                'scope': 'actual requested-state checks; visual and physical acceptance remain separate'}

    def finalize():
        nonlocal held
        try:
            checks = verify()
        finally:
            if held:
                # Release outside the card through actual handlers. A valid
                # in-card release would send the snippet, which is not this scene.
                dev(f'ui-pointer-phase drag {window} 0 0')
                dev(f'ui-pointer-phase up {window} 0 0')
                held = False
                wait_state(dev, 'ui-info ' + selector, lambda raw: all(not r.get('tactilePressed') for r in json.loads(raw)))
        if json.loads(dev('dialogs')) or json.loads(dev('toast-state')):
            raise RuntimeError('Cancelling the Snippet hold activated an action')
        captured.update(checks)
        return {'capture_state_checks': checks}

    verify()
    dev.finalize_capture = finalize
    dev.after_capture = lambda: captured or verify()
    return None
