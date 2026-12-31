// Look 中的视觉效果。每项示例只绘制静态状态，复用本页的画布、强调色和本地图片。
(() => {
  'use strict'
  const paths = {
    folder:'M3 7V5h7l2 2h9v12H3zM3 10h18',
    next:'M9 5l7 7-7 7', prev:'M15 5l-7 7 7 7',
    image:'M3 4h18v16H3zM3 17l5-5 3 3 4-5 6 7M8 9h.1',
    ok:'M4 12l5 5L20 6', plus:'M4 12h16M12 4v16', minus:'M4 12h16',
    filter:'M4 6h16M7 12h10M10 18h4',
    copy:'M9 9h11v12H9zM5 16H4V3h11v2',
    volume:'M3 9h4l5-4v14l-5-4H3zM16 9q3 3 0 6M19 6q6 6 0 12',
    play:'M7 5l12 7-12 7z', pause:'M6 5h3v14H6zM15 5h3v14h-3z',
    star:'M12 3l3 6 6 1-4.5 4.5 1 6L12 18l-5.5 2.5 1-6L3 10l6-1z'
  }
  const icon = (name, box='0 0 24 24') => '<svg viewBox="'+box+'"><path d="'+paths[name]+'"'+
    (['play','pause','star'].includes(name) ? ' fill="currentColor"' : '') + '/></svg>'
  const photo = (state='') => '<span class="ytfx-photo '+state+'"></span>'
  const thumbs = '<div class="ytfx-strip">'+photo()+photo('ytfx-chosen')+photo()+'</div>'
  const brand = '<img class="ytfx-icon" src="../app/Yilan/AppIcon.icon/Assets/Clear.png" alt="">'
  const first = '<div class="ytfx-welcome">'+brand+'</div>'
  const art = '<span class="ytfx-art"><i class="ytfx-back"></i><i class="ytfx-paper"></i><i class="ytfx-front"></i></span>'
  const strip = '<div class="ytfx-stripBg">'+thumbs+'</div>'
  const slider = '<span class="ytfx-track"></span>'
  const video = '<div class="ytfx-video ytfx-glass"><span>'+icon('play')+'</span><span>0:18</span>'+slider+
    '<span>0:30</span>'+icon('volume')+'</div>'
  const menu = '<div class="ytfx-menu ytfx-glass"><div>'+icon('folder')+'海岸漫游'+icon('next')+
    '</div><div>'+icon('folder')+'日落湖畔'+icon('next')+'</div></div>'
  const panel = '<div class="ytfx-panel ytfx-glass">'+photo()+
    '<div><strong>日落湖畔</strong><span>6000 × 4000</span><span>35 mm　ƒ/4</span></div></div>'
  const bar = '<div class="ytfx-bar ytfx-glass">'+['prev','pause','next'].map(name =>
    icon(name, '4 5 16 14')).join('')+'</div>'
  const side = '<div class="ytfx-side"><strong>个人收藏</strong><div>'+icon('image')+'图片</div><div>'+
    icon('folder')+'海岸漫游</div></div>'
  const segments = '<div class="ytfx-segments"><span>全部</span><span>照片</span><span>视频</span></div>'
  const type = '<div class="ytfx-slab">'+segments+'</div>'
  const fileButton = '<span class="ytfx-btn">'+icon('folder')+'打开文件夹</span>'
  const grid = '<div class="ytfx-grid">'+Array.from({length:12},()=>photo()).join('')+'</div>'
  const head = '<div class="ytfx-head">'+icon('folder')+'海岸漫游'+icon('filter')+'</div>'
  const bottom = '<div class="ytfx-floor">12 张照片</div>'
  const overlay = '<div class="ytfx-tile">'+photo()+'<span>'+icon('play')+'00:18</span><span>'+icon('star')+'4</span></div>'

  // 让同一目标既能看到材料本身，也能看到叠放后仍然露出的部分。
  function album(part, covered) {
    const material = covered ? 'ytfx-mounted' : 'ytfx-cloth'
    const name = part === 'paper' ? 'ytfx-mat' : 'ytfx-'+part
    return '<div class="ytfx-album '+material+'"><span class="ytfx-layer '+name+'"></span>'+icon('next')+
      '<div class="ytfx-stack"><span class="ytfx-layer ytfx-back"></span><span class="ytfx-layer ytfx-middle"></span>'+
      '<span class="ytfx-layer ytfx-mat">'+(covered ? photo() : icon('folder'))+'</span></div></div>'
  }
  function folder(part) {
    if (part === 'shadow') return art
    return '<span class="ytfx-art"><i class="ytfx-'+part+'"></i></span>'+icon('next')+art
  }
  const examples = {
    'FolderTile.clothBack':['素面叠册底片','未取得封面时，后片用低饱和灰绿衬出层次。左侧为单层，右侧为叠放效果。',album('back',false)],
    'FolderTile.clothMiddle':['素面叠册中片','中间一层稍亮，让上下两道纸边能分开看。',album('middle',false)],
    'FolderTile.photoBack':['照片叠册底片','有照片的叠册改用偏暖的中性灰，后片露在最上方。',album('back',true)],
    'FolderTile.photoMiddle':['照片叠册中片','浅灰中片隔开照片与后片，中央略亮。',album('middle',true)],
    'FolderTile.paper':['相纸底色','前片铺在照片下方。右侧保留一圈纸边，较深的一端位于右下角。',album('paper',true)],
    sidebarSheen:['侧栏顶光','从顶部向下 180 pt 逐渐褪去白色高光。这里显示侧栏上部。',side],
    windowRim:['窗口轮廓','深色外线和浅色内线各占一个像素，顶边再加一道柔光。用于自绘窗口边缘。',
      '<div class="ytfx-window"><div><i></i><i></i><i></i></div>'+photo()+'</div>'],
    shadowMenu:['浮动菜单阴影','细黑外沿与两层投影叠加，较远的一层向下偏移 14 pt。',menu],
    shadowPanel:['信息面板阴影','面板用更宽的 50 pt 模糊范围，让边缘从照片上浮起。',panel],
    shadowBar:['放映条阴影','展示控制条中间三键。底板高 51 pt，播放键直径 36 pt。短投影勾出边缘，第二层向下偏移 10 pt。',bar],
    badge:['缩略图角标','半透明深底隔开图像与数字。网格用 11 pt 等宽数字显示时长和评分。',overlay],
    thumbSelected:['底片选中框','普通窗口中，当前照片宽 90 pt、高 60 pt。外侧先留 2 pt 深色边，再画 2 pt 的 selectionRing 选中框。',thumbs],
    tileSelected:['网格选中框','描边和留白各 2.5 pt。选中框取 selectionRing，键盘焦点移开后仍保留。',photo('ytfx-picked')],
    segmentThumbType:['类型选中底色','顶部白色更亮，下沿略深。中间的「照片」为选中项。',type],
    segmentThumbTypeShadow:['类型选中投影','选中胶囊向下投影 1 pt，保持与槽底的细微层次。',type],
    segmentThumbFilter:['筛选选中底色','筛选面板在深色槽上使用圆角 6 pt 的浅色选中块。',type],
    titleBarBand:['标题栏底带','在顶部 58 pt 内从深色过渡到透明，标题下的照片逐渐显露。',head],
    typeTrack:['类型分段底槽','底槽用两档低透明度白色渐变，留出完整的胶囊轮廓。',type],
    sidebarDocked:['停靠侧栏','由左上到右下经过侧栏基色，靠内容一侧有细分隔线。',side],
    sidebarFloating:['浮出侧栏','浮出时使用不透明深色渐变，隔开照片的颜色和侧栏文字。',side],
    popupGlass:['菜单玻璃底色','斜向渐变由灰色过渡到深灰。背后的模糊为网页材质模拟。',menu],
    pagerGlass:['翻页键常态','直径 44 pt 的圆形按钮由深色底与竖向高光叠成。',pagerPreview.pair('rest')],
    pagerHover:['翻页键悬停','悬停时白色高光加强，箭头变亮并出现投影。',pagerPreview.pair('hover')],
    pagerPress:['翻页键按下','按住时提高表面亮度，按钮整体缩至原来的 92%。',pagerPreview.pair('press')],
    topScrim:['顶部遮罩','遮罩由顶部开始，在 136 pt 处完全透明，保留顶部文字的可读性。',head],
    bottomScrim:['底部遮罩','从底部向上减淡，完整范围为 196 pt。此处截取靠近底边的部分。',bottom],
    stripBackdrop:['底片衬底','由透明逐渐过渡到深灰色，接近底边时遮住背景。',strip],
    panelFill:['面板底色','深色斜向渐变叠在照片上，靠近右下方时更深、更不透明。',panel],
    secondaryShadow:['次要按钮阴影','拷贝信息等次要操作只用一层轻投影，向下偏移半点。',
      '<div class="ytfx-slab"><span class="ytfx-btn">'+icon('copy')+'拷贝信息</span></div>'],
    gridFadeBottom:['网格底部渐隐','底部 86 pt 逐渐压暗，最下方保留一段稳定的深色。',grid+'<div class="ytfx-fade"></div>'],
    gridFadeBottomShort:['网格底栏过渡','底栏使用画布实色，上缘通过 24 pt 的短渐变衔接照片。',grid+bottom],
    gridSliderKnobShadow:['网格滑块投影','调节网格大小时，12 pt 的浅色圆点以一层暗影和轨道区分。',
      '<div class="ytfx-slab">'+icon('minus')+slider+icon('plus')+'</div>'],
    welcomeIconShadow:['欢迎图标投影','图标下方的暗青色阴影向下偏移 8 pt，与欢迎页底色衔接。',first],
    buttonDrop:['轻投影','用于较小的操作按钮，向下偏移 0.5 pt，模糊范围 1.5 pt。','<div class="ytfx-slab">'+fileButton+'</div>'],
    'EmptyFolderArt.gloss':['空页按钮高光','在按钮填充之上增加一层由上至下逐渐减弱的白色高光。','<div class="ytfx-slab">'+fileButton+'</div>'],
    'EmptyFolderArt.back':['文件夹插画背板','分层插画的背板由左至右变亮。左侧为单层，右侧展示组合。',folder('back')],
    'EmptyFolderArt.paper':['文件夹插画内页','浅青纸张向内收进 5 pt，在背板与前片之间露出一条亮边。',folder('paper')],
    'EmptyFolderArt.front':['文件夹插画前片','前片从左上浅青过渡到右下深绿，顶部略向前倾。',folder('front')],
    'EmptyFolderArt.shadow':['文件夹插画投影','在分层插画前片下方加入低透明度阴影。这里单独展示原有分层图形。',folder('shadow')],
    summaryPanelTint:['多选摘要底色','多选信息面板沿对角线逐渐压暗，圆角为 18 pt。',
      '<div class="ytfx-panel ytfx-glass">'+photo()+'<div><strong>已选 3 项</strong><span>2 张照片</span><span>1 段视频</span></div></div>'],
    popupTint:['提示条底色','半透明深灰沿对角线加深，衬托短消息和操作图标。',
      '<div class="ytfx-toast ytfx-glass">'+icon('ok')+'已拷贝当前画面</div>'],
    videoBarTint:['视频控制条底色','上方稍亮，下方较深。宽度不足时进度和播放控制分行排列。',video],
    videoKnobShadow:['视频进度圆点','12 pt 圆点的细外沿与下方投影让白色圆点在浅色轨道上也可辨认。',video],
    rateMenuTint:['播放速度菜单','菜单从左上到右下逐渐加深，勾号标示当前倍速。',
      '<div class="ytfx-rate ytfx-glass"><span>播放速度</span><div>1.0×'+icon('ok')+'</div><div>1.5×</div></div>'],
    editorSurface:['编辑器底色','由上方的石墨灰过渡到侧栏基色，承载编辑器的标签和控件。',
      '<div class="ytfx-editor ytfx-glass"><strong>边框</strong><div>不透明度<span>60%</span></div>'+slider+'</div>'],
    welcomeLight:['欢迎页底光','椭圆渐变的中心在页面上方 35% 处，向边缘过渡到接近中性的深色。',first]
  }

  const keyFor = t => t.name.replace(/^Look\./,'')
  window.tokenEffectTitle = t => examples[keyFor(t)]?.[0] || ''
  window.tokenEffect = (t, stage) => {
    const key = keyFor(t)
    const entry = examples[key]
    if (!entry) return null
    const [title,description,content] = entry
    const host = document.createElement('div')
    host.className = 'ytfx'
    host.dataset.effect = key
    host.setAttribute('aria-hidden','true')
    host.innerHTML = content
    stage.replaceChildren(host)
    return {title,description}
  }
})()
