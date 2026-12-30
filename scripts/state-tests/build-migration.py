"""Compile the fixed v1 water + habit layout family into a data-only migration map."""
from pathlib import Path
import copy
import json
import runpy

base = Path('ios/WidgetKitCore')
fixtures = base / 'Tests/WidgetKitCoreTests/Fixtures/WidgetState'
compile_widget = runpy.run_path(str(Path(__file__).with_name('convert-reference.py')))['compile_widget']
original = json.loads((fixtures / 'reference.json').read_text())
rules = []
for count in (1, 2, 3):
    source = copy.deepcopy(original)
    source['settings']['habits']['default'] = source['settings']['habits']['default'][:count]
    output = compile_widget(source)
    slots = {
        'name': ('title', ['name.en', 'name.ar']),
        'settings.goal.default': ('number', ['state.0.goal']),
        'state.cups.max': ('number', ['state.0.max']),
        'state.cups.default': ('number', ['state.0.initial']),
    }
    for i in range(count):
        slots[f'settings.habits.default.{i}'] = ('text', [f'fields.{i}.default'])
    def assign(doc, path, value):
        parts = path.split('.')
        for part in parts[:-1]:
            doc = doc[int(part)] if isinstance(doc, list) else doc[part]
        if isinstance(doc, list):
            doc[int(parts[-1])] = value
        else:
            doc[parts[-1]] = value
    for key, (kind, paths) in slots.items():
        assign(source, key, {'slot': key, 'kind': kind})
        for path in paths:
            assign(output, path, {'slot': key})
    rules.append({'input': source, 'output': output})
(base/'Sources/WidgetKitCore/Resources/Spec/tracker-migration.json').write_text(
    json.dumps(rules, ensure_ascii=False, separators=(',', ':'))+'\n')
