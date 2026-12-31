'use strict';
const $ = selector => document.querySelector(selector);
const $$ = selector => Array.from(document.querySelectorAll(selector));
const tokens = window.YILAN_TOKENS;
const colors = tokens.filter(t => t.group === 'YilanColor' && t.kind === 'color');
const palette = {};
for (const t of colors) {
  if (!t.color) continue;
  const role = t.name.split('.')[1];
  palette[role] = t.color;
}

const kinds = {all:'全部', color:'颜色', metric:'尺寸', type:'排版', motion:'动效', effect:'效果'};
const uses = {
  surfaceCanvas:'画布背景', surfaceSidebar:'侧栏背景', textPrimary:'主要文字', textSecondary:'次要文字',
  actionPrimary:'主按钮', actionPrimaryHighContrast:'高对比主按钮', onPrimary:'主按钮文字',
  hintOpacity:'提示不透明度', onPrimaryHint:'主按钮快捷键', actionDestructive:'破坏性操作',
  hover:'悬停', hoverOnFill:'有底色时悬停', pressed:'按下', selection:'选中背景',
  selectionHover:'选中并悬停', selectionLabel:'选中文字', selectionRing:'底片和网格选中框', focus:'键盘焦点',
  control:'控件与进度', link:'文字链接', highlightFill:'键盘定位与菜单高亮'
};
const icons = {
  source:'M8 7 3 12l5 5M16 7l5 5-5 5M14 4l-4 16',
  dynamic:'M12 3v18M3 12a9 9 0 1 0 18 0 9 9 0 0 0-18 0M6 6l6 6M4 10l8 8',
  metric:'M4 6v12M20 6v12M4 12h16M8 9l-4 3 4 3M16 9l4 3-4 3',
  effect:'m2 8 10-5 10 5-10 5zM2 12l10 5 10-5M2 16l10 5 10-5',
  motion:'M2 18h4c8 0 4-12 12-12h4m-4-4 4 4-4 4'
};
const svg = key => '<svg aria-hidden="true" viewBox="0 0 24 24"><path d="' + icons[key] + '"/></svg>';
const escapeHTML = s => s.replaceAll('&','&amp;').replaceAll('<','&lt;').replaceAll('>','&gt;').replaceAll('"','&quot;');
const metricUses = {
  row:'常规行高', action:'操作按钮高度', actionWidth:'操作按钮最小宽度', labelSize:'操作按钮字号',
  compactLabelSize:'紧凑菜单字号', smallLabelSize:'设置按钮字号', captionSize:'单选说明字号', iconSize:'图标按钮符号',
  playbackHeight:'放映操作高度', playbackIconSlot:'放映图标槽', playbackGlyph:'放映符号高度',
  fieldRadius:'输入框圆角', panelRadius:'浮层圆角', choiceRadius:'勾选行圆角', compactMenuRadius:'紧凑菜单圆角',
  thumbnailRadius:'缩略图圆角', fieldInset:'搜索框内边距', fieldGap:'搜索图文间距', fieldFocusWidth:'焦点环宽度',
  choiceInset:'菜单内边距', choiceGap:'选项图文间距', itemInset:'反馈底色内缩', feedbackDuration:'悬停与选择时长',
  coverExpandDuration:'叠片展开时长', coverCollapseDuration:'叠片收起时长'
};
const usage = t => ({YilanColor:uses, YilanMetrics:metricUses}[t.group]?.[t.name.split('.')[1]]) || kinds[t.kind];
const search = $('input[type=search]');
const dialog = $('dialog');
let kind = 'all';
let visible = [];

$('#colorCount').textContent = colors.length;
$('#totalCount').textContent = tokens.length;
$('#filters').innerHTML = Object.entries(kinds).map(([id, title]) =>
  '<button data-kind="' + id + '">' + title + '</button>').join('');

function sample(t) {
  if (t.color) {
    const alpha = t.color.length === 9;
    return '<span class="swatch' + (alpha ? ' alpha' : '') + '" style="--paint:' + t.color + '" aria-hidden="true"></span>';
  }
  if (t.kind === 'color') return '<span class="swatch dynamic" title="随系统设置变化">' + svg('dynamic') + '</span>';
  const hex = t.raw.match(/0x[0-9a-f]{6}\b/gi);
  if (hex && hex.length > 1) {
    const gradient = hex.map(x => '#' + x.slice(2)).join(',');
    return '<span class="swatch" style="--paint:linear-gradient(110deg,' + gradient + ')"></span>';
  }
  return '<span class="swatch" aria-hidden="true">' + (t.kind === 'type' ? 'Aa' : svg(t.kind)) + '</span>';
}

