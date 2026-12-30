// 组件与区块共用一套目录。区块只登记实际用到的组件，详情页据此反向链接。
(() => {
  // 子文档自行加载基础样式和 Token。宿主只传递主题与路由。
  let frame = document.getElementById('gallery');
  const fit = document.getElementById('fitExamples');
  const blocks = document.getElementById('blocks');
  const related = document.getElementById('related');
  const heading = document.getElementById('sectionName');
  const scenes = [
    {hash:'#grid', title:'网格与分组', description:'按日期分组，调整缩略图大小。', parts:[1,3,4,10,12,18,22],
     visual:'<img alt="" src="components/photos/07-sea-cliff.jpg"><img alt="" src="components/photos/12-lighthouse.jpg"><img alt="" src="components/photos/08-mountain-lake.jpg"><img alt="" src="components/photos/06-sunset-boats.jpg">'},
    {hash:'#sidebar', title:'面板与目录', description:'切换面板高度，查找并展开目录。', parts:[7,11,8,9,3,4,21,22],
     visual:'<i></i><i></i><i></i>'},
    {hash:'#video', title:'视频选帧', description:'拖动时间轴，逐帧查看并选取画面。', parts:[0,2,12,8],
     visual:'<img alt="" src="components/photos/18-river-rocks.jpg"><svg viewBox="0 0 24 24"><path d="m8 5 11 7-11 7z"/></svg><i></i>'}
  ];
  document.getElementById('blockCards').innerHTML = scenes.map(s =>
    '<a href="'+s.hash+'"><span aria-hidden="true" class="mini '+s.hash.slice(1)+'">'+s.visual+'</span>'+
    '<span><strong>'+s.title+'</strong><small>'+s.description+'</small></span>'+
    '<svg aria-hidden="true" viewBox="0 0 24 24"><path d="m9 5 7 7-7 7"/></svg></a>'
  ).join('');

  let page = '', original = false, names = [];
  function context(hash) {
    const scene = scenes.find(s => hash === s.hash);
    const index = Number(hash.split('/')[1]);
    blocks.hidden = hash !== '#components';
    heading.textContent = scene ? '区块 · ' + scene.title : names[index] || '组件文档';
    const links = scene ? scene.parts.map(i => ['#component/'+i,names[i]]) :
      scenes.filter(s => s.parts.includes(index)).map(s => [s.hash,s.title]);
    related.hidden = !links.length || !names.length || !hash;
    related.innerHTML = related.hidden ? '' : '<span>'+(scene?'组成组件':'相关区块')+'</span>'+
      links.map(([url,label]) => '<a href="'+url+'">'+label+' →</a>').join('');
  }
  window.galleryMode = jade => {
    const root = frame.contentDocument?.documentElement;
    if (root) root.dataset.theme = jade ? 'jade' : 'system';
  };
  window.showGallery = hash => {
    context(hash);
    if (page === hash) return;
    page = hash;
    contentObserver.disconnect();
    // 在挂载前设置 srcdoc，避免切换示例时给浏览器写入额外的子页面历史。
    const next = document.createElement('iframe');
    next.id = frame.id;
    next.title = frame.title;
    const current = /^#component\/(\d+)$/.exec(hash);
    const index = current ? +current[1] : 0;
    const board = {'#components':1094,'#sidebar':1074,'#grid':1073,'#video':1075}[hash] || 1076;
    if (page) next.srcdoc = `<!doctype html><html lang="zh-CN" data-overview="${hash === '#components'}" data-theme="${document.documentElement.dataset.mode}">
<head><meta charset="utf-8"><base target="_blank">
<link rel="stylesheet" href="components/colors.css">
<link rel="stylesheet" href="components/base.css">
<link rel="stylesheet" href="components/scroll.css">
<link rel="stylesheet" href="components/gallery.css">
<link rel="stylesheet" href="components/overview.css">
<link rel="stylesheet" href="components/dialog.css">
<link rel="stylesheet" href="components/buttons.css">
<link rel="stylesheet" href="components/tags.css">
<link rel="stylesheet" href="components/registry.css">
<link rel="stylesheet" href="components/keys.css">
<link rel="stylesheet" href="components/setting-parts.css">
<link rel="stylesheet" href="components/media-parts.css">
<link rel="stylesheet" href="components/playback-parts.css">
<link rel="stylesheet" href="components/viewer-parts.css">
<link rel="stylesheet" href="components/library-parts.css">
<link rel="stylesheet" href="components/frame-parts.css">
<link rel="stylesheet" href="components/scene-parts.css">
<link rel="stylesheet" href="components/strip-parts.css">
<link rel="stylesheet" href="components/feedback-parts.css">
<link rel="stylesheet" href="components/choice-parts.css">
<link rel="stylesheet" href="components/dropdown.css">
<link rel="stylesheet" href="components/look-parts.css">
<link rel="stylesheet" href="components/surface-parts.css">
</head><body><main></main>
<script src="components/photos.js"></script>
<script src="components/icons.js"></script>
<script src="components/business.js"></script>
<script src="components/dialog.js"></script>
<script src="components/dropdown.js"></script>
<script src="components/buttons.js"></script>
<script src="components/catalog.js"></script>
<script src="components/grid.js"></script>
<script src="components/video.js"></script>
<script src="components/overview.js"></script>
<script src="components/registry.js"></script>
<script src="components/keys.js"></script>
<script src="components/setting-parts.js"></script>
<script src="components/media-parts.js"></script>
<script src="components/playback-parts.js"></script>
<script src="components/viewer-parts.js"></script>
<script src="components/library-parts.js"></script>
<script src="components/frame-parts.js"></script>
<script src="components/scene-parts.js"></script>
<script src="components/strip-parts.js"></script>
<script src="components/feedback-parts.js"></script>
<script src="components/choice-parts.js"></script>
<script src="components/surface-parts.js"></script>
<script src="components/look-parts.js"></script>
<script src="components/start.js"></script>
<script>startGallery(${board},${index})</script>
</body></html>`;
    const previous = frame;
    frame = next;
    viewportObserver.disconnect();
    if (page) next.onload = loaded;
    previous.replaceWith(next);
    if (page) viewportObserver.observe(next);

  };
  function resize() {
    const doc = frame.contentDocument;
    if (!page || !doc?.body || !frame.clientWidth) return;
    const overview = page === '#components';
    const scale = overview || original ? 1 : Math.min(1, Math.max(.65, frame.clientWidth / 1216));
    doc.body.style.zoom = scale;
    const content = doc.querySelector('main');
    if (!content) return;
    const height = Math.ceil(content.getBoundingClientRect().height);
    frame.style.height = (height + (content.getBoundingClientRect().width > frame.clientWidth + .5 ? 18 : 0)) + 'px';
    fit.textContent = original ? '适应窗口' : '原大 100%';
    fit.hidden = overview || frame.clientWidth >= 1216;
  }
  const contentObserver = new ResizeObserver(resize);
  function loaded() {
    if (this !== frame) return;
    const content = frame.contentDocument?.querySelector('main');
    if (!content || !page) return;
    names = frame.contentWindow.componentNames || [];
    context(page);
    resize();
    contentObserver.observe(content);
    window.galleryMode(document.documentElement.dataset.mode === 'jade');
  }
  window.galleryNavigate = (hash, inPlace = false) => {
    // 侧栏已在原位切换内容，保留搜索条件和滚动位置。前进、后退仍按地址重建。
    if (inPlace) page = hash;
    location.hash = hash;
  };
  fit.onclick = () => { original = !original; resize(); };
  const viewportObserver = new ResizeObserver(resize);
})();
