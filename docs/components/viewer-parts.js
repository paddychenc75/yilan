// 查看与浏览。图片、视图和缩放比例留在示例里，切换样式恢复初始值。
(() => {
  const group = '查看与浏览'
  Object.assign(paths, {
    vbGallery:'M5 4H19Q22 4 22 7V17Q22 20 19 20H5Q2 20 2 17V7Q2 4 5 4ZM7 16.5H17',
    vbOut:'M4 12H20', vbIn:'M4 12H20M12 4V20'
  })

  registerComponent({
    group, name:'大图翻页键', api:'NavArrow', icon:'next', source:'NavArrow', test:'VideoPagerTests',
    terms:'StagePagers 靠近出现 边缘 上一张 下一张 翻页箭头',
    desc:'在画面两侧逐张翻页。两侧各自判断能否继续，边缘留给照片本身。',
    rules:'箭头向外偏移 1 pt，圆形热区始终居中。抵达首尾后，越界方向保留位置，透明度降至 40%。',
    interaction:'点箭头或聚焦后用左右键换片。「靠近显示」在画面左右各 80 pt 内淡入，离开后等待 400 ms 再淡出。键盘聚焦时保持可见。',
    dims:'直径 44 · 箭头框 20', timing:'淡入 150 ms · 淡出 250 ms',
    code:'NavArrow(isNext: true, enabled: canAdvance) { next() }',
    examples:[null,'NavArrow(isNext: true, enabled: canAdvance,\n         mode: .peek, near: nearRight) { next() }',
      'NavArrow(isNext: false, enabled: false) { previous() }','NavArrow(isNext: true, enabled: false) { next() }'],
    input:'StagePagers 提供方向、可用性、靠近状态和显示方式。视频可随控制条一起显隐。',
    output:'触发上一张或下一张。翻页键不持有当前索引，循环规则由上层决定。',
    check:'首尾禁用方向，空白处不触发翻页，聚焦的键在靠近区外仍可见。',
    variants:['常驻','靠近显示','第一张','最后一张'],
    render(root,i,notify,compact) {
      const shots = [[2,'海崖'],[0,'灯塔'],[5,'日落']]
      let index = i===2 ? 0 : i===3 ? 2 : 1
      root.innerHTML = '<div class="vbStage"><div id="pagerPhotos" role="group" aria-label="照片翻页" class="'+(i===1?'peek':'')+'"><img alt=""></div>'+
        (compact ? '' : '<a href="#motion/Look.pagerFadeIn">查看翻页键动效 →</a>')+'</div>'
      function setup() {
        // 与设计语言页共用可见性、按键逻辑和原生 Token。子文档没有父页行内变量。
        const vars = parent.document.documentElement.style
        for (const key of vars) {
          if (key.startsWith('--pager') || key==='--edgeInset') root.style.setProperty(key,vars.getPropertyValue(key))
        }
        const stage = root.querySelector('#pagerPhotos')
        const setEnabled = parent.pagerPreview.mount(stage,step=>{
          index += step
          draw()
          notify(shots[index][1]+' · '+(index+1)+' / '+shots.length)
        })
        function draw() {
          const [n,title] = shots[index]
          stage.querySelector('img').src = window.exhibit[n].thumb
          stage.querySelector('img').alt = title
          setEnabled(index>0,index<shots.length-1)
        }
        draw()
      }
      if (parent.pagerPreview) setup()
      else {
        parent.addEventListener('DOMContentLoaded',setup,{once:true})
        return ()=>parent.removeEventListener('DOMContentLoaded',setup)
      }
    }
  })

  const gridIcon = '<svg aria-hidden="true" viewBox="0 0 24 24">'+Array.from({length:9},(_,n)=>
    '<rect x="'+(2.5+7*(n%3))+'" y="'+(2.5+7*Math.floor(n/3))+'" width="5" height="5" rx="1.1" fill="currentColor" stroke="none"/>').join('')+'</svg>'
  registerComponent({
    group, name:'视图切换', api:'ViewSwitch', icon:'vbGallery', source:'ViewSwitch', test:'ViewSwitchGeometryTests',
    terms:'图标视图 画廊视图 ViewSegmentThumb SwitchSegment YilanDivider',
    desc:'在画廊和图标视图之间切换。窄窗口只显示可切换到的另一种视图。',
    rules:'两段间隔 2 pt，选中底沿着两个图标滑动。窗口宽度低于 900 pt 时合为一个 34 × 32 pt 按钮。',
    interaction:'切换两段可对比选中底的位置。试试窄窗口的单键，再看看仅有文件夹时的禁用提示。',
    dims:'每段 33 × 29 · 圆角 8', timing:'选中底跟随切换',
    code:'ViewSwitch(mode: mode, single: width < 900,\n           galleryDisabled: noMedia, onSelect: selectView)',
    input:'当前 ViewMode、是否合为单键、是否可进入画廊。',
    output:'onSelect 接收目标视图，调用方更新当前模式。',
    check:'单键始终指向另一种视图。目录中没有照片和视频时，不能切入画廊。',
    variants:['画廊','图标','窄窗口','仅文件夹'],
    render(root,i,notify) {
      let mode = i===1 || i===3 ? 1 : 0
      const single = i===2
      const names = ['画廊视图','图标视图']
      const glyphs = [ico('vbGallery'),gridIcon]
      root.innerHTML = '<div class="'+(single?'vbSingle':'vbModes')+'" role="group" aria-label="切换视图">'+
        (single?'<button class="vbTool"></button>':'<button></button><button></button>')+'</div>'
      const buttons = root.querySelectorAll('button')
      function draw() {
        root.firstElementChild.dataset.mode = mode
        buttons.forEach((button,n)=>{
          const dest = single ? 1-mode : n
          const label = single ? '切换到'+names[dest] : names[dest]
          button.innerHTML = glyphs[dest]
          button.disabled = i===3 && dest===0
          button.title = button.disabled?'这里没有照片或视频，只能用图标视图':label
          button.setAttribute('aria-label',label)
          if (!single) button.setAttribute('aria-pressed',mode===dest)
        })
      }
      buttons.forEach((button,n)=>button.onclick=()=>{
        mode = single ? 1-mode : n
        draw()
        notify(names[mode])
      })
      draw()
    }
  })

  const zoomCode = (narrow,title) => 'ZoomControl(state: state, percentOnly: '+narrow+',\n            titleBar: '+title+', onZoom: zoom)'
  registerComponent({
    group, name:'缩放控件', api:'ZoomControl', icon:'search', source:'ZoomControl', test:'SmallImageFitTests',
    terms:'TitleZoomLabel DisabledTitleZoom ZoomStepButton ZoomPercentLabel ZoomMenuItems PhotoZoomOptions 缩放步长 放大 缩小 百分比',
    desc:'用同一个缩放状态呈现浮动胶囊、窄窗口菜单与标题栏读数。',
    rules:'完整胶囊左右各留 4 pt。窄窗口将加减键收进菜单。标题栏用放大镜和百分比，视频仅显示当前比例。',
    interaction:'点加减键，或点读数打开菜单。示例把适应窗口设为 38%，跨过这一档时会先停住。步长选择只对当前预览生效。',
    dims:'胶囊高 36 · 加减键 30 × 28', timing:'即时更新', code:zoomCode(false,false),
    examples:[null,zoomCode(true,false),zoomCode(true,true),'DisabledTitleZoom(percent: 62)','DisabledTitleZoom(percent: nil)'],
    input:'当前比例、适应比例、能否继续缩放和可用宽度。',
    output:'onZoom 发出缩放指令，应用读回新状态。禁用外观没有事件。',
    check:'适应、实际大小和两倍大小可往返切换。无可用比例时隐藏数字并保留工具栏位置。',
    variants:['完整','窄窗口','标题栏','视频','读取失败'],
    render(root,i,notify) {
      const fit = 38
      const stops = [10,15,20,25,33,fit,50,67,75,100,125,150,175,200,250,300,400,600,800,1200,1600,2400,3200]
      let value = i===3 ? 62 : fit, step = 0
      const title = i>=2, disabled = i>=3
      const button = (symbol,label) => '<button title="'+label+'" aria-label="'+label+'">'+ico(symbol)+'</button>'
      root.innerHTML = '<div class="'+(title?'vbTitleZoom':'glass vbZoom')+'">'+
        (i===0?button('vbOut','缩小'):'')+
        '<button type="button" class="vbValue"'+(disabled?' disabled':'')+'>'+(title?ico('search'):'')+(i===4?'':'<span></span>')+ico('down','sm')+'</button>'+
        (i===0?button('vbIn','放大'):'')+'</div>'
      const read = root.querySelector('.vbValue')
      const [out,plus] = root.querySelectorAll('button:not(.vbValue)')
      const label = read.querySelector('span')
      // 大小是选项行，步长隔一条线单独一行。选大小整个收起，选步长只收小列表。
      const panel = document.createElement('div')
      panel.className = 'ylList ylZoom'
      panel.popover = 'auto'
      panel.setAttribute('role','group')
      panel.setAttribute('aria-label','缩放')
      root.append(panel)
      read.popoverTargetElement = panel
      read.setAttribute('aria-haspopup','dialog')
      read.setAttribute('aria-expanded','false')
      const names = ['常用档位','10 个百分点','25 个百分点','50 个百分点'], sizes = [0,10,25,50]
      const line = (key,text,note,keys,on,off)=>'<button type="button" data-zoom="'+key+'"'+(off?' disabled':'')+' aria-pressed="'+on+'"'+(on?' aria-checked="true"':'')+'>'+
        '<span>'+text+'</span><em>'+note+'</em><kbd>'+keys+'</kbd><svg style="opacity:'+(on?1:0)+'" aria-hidden="true" viewBox="0 0 24 24"><path d="'+paths.check+'"/></svg></button>'
      function next(up) {
        const delta = up ? step : -step
        if (!step) return (up ? stops.find(n=>n>value) : [...stops].reverse().find(n=>n<value)) ?? value
        const target = Math.max(stops[0],Math.min(stops.at(-1),value+delta))
        return (value-fit)*(target-fit)<0 ? fit : target
      }
      function draw() {
        const fitting = !title && value===fit
        if (label) label.textContent = fitting ? '适应' : value+'%'
        read.classList.toggle('vbFit',fitting)
        read.setAttribute('aria-label','缩放比例'+(i===4?'':' · '+(fitting?'适应窗口':value+'%')))
        if (disabled) return
        const min = next(false)===value, max = next(true)===value
        if (out) { out.disabled = min; plus.disabled = max }
        panel.innerHTML = line(fit,'适应窗口','38%','⌘9',value===fit)+line(100,'实际大小','100%','⌘0',value===100)+line(200,'两倍大小','200%','',value===200)+'<hr>'+
          (i===0?'':line('up','放大','','⌘=',false,max)+line('down','缩小','','⌘-',false,min)+'<hr>')+
          '<div class="ylStep"><span>缩放步长</span><button type="button" class="menuKey"><span></span>'+ico('carets')+'</button></div>'
        panel.querySelectorAll('[data-zoom]').forEach(row=>row.onclick=()=>{ panel.hidePopover();read.focus({preventScroll:true});apply(row.dataset.zoom) })
        const steps = panel.querySelector('.menuKey')
        const show = ()=>{ steps.firstChild.textContent = names[sizes.indexOf(step)];steps.setAttribute('aria-label','缩放步长 · '+steps.firstChild.textContent) }
        yilanDropdown(steps,{label:'缩放步长',options:()=>names.map(text=>({text})),selected:()=>sizes.indexOf(step),choose(n){
          step = sizes[n];show()
          notify('步长 · '+names[n])
        }})
        show()
      }
      function apply(action) {
        value = action==='up' || action==='down' ? next(action==='up') : Number(action)
        draw()
        notify((value===fit?'适应窗口 · ':'')+value+'%')
      }
      panel.onbeforetoggle = e=>{ if(e.target===panel)read.setAttribute('aria-expanded',e.newState==='open') }
      panel.ontoggle = e=>{
        if (e.target!==panel || !panel.matches(':popover-open')) return
        placeList(panel,read,256,8,true)
        ;(panel.querySelector('[aria-pressed=true]')||panel.querySelector('[data-zoom]')).focus({preventScroll:true})
      }
      panel.onkeydown = e=>{
        const rows = [...panel.querySelectorAll('[data-zoom]:enabled,.ylStep .menuKey')]
        const at = rows.indexOf(e.target), dest = {ArrowUp:at-1,ArrowDown:at+1,Home:0,End:rows.length-1}[e.key]
        if (at<0 || dest==null || (e.target.closest('.ylStep') && e.key==='ArrowDown')) return
        e.preventDefault()
        rows[dest]?.focus({preventScroll:true})
      }
      if (!disabled) watchList(panel,()=>panel.hidePopover())
      if (out) { out.onclick = ()=>apply('down'); plus.onclick = ()=>apply('up') }
      draw()
    }
  })

  const browseGlyph = sorting => '<svg aria-hidden="true" viewBox="0 0 18 18"><path stroke-width="1.35" d="'+
    (sorting?'M2 4H10M2 9H8M2 14H6M13.5 3V15M10.5 12L13.5 15L16.5 12':'M1.5 4H16.5M4 9H14M7 14H11')+'"/></svg>'
  const tool = 'ViewingButton(symbol: "filter", help: "筛选", width: 36,\n              active: filtering) { toggleFilter() }'
  registerComponent({
    group, name:'浏览工具按钮', api:'ViewingButton', icon:'filter', source:'ViewingToolbar', test:'TopBarLayoutTests',
    terms:'ToolGroup ToolButton ToolButtonLabel ViewingGlass ViewingBrowseTools BrowseGlyph ToolPressStyle YilanItemStyle 筛选 排序 信息 更多',
    desc:'同一组浏览工具可以显示图标、图文和独立按钮。悬停时比较信息键在玻璃组与普通标题栏里的轮廓。',
    rules:'玻璃组中的纯图标使用直径 28 pt 的反馈圆，筛选和排序的槽宽 36 pt，信息和更多为 34 pt。普通标题栏 ToolButton 用 34 × 32 pt 圆角矩形。',
    interaction:'点击模拟面板展开时的按钮反馈，再点收起。图文按钮的箭头随之转动。详情页中的信息和更多共用一颗玻璃。',
    dims:'图标框 18 · 圆形反馈 28', timing:'箭头转动 160 ms', code:tool,
    examples:[null,'ViewingButton(symbol: "filter", title: "筛选", width: 84,\n              menu: true, expanded: expanded) { toggleFilter() }',
      'ViewingButton(symbol: "filter", help: "筛选", width: 36,\n              glassWidth: 40) { toggleFilter() }',
      'Button(action: onInfo) { ToolButtonLabel(symbol: "info.circle").glyph }\n    .buttonStyle(YilanItemStyle(selected: infoSelected, circular: true))',
      'ToolButton(symbol: "info.circle", help: "信息",\n           selected: showInfo) { showInfo.toggle() }',
      'ViewingButton(symbol: "filter", help: "筛选", width: 36,\n              enabled: false) { toggleFilter() }'],
    input:'符号、文字、帮助提示、可用状态、展开状态与槽宽。',
    output:'触发一次 action。菜单和信息面板的显示状态由调用方持有。',
    check:'加宽槽位不能把悬停底拉成椭圆。纯图标保留帮助提示。禁用时不响应。',
    variants:['纯图标','图文菜单','独立按钮','信息与更多','普通标题栏','禁用'],
    render(root,i,notify) {
      const wide = i===1, alone = i===2, compact = i===3
      const labels = compact ? ['信息','更多'] : alone ? ['筛选'] : ['筛选','排序']
      const controls = labels.map((name,n)=>
        '<button aria-label="'+name+'" title="'+name+'"'+(i===5?' disabled':'')+'>'+
        (compact?ico(n?'more':'info'):browseGlyph(n))+(wide?name+ico('down','sm'):'')+'</button>')
      const style = wide ? 'vbWide' : alone ? 'vbAlone' : compact ? 'vbUtility' : ''
      root.innerHTML = i===4 ? '<button class="vbTool" aria-label="信息" title="信息">'+ico('info')+'</button>'
        : '<div class="glass vbTools '+style+'">'+controls.join(compact?'':'<i aria-hidden="true"></i>')+'</div>'
      const buttons = root.querySelectorAll('button')
      buttons.forEach(button=>{
        button.setAttribute('aria-pressed','false')
        button.onclick = ()=>{
          const on = button.getAttribute('aria-pressed')!=='true'
          buttons.forEach(b=>b.setAttribute('aria-pressed',on && b===button))
          notify(button.title+(on?'已展开':'已收起'))
        }
      })
    }
  })

  registerComponent({
    group, name:'文件夹封面', api:'FolderTileArt', icon:'folder', source:'FolderTileArt', test:'GridFoldersTests',
    terms:'GridFolderCellView EmptyFolderArt StackedPhotosIcon VacantFolder 素面 空文件夹 插画 叠册',
    desc:'图标视图中的文件夹叠册、空文件夹插画和应用图标缺失时的替代图。',
    rules:'尚未取得封面时，灰绿封皮上显示低饱和文件夹。取得封面后换成暖灰相纸。空态插画和替代图标各自独立。',
    interaction:'点击叠册对比有无封面的效果。素面只表示没有可显示的封面，文件夹仍可能有内容。两种装饰图标不接收点击。',
    dims:'叠册 3∶2 · 空态 66 × 47', timing:'固定外框',
    code:'let paper = FolderTileArt.image(width: 144, scale: displayScale)',
    examples:[null,'let layers = FolderTileArt.Stack(in: bounds)','EmptyFolderArt(padded: false)','StackedPhotosIcon()'],
    input:'格子尺寸、屏幕倍率与可用的封面缩略图。',
    output:'提供纸层几何和素面封皮。选择与打开目录由格子处理。',
    check:'切换封面前后图形边界保持一致。没有封面时保留三层轮廓。装饰图不重复参与读屏。',
    variants:['素面封皮','照片封面','空文件夹','图标替代'],
    render(root,i,notify) {
      if (i===2) {
        root.innerHTML = '<span class="ytfx-art" aria-hidden="true"><i class="ytfx-back"></i><i class="ytfx-paper"></i><i class="ytfx-front"></i></span>'
        return
      }
      if (i===3) {
        root.innerHTML = '<span class="vbStack" aria-hidden="true"><i></i><i></i><i>'+ico('photo')+'</i></span>'
        return
      }
      let cover = i===1
      root.innerHTML = '<button class="ytfx-album vbCover" aria-label="显示照片封面"><span class="ytfx-stack">'+
        '<span class="ytfx-layer ytfx-back"></span><span class="ytfx-layer ytfx-middle"></span>'+
        '<span class="ytfx-layer ytfx-mat"><img class="vbBlank" alt="" src="../app/Yilan/Assets.xcassets/VacantFolder.imageset/VacantFolder.svg">'+
        '<img class="ytfx-photo" alt="" src="'+window.exhibit[5].thumb+'"></span></span></button>'
      const button = root.firstElementChild
      function draw() {
        button.classList.toggle('ytfx-mounted',cover)
        button.classList.toggle('ytfx-cloth',!cover)
        button.setAttribute('aria-pressed',cover)
        button.querySelector('.vbBlank').hidden = cover
        button.querySelector('.ytfx-photo').hidden = !cover
      }
      button.onclick = ()=>{
        cover = !cover
        draw()
        notify(cover?'照片封面':'素面封皮')
      }
      draw()
    }
  })
})()