function row(t, i) {
  const name = escapeHTML(t.name), group = escapeHTML(t.group) + '.';
  const position = escapeHTML(t.source) + ':' + t.line;
  const dynamic = t.kind === 'color' && !t.color;
  return '<div class="columns" role="row" data-index="' + i + '">' +
    '<div role="cell">' + sample(t) + usage(t) + '</div>' +
    '<div role="cell"><button class="columnName" title="复制 ' + name + '"><span>' + group + '</span>' + name.slice(group.length) + '</button></div>' +
    '<div role="cell"><button class="columnValue' + (dynamic ? ' dynamic' : '') + '" title="复制 ' + escapeHTML(t.color || t.raw) + '">' + escapeHTML(t.value) + '</button></div>' +
    '<div role="cell"><button class="source" title="' + position + '" aria-label="查看源码 ' + position + '">' + t.line + svg('source') + '</button></div></div>';
}

function display() {
  const hash = location.hash;
  const group = hash.split('/')[0];
  const components = ['#components','#component','#grid','#sidebar','#video'].includes(group);
  const all = ['#all','#motion','#effect'].includes(group);
  const language = !components && !all && hash !== '#colors';
  const current = language ? '#language' : group === '#component' ? '#component/0' : group;
  for (const a of $$('#sections a')) a.setAttribute('aria-current',
    a.hash === (components ? '#components' : '#language') ? 'page' : 'false');
  for (const a of $$('.subnav a')) a.setAttribute('aria-current', a.hash === current ? 'page' : 'false');
  $('#foundations').hidden = $('main').hidden = components;
  $('.subnav').hidden = hash === '#components';
  $('#examples').hidden = $('#fitExamples').hidden = $('#componentView').hidden = !components;
  $('#languageView').hidden = !language;
  $('.catalog').hidden = $('#preview').hidden = $('.search').hidden = language || components;
  window.showGallery(components ? hash : '');
  if (language || components) {
    visible = [];
    $('#rows').replaceChildren();
    window.renderTokenPreview?.([], 'all');
    return;
  }
  const base = all ? tokens : colors;
  const terms = search.value.trim().toLowerCase().split(/\s+/);
  visible = base.filter(t => {
    if (all && kind !== 'all' && t.kind !== kind) return false;
    const text = [t.name,t.raw,t.source,t.color,t.value,t.kind,kinds[t.kind],usage(t),terms[0] && window.tokenPreviewTitle?.(t)].join(' ').toLowerCase();
    return terms.every(term => text.includes(term));
  });
  $('#filters').hidden = !all;
  for (const b of $$('#filters button')) b.setAttribute('aria-pressed', String(b.dataset.kind === kind));
  $('#title').textContent = all ? ({motion:'动效预览',effect:'视觉效果'}[kind] || '全部 Token') : '界面语义色';
  $('#usage').textContent = all ? '用途 / 类型' : '用途';
  $('#value').textContent = all ? '数值 / 效果' : '色值 · sRGB';
  $('#result').textContent = visible.length + ' 项';
  $('#rows').innerHTML = visible.map(row).join('');
  window.renderTokenPreview?.(visible, all ? kind : 'all');
  $('#empty').hidden = visible.length > 0;
}

