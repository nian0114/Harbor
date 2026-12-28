import copy
import json
from pathlib import Path
import sys
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parent))

import check_contracts as c
import swift_adapter as swift
import suite_v2 as plan


class Contracts(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.config = c.load_config(c.HERE / 'platform-macos.json')
        cls.data = swift.extract(c.ROOT, cls.config)
        cls.css = (c.ROOT / 'prototype/styles.css').read_text()
        cls.js = (c.ROOT / 'prototype/app.js').read_text()

    def test_environment(self):
        with patch.dict('os.environ', PLATFORM_CONFIG=str(c.HERE / 'platform-macos.json')):
            self.assertEqual(c.load_config(), self.config)

    def test_local_inheritance_and_use(self):
        scope = '.work-canvas'
        app = c.scoped_colors(self.css, scope)
        self.assertEqual((194, 118, 16, 1), app['warm-sand']['work-amber'])
        self.assertEqual((243, 181, 90, .16), app['forest-night']['work-amber-soft'])
        uses = {scope: set(c.WORK_COLORS)}
        bindings = {key: key for key in c.WORK_COLORS}
        component = {theme: dict(colors) for theme, colors in app.items()}
        data = dict(app=app, uses=uses, component=component)
        checks = c.check_local(self.css, data, {'component_token_bindings': {scope: bindings}})
        self.assertEqual(len(checks), 72)
        self.assertFalse(any(x['issue'] for x in checks))
        component['graphite-pro']['work-cobalt'] = (0, 0, 0, 1)
        del component['harbor-light']['work-return-2']
        uses[scope].remove('work-return-0')
        issues = [x['issue'] for x in c.check_local(self.css, data, {'component_token_bindings': {scope: bindings}})]
        self.assertEqual([issues.count(k) for k in ('missing', 'value', 'unused')], [1, 1, 6])

    def test_dark_declaration_required(self):
        with self.assertRaises(ValueError):
            c.scoped_colors(self.css.replace('--work-cobalt: #78aefb;', ''), '.work-canvas')

    def test_canvas_catalog_bindings_match_css_for_every_skin(self):
        scope = '.work-canvas'
        bindings = self.config['component_token_bindings'][scope]
        self.assertEqual(bindings.keys(), c.WORK_COLORS)
        for theme, colors in c.scoped_colors(self.css, scope).items():
            for key, role in bindings.items():
                with self.subTest(theme=theme, role=role):
                    self.assertEqual(self.data['roles'][role], key)
                    self.assertEqual(self.data['component'][theme][role], colors[key])

    def test_svg(self):
        icons = copy.deepcopy(self.data)
        icons['icons']['server'] = '<path d="M3 3" fill="currentColor" stroke="none"/>'
        icons['icons'].pop('lock', None)
        icons['features']['dash'] = False
        icons['metrics']['iconSize'] = 16
        result = c.check_icons(self.js, self.css, icons)
        self.assertIn('lock', result['missing'])
        self.assertTrue({'geometry', 'paint', 'dash', 'iconSize'} <= {e['field'] for e in result['errors']})
        self.assertEqual(c.svg_signature('<circle cx="3" r="4"/>'),
                         c.svg_signature('<circle r="4" cx="3"/>'))

    def test_icon_exemptions_are_platform_specific_and_only_cover_absence(self):
        icons = dict(self.data['icons'])
        for key in ('battery', 'wifi', 'arrowUp', 'up'):
            icons.pop(key, None)
        data = dict(self.data, icons=icons)
        strict = c.check_icons(self.js, self.css, data)
        self.assertTrue({'battery', 'wifi', 'arrowUp'} <= set(strict['missing']))
        desktop = c.check_icons(self.js, self.css, data, self.config)
        self.assertEqual(desktop['exempted'], ['battery', 'wifi'])
        self.assertIn('arrowUp', desktop['missing'])
        icons['wifi'] = '<path d="M1 1"/>'
        result = c.check_icons(self.js, self.css, data, self.config)
        self.assertTrue(any(e['name'] == 'wifi' and e['field'] == 'geometry' for e in result['errors']))

    def test_aliases_still_check_geometry_and_paint(self):
        icons = dict(self.data['icons'], up='<path d="M0 0" stroke="none"/>')
        result = c.check_icons(self.js, self.css, dict(self.data, icons=icons), self.config)
        self.assertEqual(result['aliases'], {'arrowUp': 'up', 'arrowDown': 'down', 'more': 'dots'})
        self.assertNotIn('arrowUp', result['missing'])
        self.assertNotIn('up', result['extra'])
        self.assertEqual({e['field'] for e in result['errors'] if e.get('catalog_name') == 'up'},
                         {'geometry', 'paint'})

    def test_reject_unknown_or_conflicting_icon_overrides(self):
        for config in [{'icon_aliases': {'unknown': 'up'}}, {'icon_missing_allowlist': {'wifi': ''}},
                       dict(self.config, icon_aliases={'battery': 'charge'})]:
            with self.assertRaises(ValueError):
                c.check_icons(self.js, self.css, self.data, config)

    def test_scan(self):
        sample = swift.uncomment('// Theme.RGBA(0xaaaaaa)\n/* 🧭 */\nlet button = "🚀"\n'
                                  'NSColor(srgbRed: 0.2, green: 1, blue: 1, alpha: 1)\n'
                                  'view.cornerRadius = 6\nTheme.RGBA(0x0a0e18)\n'
                                  'let another = "\\u{1F51D}"')
        result = c.scan(self.config, swift, {'other.swift': sample})
        self.assertEqual(result['counts'], {'color.review': 2, 'emoji.violation': 2, 'metric.review': 1})
        self.assertEqual(next(x['line'] for x in result['items'] if x['category'] == 'emoji'), 3)
        target = 'macos/Sources/Harbor/DesktopTab.swift'
        self.assertEqual('allow', c.scan(self.config, swift, {target: 'canvasWrap.layer = Theme.RGBA(0x0a0e18)'})['items'][0]['kind'])
        self.assertEqual('review', c.scan(self.config, swift, {target: 'other.layer = Theme.RGBA(0x0a0e18)'})['items'][0]['kind'])

    def test_lazy_colors_are_for_pending_sessions_only(self):
        target = 'macos/Sources/Harbor/SessionRecovery.swift'
        color = '    let ink = Theme.RGBA(0xcfe4ff).color'
        body = '\n'.join(['switch kind {', 'case .pending:', color, 'case .crash:', color, '}', color])
        items = c.scan(self.config, swift, {target: body})['items']
        self.assertEqual([x['kind'] for x in items], ['allow', 'violation', 'violation'])

    def test_suite_v2_portable_coverage(self):
        suite = c.HERE / 'suite-v2.json'
        data = json.loads(suite.read_text(encoding='utf-8'))
        self.assertTrue(55 <= len(data['core_scenes']) <= 65)
        self.assertEqual({f'M{i:02d}' for i in range(1, 12)},
                         {scene['module'] for scene in data['core_scenes']})
        self.assertEqual({'launch_isolated', 'seed_fixture', 'resize', 'action',
                          'query_state', 'snapshot'},
                         set(data['adapter_contract']['required_primitives']))
        self.assertEqual(6, len(data['skin_sweep']['application_themes']))
        self.assertEqual(8, len(data['skin_sweep']['terminal_themes']))
        self.assertEqual(2, len(data['responsive_scenes']))

    def test_fg_cursor(self):
        term = copy.deepcopy(self.data['term'])
        term['harbor']['fg'] = term['harbor']['cursor']
        result = c.compare_tokens(self.css, self.data['roles'], self.data['app'], term)
        self.assertTrue(any('t-fg->fg' in line for line in result['errors']))


    def test_raw_and_escaped_svg_and_duplicate_rejection(self):
        actual = swift.parse_icons('"one":#"<ellipse rx="3"/>"#,\n"two":"<path d=\\"M0 0\\"/>"')
        self.assertEqual(actual['one'], '<ellipse rx="3"/>')
        self.assertEqual(actual['two'], '<path d="M0 0"/>')
        with self.assertRaisesRegex(ValueError, 'duplicate'):
            swift.parse_icons('"one":"<path/>",\n"one":"<circle/>"')

    def test_unsupported_element_and_stroke_override(self):
        data = dict(self.data, icons=dict(self.data['icons'], sample='<ellipse rx="2"/>'),
                    elements=self.data['elements'] - {'ellipse'})
        issues = c.check_icons(self.js, self.css + '\n.ic { width: 15px; }', data)['errors']
        self.assertIn(dict(name='sample', field='unsupported_element', actual='ellipse'), issues)
        self.assertIn(dict(name='.ic', field='CSS size or stroke'), issues)
        a, b = (c.svg_signature(f'<g><path d="M1 1" stroke="{color}"/></g>')
                for color in ('none', 'currentColor'))
        self.assertEqual(a[0], b[0])
        self.assertNotEqual(a[1], b[1])

    def test_observed_draw_role_beats_config(self):
        scope = '.work-canvas'
        data = dict(self.data, bindings={scope: {'work-return-2': 'drawingRole'}},
                    uses={scope: {'drawingRole'}})
        config = {'component_token_bindings': {scope: {'work-return-2': 'badAlias'}}}
        rows = [x for x in c.check_local(self.css, data, config) if x['key'] == 'work-return-2']
        self.assertEqual(6, len(rows))
        self.assertTrue(all(x['binding'] == 'drawingRole' and x['referenced'] for x in rows))

    def test_multiline_color_and_text_presentation(self):
        body = 'NSColor(\n srgbRed: 0.8, green: 0, blue: 1, alpha: 1)\nlet s = "✓"\nlet b = "⚡"'
        rows = list(swift.candidates(body))
        self.assertEqual([(n, kind) for n, _, kind, _ in rows], [(1, 'color'), (3, 'symbol'), (4, 'emoji')])

    def test_catalog_does_not_waive_emoji(self):
        file = self.config['token_sources'][0]
        counts = c.scan(self.config, swift, {file: 'let e="🧭"\n.init(0xabcdef)'})['counts']
        self.assertEqual({'color.catalog': 1, 'emoji.violation': 1}, counts)

    def test_bad_input_is_distinct_from_contract_drift(self):
        import contextlib
        import io
        for data, code in [({'error_count': 0}, 0), ({'error_count': 2}, 1), (None, 2)]:
            stream = io.StringIO()
            error = ValueError('broken') if data is None else None
            with patch.object(sys, 'argv', ['check_contracts', '--json']), \
                    patch.object(c, 'audit', return_value=data, side_effect=error), \
                    contextlib.redirect_stdout(stream):
                self.assertEqual(code, c.main())
            self.assertEqual(json.loads(stream.getvalue()), data or {'status': 'invalid_input', 'error': 'broken'})

    def test_other_platform_can_supply_normalized_inventory(self):
        from types import SimpleNamespace
        config = {'platform': 'fixture', 'adapter': 'test_adapter', 'token_sources': [], 'literal_rules': []}
        data = dict(self.data, sources={'demo.css': 'sample'})
        adapter = SimpleNamespace(extract=lambda root, config: data, candidates=lambda _: [])
        with patch.object(c.importlib, 'import_module', return_value=adapter) as load:
            report = c.audit(config)
            load.assert_called_once_with('test_adapter')
        self.assertEqual((report['platform'], report['files']), ('fixture', 1))
        self.assertEqual(report['tokens']['error_count'], 0)


class PortableSuite(unittest.TestCase):
    def setUp(self):
        self.suite = json.loads((c.HERE / 'suite-v2.json').read_text(encoding='utf-8'))

    def test_all_baseline_ids_resolve(self):
        import re
        baseline = (c.ROOT / 'docs/dev/ui-baseline.md').read_text(encoding='utf-8')
        ids = set(re.findall(r'\bSM-V7-\d+\b', baseline))
        for scene in self.suite['core_scenes']:
            self.assertLessEqual(set(scene['baseline_ids']), ids)

    def test_fail_closed_on_bad_reference(self):
        for key, value in [('id', 'UI-M01-02'), ('fixture', ''), ('actions', []), ('assertions', [])]:
            bad = copy.deepcopy(self.suite)
            bad['core_scenes'][0][key] = value
            with self.assertRaises(ValueError):
                plan.validate(bad)
        self.suite['responsive_scenes'][0]['replay'].append('missing')
        with self.assertRaisesRegex(ValueError, 'unknown responsive'):
            plan.validate(self.suite)

    def test_no_single_image_or_stale_baseline_pass(self):
        self.suite['capture_policy']['single_image_never_passes'] = False
        with self.assertRaisesRegex(ValueError, 'evidence'):
            plan.validate(self.suite)
        self.suite['prototype_fingerprint']['prototype/styles.css'] = 'old'
        with self.assertRaisesRegex(ValueError, 'prototype changed'):
            plan.validate(self.suite)

    def test_one_process_per_side_and_all_sweep_pages(self):
        jobs = list(plan.plans(self.suite))
        self.assertEqual(len(jobs), len({job['id'] for job in jobs}))
        for job in jobs:
            names = [op['op'] for op in job['ops']]
            self.assertTrue(set(names) <= set(plan.PRIMITIVES))
            self.assertEqual(names.count('launch_isolated'), 1)
            self.assertEqual(names[:3], list(plan.PRIMITIVES[:3]))
            self.assertTrue(all(names[i-1] == 'query_state' for i, n in enumerate(names) if n == 'snapshot'))
        sweep, = [job for job in jobs if job['id'] == 'SKINS']
        self.assertEqual(sum(o['op'] == 'snapshot' for o in sweep['ops']), 6 * 2 + 8)

    def test_breakpoint_state_and_protocol_variants(self):
        jobs = {j['id']: j['ops'] for j in plan.plans(self.suite)}
        for suffix in ('rdp', 'vnc'):
            self.assertEqual(jobs['UI-M10-03-' + suffix][2]['variant'], suffix)
            self.assertEqual(jobs['UI-M10-04-' + suffix + '-reduced'][0]['motion'], 'reduced')
        narrow = jobs['RESP-900x900-UI-M02-01']
        self.assertEqual(narrow[1]['width'], 900)
        i = next(i for i, op in enumerate(narrow) if op.get('expect') == 'drawer.within_viewport')
        self.assertEqual(narrow[i+1]['checkpoint'], '2')
        self.assertEqual(jobs['UI-M11-02-reduced'][0]['motion'], 'reduced')


if __name__ == '__main__':
    unittest.main()
