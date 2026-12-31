// 动效和材质示例共用同一张翻页键。预览仅绘制表面，点击和键盘由示例宿主管理。
const pagerPreview = window.pagerPreview = (() => {
  const look = new Map(window.YILAN_TOKENS.filter(t => t.group === 'Look').map(t => [t.name, t]));
  const metric = key => Number(look.get('Look.' + key).raw);
  const pressScale = metric('pagerPressScale');
  const style = document.documentElement.style;
  for (const key of ['pagerSize','pagerArrowSize','pagerArrowNudge','edgeInset','pagerPeekZone']) {
    style.setProperty('--' + key, metric(key) + 'px');
  }
  for (const key of ['pagerArrow','pagerArrowHover']) {
    style.setProperty('--' + key, look.get('Look.' + key).color);
  }
  style.setProperty('--pagerPressScale', pressScale);
  style.setProperty('--pagerDisabledOpacity', metric('pagerDisabledOpacity'));
  style.setProperty('--pagerArrowDisabled', look.get('Look.pagerArrowDisabled').color);
  for (const key of ['pagerFadeIn','pagerFadeOut','pagerFadeOutDelay']) {
    style.setProperty('--' + key, metric(key) + 's');
  }

  function face(direction, state = 'rest') {
    const previous = direction === 'previous';
    const highlight = state === 'release' ? '<span class="pagerHighlight"></span>' : '';
    return '<div class="pagerFace" data-direction="' + (previous ? 'previous' : 'next') + '" data-state="' + state + '">' +
      highlight + '<svg aria-hidden="true" viewBox="0 0 20 20"><path d="M6.25 2.5 13.75 10l-7.5 7.5"/></svg></div>';
  }
  const pair = state => face('previous',state) + face('next',state);
  // 外部持有选中索引。按钮只发出方向，不修改照片或推断循环规则。
  function mount(container, onStep) {
    for (const [direction, label, step] of [['previous','上一张',-1],['next','下一张',1]]) {
      const button = container.ownerDocument.createElement('button');
      button.type = 'button';
      button.setAttribute('aria-label',label);
      button.innerHTML = face(direction);
      button.onclick = () => onStep(step);
      container.append(button);
    }
    const [previous,next] = container.querySelectorAll('button');
    container.onkeydown = e => {
      if (e.metaKey || e.altKey || e.ctrlKey || e.isComposing) return;
      const target = {ArrowLeft:previous,ArrowRight:next}[e.key];
      if (!target) return;
      e.preventDefault();
      target.click();
    };
    // 靠近区只决定可见性，图形外的空白不能触发换片。
    const zone = metric('pagerPeekZone');
    container.onpointermove = e => {
      const rect = container.getBoundingClientRect();
      previous.classList.toggle('near',e.clientX < rect.left + zone);
      next.classList.toggle('near',e.clientX > rect.right - zone);
    };
    container.onpointerleave = () => {
      previous.classList.remove('near');
      next.classList.remove('near');
    };
    return (canGoBack,canGoForward) => {
      const focus = container.ownerDocument.activeElement;
      previous.disabled = !canGoBack;
      next.disabled = !canGoForward;
      if (focus === previous && !canGoBack) next.focus({preventScroll:true});
      if (focus === next && !canGoForward) previous.focus({preventScroll:true});
    };
  }
  return { face, pair, pressScale, mount };
})();

// 示例宿主保存照片与键盘状态。切换静态、动效预览时保留当前照片。
(() => {
  const panel = document.getElementById('pagerExample');
  const photos = document.getElementById('pagerPhotos');
  const album = [
    ['components/photos/07-sea-cliff.jpg','海崖'],
    ['components/photos/12-lighthouse.jpg','灯塔'],
    ['components/photos/08-mountain-lake.jpg','山间湖畔']
  ];
  let index = 1;
  const setEnabled = pagerPreview.mount(photos, step => {
    index = Math.max(0,Math.min(index + step,album.length - 1));
    draw();
  });
  const image = new Image();
  photos.prepend(image);
  function draw() {
    image.src = album[index][0];
    image.alt = album[index][1];
    panel.querySelector('output').textContent = image.alt + '  ·  ' + (index + 1) + ' / ' + album.length;
    setEnabled(index > 0,index < album.length - 1);
  }
  panel.querySelector('input').onchange = e => photos.classList.toggle('peek',e.target.checked);
  const metrics = [
    ['pagerSize','热区直径'],['pagerArrowSize','图标框'],['pagerSymbolPointSize','符号字号'],
    ['pagerArrowNudge','向外偏移'],['pagerPeekZone','边缘响应宽度']
  ];
  const sizes = panel.querySelector('.pagerSizes');
  for (const [name,label] of metrics) {
    const token = examples.get('Look.' + name);
    const button = document.createElement('button');
    button.innerHTML = label + '<span>' + token.value + '</span>';
    button.onclick = () => source(token);
    sizes.append(button);
  }
  window.showPagerExample = token => {
    const pager = !!token?.name.startsWith('Look.pager');
    panel.hidden = !pager;
    document.querySelector('#preview .example').hidden = pager;
    document.getElementById('themeInfo').hidden = pager;
    document.querySelector('#preview .contrast').hidden = pager;
    if (pager && !image.hasAttribute('src')) draw();
  };
})();