search.oninput = display;
$('#empty button').onclick = () => {
  if (['#motion','#effect'].includes(location.hash.split('/')[0])) history.replaceState(null,'','#all');
  kind = 'all';
  search.value = '';
  display();
  search.focus();
};
$('#filters').onclick = e => {
  const b = e.target.closest('button');
  if (!b) return;
  kind = b.dataset.kind;
  const hash = ['motion','effect'].includes(kind) ? '#' + kind : '#all';
  if (location.hash !== hash) history.replaceState(null,'',hash);
  display();
};
function route() {
  const group = location.hash.split('/')[0];
  kind = ['#motion','#effect'].includes(group) ? group.slice(1) : 'all';
  search.value = '';
  display();
  window.scrollTo(0,0);
}
window.onhashchange = route;
window.onkeydown = e => {
  if (dialog.open || e.ctrlKey || e.metaKey || e.altKey || e.isComposing) return;
  if (e.key === '/' && e.target !== search) {
    e.preventDefault();
    if (!$('#componentView').hidden) {
      const field = $('#gallery').contentDocument?.getElementById('find');
      if (field) { field.focus(); field.select(); }
      else location.hash = '#component/0';
      return;
    }
    if ($('.search').hidden) { history.replaceState(null,'','#all'); route(); }
    search.focus(); search.select();
  }
  if (e.key === 'Escape' && e.target === search) {
    e.preventDefault();
    if (search.value) { search.value = ''; display(); } else search.blur();
  }
};
$('#back').onclick = () => { $('#previewLink').focus(); window.scrollTo(0, 0); };
$('#previewLink').onclick = () => { $('#preview').focus(); $('#preview').scrollIntoView(); };

let timer;
function notify(text) {
  clearTimeout(timer);
  $('#toast').textContent = text;
  timer = setTimeout(() => { $('#toast').textContent = ''; }, 1900);
}
async function copy(text) {
  try {
    await navigator.clipboard.writeText(text);
  } catch {
    // 部分浏览器在 file:// 下不提供异步剪贴板。
    const input = document.createElement('textarea');
    const previous = document.activeElement;
    input.value = text;
    input.style.cssText = 'position:fixed;top:0;opacity:0';
    (dialog.open ? dialog : document.body).append(input);
    input.select();
    let ok = false;
    try { ok = document.execCommand('copy'); }
    catch { ok = false; }
    finally { input.remove(); previous.focus({preventScroll:true}); }
    if (!ok) return notify('复制受限，请在源码中手动复制');
  }
  notify('已复制');
}
function source(t) {
  const position = t.source + ':' + t.line;
  $('#file').textContent = position;
  $('#sourceName').textContent = t.name;
  dialog.querySelector('pre').textContent = t.raw;
  $('#systemInfo').hidden = t.kind !== 'color' || !!t.color;
  $('#openFile').href = '../' + t.source + '#L' + t.line;
  $('#copyPath').onclick = () => copy(position);
  $('#copyRaw').onclick = () => copy(t.raw);
  dialog.append($('#toast'));
  dialog.showModal();
}
dialog.onclose = () => { document.body.append($('#toast')); };
$('.close').onclick = () => dialog.close();
$('#rows').onclick = e => {
  const button = e.target.closest('button');
  if (!button) return;
  const t = visible[button.closest('[data-index]').dataset.index];
  if (button.matches('.source')) source(t);
  else if (button.matches('.columnName')) copy(t.name);
  else copy(t.color || t.raw);
};

function mode(theme) {
  const jade = theme !== 'system';
  theme = jade ? 'jade' : 'system';
  document.documentElement.dataset.mode = theme;
  window.galleryMode(jade);
  $('#accentNote').textContent = jade
    ? '默认使用玉青。键盘焦点跟随操作，选中框保留在所选项目上。'
    : '系统对照使用浏览器强调色。下方色样保留 Swift 原值。';
  for (const b of $$('[data-theme]')) b.setAttribute('aria-pressed', String(b.dataset.theme === theme));
  $('#themeInfo').textContent = jade
    ? '开关、勾选、进度和焦点使用玉青。键盘定位行采用深玉青背景。'
    : '开关、勾选、进度和焦点切换到浏览器系统色，主按钮与色卡保持原色。';
}
for (const b of $$('[data-theme]')) b.onclick = () => {
  mode(b.dataset.theme);
  const url = new URL(location);
  url.searchParams.set('theme', b.dataset.theme);
  try { history.replaceState(null, '', url); }
  catch { location.replace(url); }
};
function volume() {
  const input = $('#preview .volume input');
  input.disabled = !$('#music').checked;
  $('#preview .volume output').textContent = input.value + '%';
}
$('#preview .volume input').oninput = $('#music').onchange = volume;
$('#reset').onclick = () => {
  for (const checkbox of $$('.example input[type=checkbox]')) checkbox.checked = true;
  $('#preview .volume input').value = 60;
  volume();
};
$('#apply').onclick = () => notify('已应用到当前示例');

