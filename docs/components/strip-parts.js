// 底片滚动与当前项分开保存。移动视口不选图，找回时仍按原生槽位居中。
;(() => {
  paths.stripLocator = 'M2 5H8V15H2ZM10 4H18V16H10ZM20 5H22V15H20M3 19V20M7 19V20M11 18V21M15 19V20M19 19V20'
  const example = mode => 'StripLocator(viewport: viewport, metrics: .'+mode+', count: items.count,\n'+
    '             currentIndex: currentIndex,\n'+
    '             jump: { scrollTo(x: $0, animated: false) },\n'+
    '             home: { recentre(target) })'
  registerComponent({
    group:'底片与定位',name:'底片定位',api:'StripLocator',icon:'stripLocator',
    source:'ThumbnailDock',test:'InfoRowLayoutTests',
    terms:'缩略图栏 底片找回 回到第 62 张 返回当前张 浏览底片 进度刻度 ThumbnailStrip StripMetrics StripViewport FilmstripBounds',
    desc:'沿底片栏浏览远处的照片。当前照片滚出视野时，点边上的「回到第 62 张」即可找回。',
    rules:'找回按钮与缩略图共用中心线，箭头指向当前照片所在的一侧。所有底片都放得下时，隐藏刻度和找回按钮。',
    interaction:'滚动底片或拖动下方刻度可移动视野，点缩略图才换片。刻度获焦时，按左右方向键移动一格，按回车找回当前照片。',
    dims:'找回键高 29 · 定位区高 13',timing:'滚轮每格移动两张',
    code:example('regular'),examples:[null,null,example('short'),example('presentation')],
    input:'传入可见范围、底片尺寸、总数及当前索引。示例固定从 124 张中的第 62 张开始，短列表只有三张。',
    output:'拖动和方向键把横向位置交给 jump。点击找回或按回车调用 home，保留当前索引。',
    check:'常规、矮窗、放映的中心线距底片栏顶部分别为 34、31、33.5 pt。找回不触发换片或拖出文件。',
    variants:['向左找回','向右找回','矮窗','放映','短列表'],
    render(root,variant,notify,compact) {
      const count = variant===4 ? 3 : 124
      const mode = compact || variant===3 ? 'show' : variant===2 ? 'short' : 'regular'
      const pictures = window.exhibit
      let current = count===3 ? 1 : 61
      let dragging = null, pointing = false, initial = true
      root.innerHTML = '<div class="ylFilm" data-mode="'+mode+'">'+
        '<div class="ylFilmAxis"><button class="ylFilmHome" hidden></button>'+
        '<div class="ylFilmStrip" role="group" aria-label="照片底片" tabindex="-1"></div></div>'+
        '<div class="ylFilmScale" role="slider" tabindex="0" aria-label="浏览底片" aria-valuemin="0" aria-valuemax="100" hidden>'+
        '<i></i><b></b><span hidden></span></div></div>'
      const strip = root.querySelector('.ylFilmStrip')
      const home = root.querySelector('.ylFilmHome')
      const scale = root.querySelector('.ylFilmScale')
      const ticks = scale.querySelector('i'), mark = scale.querySelector('b'), hint = scale.querySelector('span')
      const cells = Array.from({length:count},(_,i)=>{
        const button = document.createElement('button')
        const image = document.createElement('img')
        image.alt = ''
        image.draggable = false
        image.loading = 'lazy'
        image.src = pictures[i%pictures.length].thumb
        button.setAttribute('aria-label','第 '+(i+1)+' 张')
        button.setAttribute('aria-pressed',i===current)
        button.tabIndex = -1
        button.append(image)
        button.onclick = ()=>{
          cells[current].setAttribute('aria-pressed',false)
          cells[current].tabIndex = -1
          current = i
          button.setAttribute('aria-pressed',true)
          recentre()
          notify('当前第 '+(i+1)+' 张，共 '+count+' 张')
        }
        strip.append(button)
        return button
      })

      function center() {
        const cell = cells[current]
        return cell.offsetLeft + cell.offsetWidth / 2
      }
      function refresh() {
        const width = strip.clientWidth, left = strip.scrollLeft, max = strip.scrollWidth - width
        const leading = center() < left
        const outside = leading || center() > left + width
        scale.hidden = max <= 1
        home.hidden = scale.hidden || pointing || !outside
        if (!home.hidden && (home.dataset.side!==(leading?'left':'right') || home.dataset.index!==String(current))) {
          home.dataset.side = leading ? 'left' : 'right'
          home.dataset.index = current
          home.innerHTML = (leading ? ico('chev') : '')+'回到第 '+(current+1)+' 张'+(leading ? '' : ico('chev'))
        }
        strip.style.setProperty('--fadeStart',Math.min(40,Math.max(0,left))+'px')
        strip.style.setProperty('--fadeEnd',Math.min(40,Math.max(0,max-left))+'px')
        cells[current].tabIndex = outside ? -1 : 0
        if (scale.hidden) return
        const first = 100*left/strip.scrollWidth
        const last = 100*(left+width)/strip.scrollWidth
        scale.setAttribute('aria-valuenow',Math.round(100*left/max))
        scale.setAttribute('aria-valuetext','浏览到第 '+Math.round((first+last)*count/200)+' 张，当前第 '+(current+1)+' 张')
        ticks.style.setProperty('--first',first+'%')
        ticks.style.setProperty('--last',last+'%')
        mark.style.left = 100*current/(count-1)+'%'
      }
      function scroll(x) {
        strip.scrollLeft = x
        refresh()
      }
      function recentre() {
        scroll(center()-strip.clientWidth/2)
      }
      const pitch = ()=>mode==='show' ? 74 : mode==='short' ? 75 : 89
      const resize = new ResizeObserver(()=>{
        if (!strip.clientWidth) return
        if (initial && count>3) scroll(center()-strip.clientWidth/2+(variant===1?-1:1)*strip.clientWidth)
        else recentre()
        initial = false
      })
      resize.observe(strip)
      strip.onscroll = refresh
      strip.onwheel = e=>{
        if (scale.hidden || e.ctrlKey || Math.abs(e.deltaY)<=Math.abs(e.deltaX)) return
        e.preventDefault()
        scroll(strip.scrollLeft+(e.deltaMode===0 ? e.deltaY : 2*pitch()*Math.sign(e.deltaY)))
      }
      function find() {
        recentre()
        notify('已回到第 '+(current+1)+' 张')
      }
      home.onclick = ()=>{
        find()
        cells[current].focus({preventScroll:true})
      }
      function point(e) {
        const rect = scale.getBoundingClientRect()
        const f = Math.max(0,Math.min(1,(e.clientX-rect.left)/rect.width))
        pointing = true
        hint.textContent = 1+Math.round(f*(count-1))+' / '+count
        hint.style.left = 'clamp(24px,'+100*f+'%,100% - 24px)'
        hint.hidden = false
        if (dragging===e.pointerId) scroll(f*strip.scrollWidth-strip.clientWidth/2)
        else refresh()
      }
      function leave() {
        if (dragging!==null) return
        pointing = false
        hint.hidden = true
        refresh()
      }
      scale.onpointerdown = e=>{
        if (!e.isPrimary || e.button!==0) return
        scale.focus({preventScroll:true})
        dragging = e.pointerId
        scale.setPointerCapture(e.pointerId)
        point(e)
      }
      scale.onpointermove = point
      scale.onpointerleave = leave
      scale.onlostpointercapture = ()=>{ dragging = null; leave() }
      scale.onkeydown = e=>{
        if (!['ArrowLeft','ArrowRight','Enter'].includes(e.key)) return
        e.preventDefault()
        leave()
        if (e.key==='Enter') find()
        else scroll(strip.scrollLeft+(e.key==='ArrowRight'?1:-1)*pitch())
      }
      return ()=>resize.disconnect()
    }
  })
})()
