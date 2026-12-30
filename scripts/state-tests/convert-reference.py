"""Compile the v1 tracker interchange format into native Widget Studio v2 JSON.
Run from the repository root with the source JSON as the only argument.
"""
import json
import math
from pathlib import Path
import re
import sys


def require(ok, path):
    if not ok:
        raise ValueError(path)


def keys(o, allowed, path):
    require(isinstance(o, dict), path)
    for key in o:
        require(key in allowed.split(), path + '.' + key)


def frame(x, y, w, h):
    return dict(x=round(x, 2), y=round(y, 2), w=round(w, 2), h=round(h, 2))


def compile_widget(source, scheme='dark'):
    keys(source, 'version name theme settings state computed actions layouts refresh', '$')
    require(source['version'] == 1, 'version')
    require(source['refresh'] == ['midnight'], 'refresh')
    require(scheme in ('light', 'dark'), 'theme')
    theme = source['theme']
    colors = {}
    for k, pair in theme.items():
        keys(pair, 'light dark', 'theme.' + k)
        require(all(re.fullmatch('#[0-9a-fA-F]{6}', pair[m]) for m in ('light', 'dark')), 'theme.' + k)
        colors['$theme.' + k] = pair[scheme]
    settings = source['settings']
    require(set(settings) == {'goal', 'habits'}, 'settings')
    for k, kind in [('goal', 'number'), ('habits', 'list')]:
        keys(settings[k], 'title type default', 'settings.' + k)
        require(settings[k]['type'] == kind, 'settings.' + k)
    goal, names = settings['goal']['default'], settings['habits']['default']
    require(type(goal) in (int, float) and math.isfinite(goal) and goal > 0, 'settings.goal.default')
    require(isinstance(names, list) and 1 <= len(names) <= 12, 'settings.habits.default')
    require(set(source['state']) == {'cups', 'log'}, 'state')
    require(source['state']['log'] == {'type': 'dayLog'}, 'state.log')
    cups = source['state']['cups']
    keys(cups, 'type default min max reset', 'state.cups')
    require(cups['type'] == 'counter' and cups['reset'] == 'daily' and cups['min'] == 0, 'state.cups')
    require(0 <= cups['default'] <= cups['max'] <= 1e9 and goal <= cups['max'], 'state.cups.max')
    state = [dict(key='cups', initial=cups['default'], min=0, max=cups['max'], goal=goal, reset='daily')]
    ids = ['habit' + str(i) for i in range(len(names))]
    fields = []
    for index, (key, name) in enumerate(zip(ids, names)):
        require(isinstance(name, str) and 0 < len(name) <= 100 and '{{' not in name, f'settings.habits.default[{index}]')
        state.append(dict(key=key, min=0, max=1, initial=0, reset='daily'))
        fields.append(dict(key=key+'Name', type='text', label=dict(en=f'Habit {index+1}',ar=settings['habits']['title']+' '+str(index+1)), default=name))
    state.append(dict(key='pending', formula='left '+' '.join(ids)))
    actions = {}
    for name, action in source['actions'].items():
        path = 'actions.' + name
        keys(action, 'do target by', path)
        if action['do'] == 'toggleDay':
            require(action['target'] == 'log' and 'by' not in action, path)
            actions[name] = None
        else:
            require(action['do'] == 'increment' and action['target'] == 'cups', path)
            by = action.get('by', 1)
            require(type(by) is int and 0 < abs(by) <= 10**9, path+'.by')
            actions[name] = 'cups ' + ('+=' if by > 0 else '-=') + ' ' + str(abs(by))
    used = set()
    refs = {'$state.cups': '{{state.cups}}', '$settings.goal': '{{state.cups.goal}}'}
    visiting = set()

    def expression(e, item, path, depth=0):
        require(depth <= 12, path)
        if isinstance(e, str):
            if e == '$item.name' and item:
                return '{{field.'+item+'Name}}'
            if e.startswith('$$'):
                return e[1:]
            if not e.startswith('$'):
                require('{{' not in e, path)
                return e
            if e.startswith('$computed.') and e not in refs:
                key = e[10:]
                require(key in source['computed'] and key not in visiting, path + ' ' + e)
                visiting.add(key)
                refs[e] = expression(source['computed'][key], None, 'computed.'+key, depth+1)
                visiting.remove(key)
            require(e in refs, path + ' ' + e)
            return refs[e]
        keys(e, 'op args', path)
        op, args = e['op'], e['args']
        if op == 'concat':
            result = ''.join(expression(a, item, path+f'.args[{i}]', depth+1) for i,a in enumerate(args))
            require(len(result) <= 200, path)
            return result
        if op in ('streak', 'doneToday') and item and args == ['$state.log', '$item.key']:
            return '{{state.' + item + ('.streak}}' if op == 'streak' else '.day0}}')
        if op == 'leftToday' and args == ['$state.log', '$settings.habits']:
            return '{{state.pending}}'
        if op == 'gte' and args == ['$state.cups', '$settings.goal']:
            return '{{state.cups.progress}} >= 1'
        if op == 'max' and args == [0, {'op':'sub', 'args':['$settings.goal','$state.cups']}]:
            return '{{state.cups.remaining}}'
        if op == 'min' and args == [1, {'op':'div', 'args':['$state.cups','$settings.goal']}]:
            return '{{state.cups.progress}}'
        raise ValueError(path+'.op')
    for key in source['computed']:
        expression('$computed.'+key, None, 'computed.'+key)

    def render(node, rect, path, item=None, depth=0, condition=None):
        x,y,w,h = rect
        require(depth <= 8 and w > 0 and h > 0, path)
        kind = node['type']
        common = 'type width height when color'
        allowed = {'VStack':'padding spacing background children','HStack':'padding spacing background children',
                   'Button':'label tap children','Text':'value size weight','Icon':'name','Spacer':'',
                   'Progress':'value','List':'items limit child'}
        require(kind in allowed, path+'.type')
        keys(node, common+' '+allowed[kind], path)
        if 'when' in node:
            test = expression(node['when'], item, path+'.when')
            require(test.startswith('{{state.'), path+'.when')
            condition = test if not condition else condition+' && '+test
        def layer(t, **props):
            o = dict(type=t, frame=frame(x,y,w,h), **props)
            if condition:
                o['when'] = condition
            return o
        if kind in ('VStack','HStack','List','Button'):
            if kind == 'Button':
                tap = node['tap']
                keys(tap,'action args',path+'.tap')
                require(tap['action'] in actions, path+'.tap.action')
                used.add(tap['action'])
                command = actions[tap['action']]
                if command is None:
                    require(item and tap.get('args') == {'key':'$item.key'},path+'.tap.args')
                    command=item+' = !'+item
                else:
                    require(not tap.get('args'),path+'.tap.args')
                require(len(node['children'])==1 and w>=44 and h>=44,path+'.touch')
                return render(node['children'][0],rect,path+'.children[0]',item,depth+1,condition)+[layer('button',action='state.run',arg=command)]
            if kind == 'List':
                require(node['items']=='$settings.habits' and len(ids)<=node['limit'],path+'.items')
                return [l for i,key in enumerate(ids) for l in render(node['child'],(x,y+i*h/len(ids),w,h/len(ids)),path+f'[{i}]',key,depth+1,condition)]
            vertical = kind == 'VStack'
            pad, gap = node.get('padding',0), node.get('spacing',0)
            children=node['children']
            require(1<=len(children)<=12,path+'.children')
            if 'background' in node:
                require(node['background']=='$theme.ground',path+'.background')
            space = (h if vertical else w)-2*pad-(len(children)-1)*gap
            def extent(c):
                v=c.get('height' if vertical else 'width')
                if type(v) in (int,float):
                    return v
                if vertical and c['type']=='HStack' and all(t['type']=='Button' for t in c['children']):
                    return 44
                if not vertical and c['type']=='Icon':
                    return 22
                if not vertical and c['type']=='Spacer':
                    return 4
                if not vertical and c.get('value',{}) and isinstance(c.get('value'),dict) and c['value'].get('op')=='streak':
                    return 30
                return 0
            fixed=[extent(c) for c in children]
            weights=[c.get('size',16) if not length else 0 for c,length in zip(children,fixed)]
            available=space-sum(fixed)
            require(available>=0,path+'.overflow')
            offset=pad
            out=[]
            for i,c in enumerate(children):
                length=fixed[i] or available*weights[i]/sum(weights)
                box=(x+pad,y+offset,w-2*pad,length) if vertical else (x+offset,y+pad,length,h-2*pad)
                out+=render(c,box,path+f'.children[{i}]',item,depth+1,condition)
                offset+=length+gap
            return out
        if kind=='Spacer':
            return []
        color=colors[node.get('color','$theme.ink')]
        value=node.get('value',node.get('name'))
        if isinstance(value,dict) and value.get('op')=='if':
            keys(value,'op args',path+'.if')
            test,yes,no=value['args']
            positive=expression(test,item,path+'.if')
            require(positive.startswith('{{state.'),path+'.if')
            negative=positive.replace(' >= 1',' < 1') if positive.endswith(' >= 1') else '!'+positive
            prop='name' if kind=='Icon' else 'value'
            return [l for branch,case in [(positive,yes),(negative,no)] for l in
                    render({k:v for k,v in {**node,prop:case}.items() if k!='when'},
                           rect,path+'.if',item,depth+1,branch if not condition else condition+' && '+branch)]
        if kind=='Text':
            return [layer('text',value=expression(value,item,path+'.value'),color=color,
                          font=dict(family='system',size=node.get('size',14),weight=node.get('weight','regular')),align='center',maxLines=1)]
        if kind=='Icon':
            require(value in ['circle','check-circle','plus','minus'],path+'.name')
            return [layer('icon',symbol='checkmark.circle.fill' if value=='check-circle' else value,size=18,color=color)]
        if kind=='Progress':
            return [layer('progressBar',progress=expression(value,item,path+'.value'),color=color,trackColor='#FFFFFF33')]
        raise ValueError(path)

    layouts={}
    for family,root in source['layouts'].items():
        sizes={'small':(170,170),'medium':(364,170),'large':(364,382),'lockInline':(240,24)}
        require(family in sizes,'layouts.'+family)
        layers=render(root,(0,0,*sizes[family]),'layouts.'+family)
        if family=='lockInline':
            require(len(layers)==1 and layers[0]['type']=='text','layouts.lockInline')
            layers[0]['color']='#FFFFFF'
        require(len(layers)<=30,'layouts.'+family+'.layers')
        layouts['inline' if family=='lockInline' else family]=dict(layers=layers)
    require(used==set(actions),'actions.unreachable')
    main='small' if 'small' in layouts else next(iter(layouts))
    return dict(specVersion=2,name=dict(en=source['name'],ar=source['name']),family=main,theme=scheme,
                palette=dict(bg=colors['$theme.ground'],fg=colors['$theme.ink'],accent=colors['$theme.accent']),
                background=dict(type='solid',color='@bg'),fields=fields,state=state,layers=layouts.pop(main)['layers'],sizes=layouts)


if __name__=='__main__':
    path=Path(sys.argv[1])
    require(path.stat().st_size<=200000,'size')
    print(json.dumps(compile_widget(json.loads(path.read_text(encoding='utf8'))),ensure_ascii=False,indent=2,allow_nan=False))