function luminance(color) {
  const [r,g,b] = color.slice(1).match(/../g).map(hex => {
    const c = parseInt(hex,16) / 255;
    return c <= .04045 ? c / 12.92 : ((c + .055) / 1.055) ** 2.4;
  });
  return .2126*r + .7152*g + .0722*b;
}
function ratio(title, text, fill) {
  const a = luminance(text), b = luminance(fill);
  const contrast = (Math.max(a,b) + .05) / (Math.min(a,b) + .05);
  return '<div class="ratio"><b aria-hidden="true" style="color:' + text + ';background:' + fill + '">Aa</b>' +
    title + '<span>' + contrast.toFixed(2) + '∶1</span></div>';
}
$('#ratios').innerHTML =
  ratio('主按钮文字', palette.onPrimary, palette.actionPrimary) +
  ratio('破坏性操作白字', '#FFFFFF', palette.actionDestructive) +
  ratio('画布次要文字', palette.textSecondary, palette.surfaceCanvas);

// 页面中的局部取值保留原调用点，避免将示例误计入静态 Token。
const examples = new Map(tokens.map(t => [t.name, t]));
function local(name, file, line, raw, size) {
  examples.set(name, { name:name + ' · 局部值', source:'app/Yilan/Views/' + file + '.swift', line, raw, size });
  return name;
}
const measurement = key => parseFloat(examples.get(key).raw);
function specimen(key, body, className = '') {
  const entry = examples.get(key);
  const title = escapeHTML(entry.name + ' · ' + entry.source + ':' + entry.line);
  return '<button data-name="' + key + '" title="' + title + '" class="' + className + '">' + body + '</button>';
}

const typeStyles = [
  [local('拖入标题','WelcomeAndDrop',118,'.font(.system(size: 20, weight: .semibold))',20),600,'拖入标题'],
  [local('更新标题','UpdateViews',86,'.font(.system(size: 17, weight: .semibold))',17),600,'更新标题'],
  [local('单行目录名','ViewingToolbar',169,'.font(.system(size: fileLine == nil ? 16 : 14, weight: .semibold))',16),600,'单行目录名'],
  [local('删除确认','DeleteConfirm',30,'.font(.system(size: 14, weight: .semibold))',14),600,'删除确认'],
  [local('更新正文','UpdateViews',189,'.font(.system(size: 13))',13),400,'更新正文'],
  ['YilanMetrics.labelSize',500,'操作按钮'],
  ['YilanMetrics.compactLabelSize',400,'设置查找'],
  ['YilanMetrics.smallLabelSize',500,'设置按钮'],
  ['Look.videoTime',500,'视频时间'],
  ['YilanMetrics.captionSize',400,'单选说明']
];
$('#typeRows').innerHTML = typeStyles.map(([key, weight, use]) => {
  const entry = examples.get(key);
  const size = entry.size ?? parseFloat(entry.value);
  const text = key === 'Look.videoTime' ? '01:24 / 03:06' : '日落湖畔';
  const weightName = {600:'半粗',500:'中等',400:'常规'}[weight];
  return specimen(key,
    '<span style="font-size:' + size + 'px;font-weight:' + weight + '">' + text + '</span>' +
    '<span>' + size + '</span><span>' + weightName + '</span><span class="origin">' + use + '</span>',
    'typeRow' + (entry.group ? '' : ' local'));
}).join('');

const leadingStyles = [
  [local('轻提示','StateCards',392,'.lineSpacing(2)',12), 500, 2],
  [local('更新说明','UpdateViews',190,'.lineSpacing(3)',13), 400, 3],
  [local('删除说明','DeleteConfirm',40,'.lineSpacing(12 * 0.55)',12), 400, 6.6]
];
$('#leadingSamples').innerHTML = leadingStyles.map(([key,weight,gap]) =>
  specimen(key,'<span class="origin">' + key + ' ＋' + gap + ' pt</span>' +
    '<span style="font-size:' + examples.get(key).size + 'px;font-weight:' + weight + ';gap:' + gap + 'px">' +
    '<span>落日映照湖面，</span><span>远山渐入暮色。</span></span>', 'local')
).join('');

