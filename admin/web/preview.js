// A rough drawing of a template for recognizing it in a list. The app's renderer decides the real look.
import { h, s } from './dom.js';

const canvas = { small: [170, 170], medium: [364, 170], large: [364, 382], xlarge: [364, 570], circular: [76, 76], rectangular: [172, 76], inline: [240, 24] };
const tokens = {
  light: { bg: '#FFFFFF', fg: '#111111', muted: '#6E6E73', accent: '#E5372A', outer: '#F2F2F7', line: '#D1D1D6', dim: '#E5E5EA', onAccent: '#FFFFFF' },
  dark: { bg: '#111111', fg: '#F5F5F5', muted: '#98989D', accent: '#FF453A', outer: '#000000', line: '#3A3A3C', dim: '#2C2C2E', onAccent: '#FFFFFF' },
};
const samples = [[/^time\.hh/, '10'], [/^time\.mm/, '09'], [/^time/, '10:09'], [/^date/, '12'], [/temp|hi$|lo$/, '24'], [/battery|pct|progress/i, '80'], [/title|city|name/, 'Aa']];
const fill = (text) => String(text ?? '').replace(/\{\{(.*?)\}\}/g, (_, name) => samples.find(([pattern]) => pattern.test(name))?.[1] ?? '0').slice(0, 40);

export function preview(spec) {
  try { return draw(spec); } catch { return h('p', { className: 'small' }, 'لا توجد معاينة'); }
}

function draw(spec) {
  const [width, height] = canvas[spec.family];
  const colors = { ...tokens[spec.theme === 'dark' ? 'dark' : 'light'], ...(spec.palette ?? {}) };
  const color = (value, fallback = colors.fg) => {
    const text = typeof value === 'object' && value ? value.colors?.[0] : value;
    if (typeof text !== 'string') return fallback;
    const plain = text.startsWith('@') ? colors[text.slice(1)] ?? fallback : text;
    return /^#[0-9a-f]{6}([0-9a-f]{2})?$/i.test(plain) ? plain : fallback;
  };
  const label = (layer, x, y, w, size) => {
    const align = layer.align ?? 'center';
    const text = fill(layer.spans ? layer.spans.map((span) => span.text).join('') : typeof layer.value === 'object' ? layer.value?.en : layer.value);
    return s('text', { x: align === 'leading' ? x : align === 'trailing' ? x + w : x + w / 2, y: y + size * .35, fill: color(layer.color), 'font-size': size,
      'font-weight': ['bold', 'black', 'semibold'].includes(layer.font?.weight) ? 700 : 400, 'text-anchor': align === 'leading' ? 'start' : align === 'trailing' ? 'end' : 'middle', 'font-family': 'system-ui' }, text);
  };
  const layerView = (layer, box) => {
    const { x = 0, y = 0, w = width, h: tall = height } = layer.frame ?? box ?? {};
    const tint = color(layer.fill ?? layer.color ?? layer.onColor ?? layer.progressColor, colors.accent);
    switch (layer.type) {
      case 'text': return label(layer, x, y + tall / 2, w, Math.min(layer.font?.size ?? 14, tall * 1.1));
      case 'shape': return ['circle', 'sector'].includes(layer.kind) ? s('ellipse', { cx: x + w / 2, cy: y + tall / 2, rx: w / 2, ry: tall / 2, fill: tint })
        : s('rect', { x, y, width: w, height: tall, rx: layer.kind === 'capsule' ? Math.min(w, tall) / 2 : layer.cornerRadius ?? 0, fill: tint });
      case 'ring': case 'analogClock': {
        const r = Math.max(1, Math.min(w, tall) / 2 - 5);
        return s('circle', { cx: x + w / 2, cy: y + tall / 2, r, fill: 'none', stroke: tint, 'stroke-width': layer.type === 'ring' ? 8 : 2, 'stroke-dasharray': layer.type === 'ring' ? `${r * 4.4} ${r * 6.3}` : null });
      }
      case 'progressBar': return [s('rect', { x, y, width: w, height: tall, rx: tall / 2, fill: colors.dim }), s('rect', { x, y, width: w * .7, height: tall, rx: tall / 2, fill: tint })];
      case 'icon': return s('circle', { cx: x + w / 2, cy: y + tall / 2, r: Math.min(w, tall) / 3, fill: color(layer.color) });
      case 'stack': {
        const list = (layer.children ?? []).filter((child) => child.type !== 'spacer');
        const across = layer.axis === 'horizontal';
        return list.map((child, index) => layerView(child, across ? { x: x + (w / list.length) * index, y, w: w / list.length, h: tall } : { x, y: y + (tall / list.length) * index, w, h: tall / list.length }));
      }
      case 'button': case 'spacer': return null;
      default: return s('rect', { x, y, width: w, height: tall, rx: 6, fill: colors.muted, opacity: .25 });
    }
  };
  const radius = spec.family === 'circular' ? 38 : Math.min(26, height / 3);
  return s('svg', { viewBox: `0 0 ${width} ${height}`, role: 'img', 'aria-label': 'معاينة تقريبية' },
    s('rect', { width, height, rx: radius, fill: color(spec.background?.color ?? spec.background?.colors?.[0], colors.bg) }), (spec.layers ?? []).map((layer) => layerView(layer)));
}
