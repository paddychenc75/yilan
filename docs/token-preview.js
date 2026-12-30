// 所有图层使用同一个时钟。单帧位置、倍率、重播均由这里驱动。
(() => {
  'use strict';
  const box = document.querySelector('#tokenPreview');
  const reduced = matchMedia('(prefers-reduced-motion: reduce)');
  let stop, speed = 1, selected = '';
  const renderers = { motion:window.tokenMotion, effect:window.tokenEffect };
  const label = kind => kind === 'motion' ? '播放' : '查看';
  // 中文搜索与预览共用同一个标题。动效在首次搜索时离屏取名，只缓存文字。
  const motionTitles = new Map();
  window.tokenPreviewTitle = t => {
    if (t.kind === 'effect') return window.tokenEffectTitle(t);
    if (t.kind !== 'motion') return '';
    if (!motionTitles.has(t.name)) {
      const sample = renderers.motion(t,document.createElement('div'));
      sample.animations.forEach(a => a.cancel());
      motionTitles.set(t.name,sample.title);
    }
    return motionTitles.get(t.name);
  };
  function reset() {
    stop?.();
    stop = null;
    box.replaceChildren();
    box.hidden = true;
    window.showPagerExample();
  }

  function show(t, group, play = false) {
    reset();
    selected = t.name;
    window.showPagerExample(t);
    const moving = t.kind === 'motion';
    box.hidden = false;
    box.innerHTML = `
      <div class="sampleStage" aria-hidden="true"></div>
      <section class="sampleContent">
        <div class="sampleHead"><strong></strong><div>
          <button data-step="-1" aria-label="上一项">‹</button><span></span><button data-step="1" aria-label="下一项">›</button>
        </div></div>
        <button class="viewToken" title="查看 Swift 原值"></button>
        <p></p>
        <div class="sampleActions"></div>
      </section>`;
    const find = s => box.querySelector(s);
    const stage = find('.sampleStage');
    const sample = renderers[t.kind](t,stage);
    const index = group.indexOf(t);
    find('.sampleHead strong').textContent = sample.title;
    find('.sampleHead span').textContent = (index + 1) + ' / ' + group.length;
    const title = find('.viewToken');
    title.textContent = t.name + ' ↗';
    title.onclick = () => source(t);
    find('.sampleContent p').textContent = sample.description;
    for (const b of box.querySelectorAll('[data-step]')) {
      b.disabled = group.length < 2;
      b.onclick = () => {
        const step = Number(b.dataset.step);
        show(group[(index + step + group.length) % group.length],group,!reduced.matches);
        find('[data-step="' + step + '"]').focus({ preventScroll:true });
      };
    }
    document.querySelectorAll('.previewToken').forEach(b => b.setAttribute('aria-pressed',String(b.dataset.name === selected)));
    const controls = find('.sampleActions');
    if (!moving) {
      controls.innerHTML = '<button aria-pressed="false">切换背景</button><span>浏览器材质示意</span>';
      const b = controls.firstChild;
      b.onclick = () => b.setAttribute('aria-pressed',stage.classList.toggle('plain'));
      return;
    }
    const {duration, animations} = sample;
    controls.innerHTML = `
      <div class="sampleTime"><input type="range" min="0" max="${duration}" step="1" value="0" aria-label="动效时间轴">
      <span></span></div>
      <div class="sampleKeys"><button class="runMotion"></button><button class="restartMotion">重播</button>
        <div role="group" aria-label="播放速度"><button>0.25×</button><button>0.5×</button><button>1×</button></div>
      </div>`;
    const slider = find('input'), toggle = find('.runMotion');
    let frame, last, time = 0;
    const seek = value => {
      time = Math.min(duration,value);
      for (const a of animations) a.currentTime = time;
      slider.value = Math.round(time);
      const text = Math.round(time) + ' / ' + duration + ' ms';
      find('.sampleTime span').textContent = text;
      slider.setAttribute('aria-valuetext',text);
    };
    const pause = () => {
      cancelAnimationFrame(frame);
      frame = undefined;
      toggle.textContent = '播放';
    };
    const tick = now => {
      seek(time + Math.max(0,now - last)*speed);
      last = now;
      if (time >= duration) pause();
      else frame = requestAnimationFrame(tick);
    };
    function start() {
      pause();
      if (time >= duration) seek(0);
      toggle.textContent = '暂停';
      last = performance.now();
      frame = requestAnimationFrame(tick);
    }
    // 系统偏好变化时保留当前项目、播放倍率和焦点，不重建列表或打断静态预览。
    const updateMotion = () => { pause();seek(reduced.matches ? duration : 0); };
    reduced.addEventListener('change', updateMotion);
    stop = () => {
      reduced.removeEventListener('change', updateMotion);
      pause();
      animations.forEach(a => a.cancel());
    };
    const rates = [...controls.querySelectorAll('[role=group] button')];
    function rate(v) {
      speed = v;
      for (const b of rates) b.setAttribute('aria-pressed',String(parseFloat(b.textContent) === v));
    }
    rates.forEach(b => b.onclick = () => rate(parseFloat(b.textContent)));
    rate(speed);
    toggle.onclick = () => frame === undefined ? start() : pause();
    find('.restartMotion').onclick = () => { seek(0);start(); };
    slider.onpointerdown = pause;
    slider.oninput = () => { pause();seek(slider.valueAsNumber); };
    pause();
    seek(reduced.matches && !play ? duration : 0);
    if (play) start();
  }

  window.renderTokenPreview = (visible,kind) => {
    reset();
    if (!visible.length) return;
    const rows = document.querySelector('#rows');
    const items = visible.filter(t => renderers[t.kind]);
    for (const cell of rows.querySelectorAll('[data-index]')) {
      const t = visible[Number(cell.dataset.index)];
      if (!renderers[t.kind]) continue;
      const b = document.createElement('button');
      b.className = 'previewToken';
      b.dataset.name = t.name;
      b.textContent = t.kind === 'motion' ? '▶ 预览' : '看效果';
      b.setAttribute('aria-label', label(t.kind) + ' ' + t.name);
      b.onclick = e => {
        e.stopPropagation();
        show(t,items.filter(v => v.kind === t.kind),t.kind === 'motion' && !reduced.matches);
        box.scrollIntoView({ block:'nearest' });
        if (e.detail === 0) box.querySelector('.runMotion,.sampleActions button').focus({preventScroll:true});
      };
      const caption = document.createElement('span');
      caption.textContent = window.tokenPreviewTitle(t) || usage(t);
      caption.className = 'sampleCaption';
      cell.firstElementChild.replaceChildren(b,caption);
    }
    if (items.length && renderers[kind]) {
      const linked = location.hash.split('/')[1];
      const first = items.find(t => t.name === linked) || items.find(t => t.name === selected) || items.find(t => t.name === 'YilanMetrics.coverExpandDuration') || items[0];
      show(first,items,first.name === linked && first.kind === 'motion' && !reduced.matches);
    }
  };
  display();
})();
