// Small DOM helpers. Text always goes in as text, never as HTML.
const svg = 'http://www.w3.org/2000/svg';

function build(element, props, children) {
  for (const [key, value] of Object.entries(props ?? {})) {
    if (value === undefined || value === null || value === false) continue;
    if (key.startsWith('on')) element.addEventListener(key.slice(2), value);
    else if (key in element && !(element instanceof SVGElement) && !['list', 'form'].includes(key)) element[key] = value;
    else element.setAttribute(key, value === true ? '' : value);
  }
  element.append(...children.flat(Infinity).filter((child) => child !== null && child !== undefined && child !== false));
  return element;
}
export const h = (tag, props, ...children) => build(document.createElement(tag), props, children);
export const s = (tag, props, ...children) => build(document.createElementNS(svg, tag), props, children);

const paths = {
  home: 'M4 11l8-7 8 7v9h-5v-6H9v6H4z', tune: 'M4 7h10M18 7h2M4 17h2M10 17h10M16 5v4M8 15v4',
  star: 'M12 4l2.5 5.2 5.7.8-4.1 4 1 5.6-5.1-2.7-5.1 2.7 1-5.6-4.1-4 5.7-.8z', grid: 'M4 4h7v7H4zM13 4h7v7h-7zM4 13h7v7H4zM13 13h7v7h-7z',
  bell: 'M6 16V11a6 6 0 0112 0v5l2 2H4zM10 21h4', history: 'M4 12a8 8 0 108-8 8 8 0 00-7 4M4 4v4h4M12 8v5l3 2',
};
export const icon = (name) => s('svg', { class: 'icon', viewBox: '0 0 24 24', 'aria-hidden': 'true' }, s('path', { d: paths[name] }));

export const button = (label, onclick, kind = 'text', props = {}) => h('button', { type: 'button', className: `button ${kind}`, onclick, ...props }, label);
export const badge = (label, kind = '') => h('span', { className: `badge ${kind}` }, label);
export const field = (label, control, hint) => h('label', { className: 'field' }, h('span', null, label), control, hint && h('span', { className: 'small' }, hint));

export function toggle(label, checked, onchange, props = {}) {
  return h('label', { className: 'switch' }, h('input', { type: 'checkbox', role: 'switch', checked, onchange: (event) => onchange(event.target.checked), ...props }), h('span', null, label));
}

export function select(options, value, onchange, props = {}) {
  return h('select', { onchange: (event) => onchange(event.target.value), ...props }, options.map(([key, label]) => h('option', { value: key, selected: key === value }, label)));
}

let timer;
export function toast(message) {
  const bar = document.getElementById('snackbar');
  bar.textContent = message;
  bar.hidden = false;
  clearTimeout(timer);
  timer = setTimeout(() => { bar.hidden = true; }, 7000);
}

/** A modal dialog; resolves with what `submit` returns, or null when it was closed. A refused submit stays open. */
export function dialog(title, content, { submit, label = 'موافق', kind = 'filled', ready } = {}) {
  return new Promise((resolve) => {
    let result = null;
    const error = h('p', { className: 'error', role: 'alert' });
    const confirm = submit && h('button', { type: 'submit', className: `button ${kind}` }, label);
    const form = h('form', {
      onsubmit: async (event) => {
        event.preventDefault();
        error.textContent = '';
        confirm.disabled = true;
        try { result = (await submit()) ?? true; box.close(); } catch (problem) { error.textContent = problem.message; } finally { confirm.disabled = ready ? !ready() : false; }
      },
      oninput: () => { if (ready && confirm) confirm.disabled = !ready(); },
    }, h('h2', { id: 'dialog-title' }, title), content, error, h('div', { className: 'actions' }, button(submit ? 'إلغاء' : 'إغلاق', () => box.close()), confirm));
    const box = h('dialog', { 'aria-labelledby': 'dialog-title', onclose: () => { box.remove(); resolve(result); } }, form);
    if (ready && confirm) confirm.disabled = !ready();
    document.body.append(box);
    box.showModal();
  });
}
