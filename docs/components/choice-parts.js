// 对应 PresentationChoice、PresentationChoices。选项只保存在本次预览内，不启用音频设备。
(() => {
  Object.assign(paths, {
    pcOrder:'M3 5l1-1v5m-1 0h2M3 14q3-2 2 1l-2 3h3M10 6h11M10 12h11M10 18h11',
    pcShuffle:'M3 6h2c6 0 8 12 14 12h2m-3-3 3 3-3 3M3 18h2c2 0 3-1 5-3m4-6c2-2 3-3 5-3h2m-3-3 3 3-3 3',
    pcRepeat:'M3 11V9q0-3 3-3h13l-3-3m3 3-3 3m5 4v2q0 3-3 3H5l3-3m-3 3 3 3',
    pcTimer:'M12 4a9 9 0 1 1-6.4 2.6M12 2v3m0 8L8 8m10-2 2-2',
    pcWave:'M3 10v4m4.5-8v12M12 2v20m4.5-15v10M21 9v6',
    pcCamera:'M2 8q0-2 2-2h4l2-3h4l2 3h4q2 0 2 2v10q0 2-2 2H4q-2 0-2-2ZM16 13a4 4 0 1 1-8 0 4 4 0 1 1 8 0',
    pcProjector:'M2 7q0-2 2-2h16q2 0 2 2v9q0 2-2 2H4q-2 0-2-2ZM5 18v2m14-2v2M5 10h4m-4 3h4m10-1.5a3 3 0 1 1-6 0 3 3 0 1 1 6 0'
  })
  // 与 ViewingEffect.menuOrder 同序。跟随特效时根据当前效果取曲名，手选后不再联动。
  const scores = [
    ['窗边','轻钢琴与纸面轻触'], ['海平线','钢琴、竖琴与空间回响'], ['小路','木吉他与相纸声'],
    ['周末散步','电钢琴与机械过片'], ['最后一排','旧钢琴与片门声']
  ]
  const titles = {effect:'放映效果', order:'播放顺序', interval:'每张停留', score:'照片配声'}
  const options = {
    effect:effectNames, order:['顺序播放','顺序循环','随机播放','随机循环'],
    interval:['2 秒','3 秒','5 秒','10 秒'], score:['跟随特效',...scores.map(row=>row[0])]
  }
  const groups = [['order'],['effect','score'],['interval'],['effect','score'],
    ['effect','order','interval','score'],['effect','order','interval']]
  const examples = groups.map((kinds,i) => kinds.map(kind => {
    const flags = i===4 ? ', compact: true, above: true, narrow: true' : i===3 ? '' : ', above: true'
    return 'PresentationChoice(model: model, kind: .'+kind+flags+', menu: menu)' +
      (kind==='interval' ? '\n    .disabled(model.slideshow?.hasPhotos == false)' : '')
  }).join('\n'))

  // 总览的内嵌页可能长于外层窗口。按钮附近优先整行展示，极短窗口才允许选项滚动。
  function position(menu, button, above) {
    const anchor = button.getBoundingClientRect()
    const frame = window.frameElement?.getBoundingClientRect()
    const top = frame ? Math.max(0,(parent.document.querySelector('header')?.getBoundingClientRect().bottom || 0)-frame.top) : 0
    const bottom = frame ? Math.min(innerHeight,parent.innerHeight-frame.top) : innerHeight
    const scale = menu.getBoundingClientRect().width/menu.offsetWidth
    const up = anchor.top-top-12, down = bottom-anchor.bottom-12
    const height = menu.offsetHeight*scale
    const useTop = above ? up>=height || up>down : down<height && up>down
    const rows = menu.lastElementChild
    const room = (useTop?up:down)/scale - (menu.offsetHeight-rows.offsetHeight)
    const stride = rows.firstElementChild.offsetHeight+2
    rows.style.maxHeight = Math.max(1,Math.floor((room+2)/stride))*stride-2+'px'
    const left = anchor.left+(anchor.width-menu.offsetWidth*scale)/2
    const y = useTop ? anchor.top-8-menu.offsetHeight*scale : anchor.bottom+8
    menu.style.left = Math.max(4,Math.min(innerWidth-menu.offsetWidth*scale-4,left))/scale+'px'
    menu.style.top = Math.max(top+4,y)/scale+'px'
    menu.style.setProperty('--pc-offset',useTop?'3px':'-3px')
  }

  registerComponent({
    group:'放映', name:'放映选单', api:'PresentationChoice', icon:'showOptions',
    source:'SlideshowOptionsView', test:'SlideshowBarTests',
    terms:'PresentationChoices PresentationMenu PresentationMenuCursor SlideshowOptionsView SlideshowBar 播放顺序 随机循环 放映效果 间隔 每张停留 照片配声 配乐 跟随特效',
    desc:'放映前设置效果和配声，放映中可切换效果、顺序、照片停留时间和配声。网页只演示选择，不播放声音。',
    dims:'入口 32 / 36 · 行高 34 / 48', timing:'淡入 120 ms',
    rules:'选项面板里入口高 32 pt，放映条里高 36 pt。单行选项高 34 pt，带说明的配声高 48 pt，行距 2 pt。纯视频队列隐藏配声并禁用停留时间。',
    interaction:'用 ↑ ↓ 或 Home、End 移动，回车或空格提交，Esc 或 Tab 取消。切到「照片配声」试试跟随特效，再手选曲目后换效果。',
    code:examples[0], examples,
    input:'传入 BrowserModel、选项类型和同一工具条共用的 PresentationMenu。above 决定展开方向，compact 和 narrow 控制按钮密度。',
    output:'放映前的效果写入草稿。放映中打开选单会暂缓计时，确认后应用选择，收起时解除菜单暂停。手动配声优先于自动匹配。',
    check:'同一时刻只展开一个选单。悬停只改变高亮，取消保持原勾选。重选当前项不重启试听或计时，切换效果不跳片。',
    variants:['播放顺序','放映效果','每张停留','照片配声','紧凑栏','纯视频'],
    render(root, i, notify) {
      const above = i!==3, compact = i===4
      const selected = {order:0, effect:1, interval:1, score:0}
      const symbol = kind => ({
        effect:['photo','split','frame','pcCamera',above?'pcProjector':'movieExport'],
        order:['pcOrder','pcRepeat','pcShuffle','pcShuffle'], interval:['pcTimer'], score:['pcWave']
      })[kind][kind==='interval'||kind==='score'?0:selected[kind]]
      const score = () => scores[selected.score ? selected.score-1 : selected.effect][0]
      const value = kind => kind==='score' ? (!above && !selected.score?'跟随特效 · ':'')+score() : options[kind][selected[kind]]
      const bar = document.createElement('div')
      bar.className = 'pcBar'+(above?' pcPlayback':'')+(compact?' pcCompact':'')
      root.append(bar)
      const labels = []
      let closeCurrent
      for(const kind of groups[i]) {
        const name = titles[kind]
        const button = document.createElement('button')
        const menu = document.createElement('div')
        bar.append(button,menu)
        button.className = 'pcTrigger'
        button.dataset.kind = kind
        button.disabled = i===5 && kind==='interval'
        button.setAttribute('aria-haspopup','menu')
        button.setAttribute('aria-expanded','false')
        button.popoverTargetElement = menu
        menu.popover = 'auto'
        menu.className = 'pcList'+(kind==='score'?' pcScores':'')
        menu.tabIndex = -1
        menu.setAttribute('role','menu')
        menu.setAttribute('aria-label',name)
        labels.push(()=>{
          button.title = name+' · '+value(kind)
          button.setAttribute('aria-label',button.title)
          button.innerHTML = ico(symbol(kind)) + (compact?'':'<span>'+value(kind)+'</span>'+ico('down','sm'))
        })
        function close(focus=true) {
          if(menu.matches(':popover-open')) menu.hidePopover()
          if(focus) button.focus({preventScroll:true})
        }
        button.onkeydown = e=>{
          if(e.key==='ArrowDown'||e.key==='ArrowUp') {
            e.preventDefault()
            if(!menu.matches(':popover-open'))button.click()
          }
        }
        menu.onbeforetoggle = e=>{
          const open = e.newState==='open'
          button.setAttribute('aria-expanded',open)
          if(!open){
            if(closeCurrent===close)closeCurrent=null
            return
          }
          closeCurrent=close
          menu.style.visibility='hidden'
          menu.innerHTML='<strong>'+name+'</strong><div class="pcRows">'+options[kind].map((text,n)=>{
            const note = kind==='score' ? '<small>'+(n?scores[n-1][1]:scores[selected.effect][0])+'</small>' : ''
            return '<button role="menuitemradio" tabindex="-1" id="pc-'+kind+'-'+n+'" aria-checked="'+(n===selected[kind])+'">'+
              '<span>'+text+note+'</span>'+ico('check')+'</button>'
          }).join('')+'</div>'
        }
        menu.ontoggle = ()=>{
          if(!menu.matches(':popover-open'))return
          position(menu,button,above)
          const rows = [...menu.querySelectorAll('button')]
          let pointer = null, keyboard = null
          const current = ()=>pointer ?? keyboard ?? selected[kind]
          function highlight(reveal=false) {
            const active = rows[current()]
            rows.forEach(row=>row.classList.toggle('pcActive',row===active))
            menu.classList.toggle('pcKeyboard',pointer===null && keyboard!==null)
            menu.setAttribute('aria-activedescendant',active.id)
            if(reveal) {
              const list = active.parentElement, top = active.offsetTop
              if(top<list.scrollTop)list.scrollTop=top
              else if(top+active.offsetHeight>list.scrollTop+list.clientHeight)list.scrollTop=top+active.offsetHeight-list.clientHeight
            }
          }
          function choose(n) {
            close()
            if(n===selected[kind])return
            selected[kind]=n
            labels.forEach(update=>update())
            notify(name+' · '+value(kind))
          }
          rows.forEach((row,n)=>{
            row.onpointerenter=()=>{pointer=n;highlight()}
            row.onpointerleave=()=>{if(pointer===n){pointer=null;highlight()}}
            row.onclick=()=>choose(n)
          })
          menu.onkeydown=e=>{
            if(e.key==='Tab'){close();return}
            const next = {ArrowUp:current()-1, ArrowDown:current()+1, Home:0, End:rows.length-1}[e.key]
            if(next!=null) {
              pointer=null
              keyboard=Math.max(0,Math.min(rows.length-1,next))
              highlight(true)
            } else if(e.key==='Enter'||e.key===' ')choose(current())
            else if(e.key==='Escape')close()
            else return
            e.preventDefault()
            e.stopPropagation()
          }
          highlight(true)
          menu.style.visibility='visible'
          menu.focus({preventScroll:true})
        }
      }
      labels.forEach(update=>update())
      const dismiss = ()=>closeCurrent?.(false)
      const onScroll = e=>{if(!e.target.closest?.('.pcRows'))dismiss()}
      const controller = new AbortController()
      const opts = {capture:true,signal:controller.signal}
      window.addEventListener('resize',dismiss,opts)
      document.addEventListener('scroll',onScroll,opts)
      if(window.frameElement) {
        parent.addEventListener('scroll',dismiss,opts)
        parent.addEventListener('pointerdown',dismiss,opts)
      }
      return ()=>{controller.abort();dismiss()}
    }
  })
})()