const paintRoles = ['surfaceCanvas','surfaceSidebar','textPrimary','textSecondary',
                    'actionPrimary','onPrimary','selection','actionDestructive'];
$('#colorSamples').innerHTML = paintRoles.map(role => {
  const t = examples.get('YilanColor.' + role);
  return specimen(t.name, sample(t) + '<span>' + usage(t) + '</span><small>' + t.color + '</small>');
}).join('');

const corners = [
  ['YilanMetrics.compactMenuRadius','紧凑菜单'], ['YilanMetrics.fieldRadius','输入框'],
  ['YilanMetrics.choiceRadius','勾选行'], ['Look.panelRadius','信息面板'], ['YilanMetrics.panelRadius','浮层']
];
$('#radiusSamples').innerHTML = corners.map(([key,use]) => {
  const radius = measurement(key);
  return specimen(key,'<span style="border-radius:' + radius + 'px">' + radius + '</span>' + use);
}).join('');

const metric = key => measurement('YilanMetrics.' + key);
for (const name of ['action','actionWidth','row','iconSize','itemInset']) {
  $('#shapeSamples').style.setProperty('--' + name, metric(name) + 'px');
}
$('#actionBounds').textContent = '最小 ' + metric('actionWidth') + ' × ' + metric('action') + ' pt';
$('#iconBounds').textContent = '直径 ' + metric('row') + ' pt · 符号 ' + metric('iconSize') + ' pt';
$('#showBounds').onclick = e => {
  const hidden = $('#shapeSamples').classList.toggle('withoutBounds');
  e.currentTarget.setAttribute('aria-pressed', String(!hidden));
};

const gaps = [
  ['控件内部', ['YilanMetrics.fieldGap','搜索图文'], ['YilanMetrics.fieldInset','左右内距']],
  ['相邻操作', [local('排序菜单','SettingsView',276,'HStack(spacing: 8)',8),'排序菜单'],
               [local('确认按钮','DeleteConfirm',50,'HStack(spacing: 10)',10),'确认按钮']],
  ['最近记录上方', [local('紧凑窗口','WelcomeAndDrop',75,'.padding(.top, compact ? 16 : 26)',16),'紧凑窗口'],
                   [local('常规窗口','WelcomeAndDrop',75,'.padding(.top, compact ? 16 : 26)',26),'常规窗口']]
];
$('#gapSamples').innerHTML = gaps.map(([category,...pair]) =>
  '<div><strong>' + category + '</strong>' + pair.map(([key,use]) => {
    const entry = examples.get(key);
    const gap = entry.size ?? measurement(key);
    return specimen(key,'<span style="--gap:' + gap + 'px"></span><b>' + gap + '</b><span class="origin">' + use + '</span>',
      entry.group ? '' : 'local');
  }).join('') + '</div>'
).join('');
$('#shrinkText').onclick = e => {
  const narrow = $('#textExample').classList.toggle('narrow');
  e.currentTarget.setAttribute('aria-pressed', String(narrow));
};

const timings = [
  ['YilanMetrics.feedbackDuration','悬停与选择'], ['YilanMetrics.coverCollapseDuration','叠片收起'],
  ['YilanMetrics.coverExpandDuration','叠片展开'], ['Look.ambientFade','环境光渐变']
];
const longest = Math.max(...timings.map(([key]) => measurement(key)));
$('#motionSamples').innerHTML = timings.map(([key,use]) => {
  const seconds = measurement(key);
  return specimen(key, use + '<span><i style="width:' + seconds / longest * 100 + '%"></i></span><b>' +
    Math.round(1000 * seconds) + ' ms</b>');
}).join('');
$('#replay').onclick = () => {
  if (matchMedia('(prefers-reduced-motion:reduce)').matches) return notify('已开启减弱动态，保留终态');
  for (const bar of $$('#motionSamples i')) {
    for (const animation of bar.getAnimations()) animation.cancel();
    const duration = measurement(bar.closest('button').dataset.name) * 1000;
    bar.animate([{ opacity:0 }, { opacity:1 }], { duration, easing:'ease-out' });
  }
};
$('#languageView').onclick = e => {
  const key = e.target.closest('button[data-name]')?.dataset.name;
  if (key) source(examples.get(key));
};

mode(new URLSearchParams(location.search).get('theme'));
route();
