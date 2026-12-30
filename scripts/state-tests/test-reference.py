"""Run with Python 3 and jsonschema 4 from the repository root."""
import json
from pathlib import Path
import runpy
import subprocess
import sys
import tempfile
import unittest

from jsonschema import Draft202012Validator

root = Path('ios/WidgetKitCore')
fixtures = root / 'Tests/WidgetKitCoreTests/Fixtures/WidgetState'
schema = Draft202012Validator(json.loads((root / 'Sources/WidgetKitCore/Resources/Spec/widget-spec.v1.schema.json').read_text()))
script = Path(__file__).with_name('convert-reference.py')
convert = runpy.run_path(str(script))['compile_widget']


def validate(raw):
    # Check the persisted schema after separating the accessory and AI envelope.
    body = dict(raw)
    for key in ('palette', 'inventory', 'wiring'):
        body.pop(key, None)
    body['schemaVersion'] = body.pop('specVersion')
    body['id'] = 'test'
    body['sizes'] = dict(body.get('sizes', {}))
    inline = body['sizes'].pop('inline', None)
    if not body['sizes']:
        del body['sizes']
    schema.validate(body)
    if inline:
        body.pop('sizes', None)
        schema.validate(dict(body, family='inline', **inline))


class ReferenceTest(unittest.TestCase):
    def setUp(self):
        self.src = json.loads((fixtures / 'reference.json').read_text())

    def test_examples(self):
        for name in ('daily-habits', 'water', 'paged-habits'):
            validate(json.loads((fixtures / (name+'.json')).read_text()))

    def test_roundtrip(self):
        out = convert(self.src)
        self.assertEqual(out, json.loads((fixtures / 'converted.json').read_text()))
        validate(out)
        light = convert(self.src, 'light')
        validate(light)
        self.assertNotEqual(out['palette'], light['palette'])
        self.assertEqual(out['state'], light['state'])
        self.assertEqual(out['state'][0]['goal'], 8)
        self.assertEqual(out['state'][0]['max'], 20)
        self.assertEqual(out['state'][-1]['formula'], 'left habit0 habit1 habit2')
        self.assertIn('{{state.pending}}', out['sizes']['inline']['layers'][0]['value'])
        self.assertEqual({l['arg'] for l in out['layers'] if l['type']=='button'}, {'cups += 1','cups -= 1'})
        for i in range(3):
            self.assertIn(f'habit{i} = !habit{i}', [l.get('arg') for l in out['sizes']['medium']['layers']])

    def test_duplicate_names(self):
        self.src['settings']['habits']['default'] = ['مشي','مشي']
        self.assertEqual([f['key'] for f in convert(self.src)['fields']], ['habit0Name','habit1Name'])

    def test_cycle(self):
        self.src['computed']['cupsLeft'] = '$computed.cupsLeft'
        with self.assertRaisesRegex(ValueError, 'computed.cupsLeft'):
            convert(self.src)

    def test_zero(self):
        self.src['settings']['goal']['default'] = 0
        with self.assertRaisesRegex(ValueError, 'settings.goal.default'):
            convert(self.src)

    def test_unknown_command(self):
        self.src['actions']['addCup']['do'] = 'exec'
        with self.assertRaisesRegex(ValueError, 'actions.addCup'):
            convert(self.src)

    def test_oversize(self):
        with tempfile.NamedTemporaryFile() as f:
            f.write(b' '*200001)
            f.flush()
            run = subprocess.run([sys.executable, script, f.name], capture_output=True)
            self.assertNotEqual(run.returncode, 0)
            self.assertIn(b'ValueError: size', run.stderr)

    def test_action_missing(self):
        del self.src['actions']['addCup']
        with self.assertRaisesRegex(ValueError, 'layouts.small.*tap.action'):
            convert(self.src)


if __name__ == '__main__':
    unittest.main()
