// 播放控件只操作样例值。拖动、静音、拷贝和导出都不访问本机媒体。
;(() => {
  const group = '视频与放映'
  const bar = { group, source:'VideoControlBar', test:'VideoControlBarTests' }
  const frame = 'M5.8 4.6H18.2Q21.4 4.6 21.4 7.8V16.2Q21.4 19.4 18.2 19.4H5.8Q2.6 19.4 2.6 16.2V7.8Q2.6 4.6 5.8 4.6Z'
  Object.assign(paths,{
    pbTrack:'M2 12H8M16 12H22M16 12A4 4 0 1 1 8 12A4 4 0 1 1 16 12',
    pbSpeaker:'M2 9H6L11 4V20L6 15H2ZM15 8Q18 12 15 16M18 5Q24 12 18 19',
    pbMuted:'M2 9H6L11 4V20L6 15H2ZM16 9L22 15M22 9L16 15',
    pbSpeed:'M3 17A10 10 0 1 1 21 17ZM12 13L17 7M7 10H7.1M11 7H11.1M17 12H17.1',
    pbFill:frame+'M13.6 8.6H17V12M10.4 15.4H7V12',
    pbUnfill:frame+'M17.2 11.6H13.8V8.2M6.8 12.4H10.2V15.8',
    pbCopy:'M7 7V4Q7 2 9 2H16L21 7V15Q21 17 19 17H17M16 2V7H21M5 7H12L17 12V20Q17 22 15 22H5Q3 22 3 20V9Q3 7 5 7M12 7V12H17Z',
    pbFilm:'M2 4H22V20H2ZM2 8H22M2 16H22M7 4V8M12 4V8M17 4V8M7 16V20M12 16V20M17 16V20',
    pbExport:'M7 9H5Q3 9 3 11V20Q3 22 5 22H19Q21 22 21 20V11Q21 9 19 9H17M12 15V2M7.5 6.5L12 2L16.5 6.5',
    pbPrev:'M16 3L7 12L16 21', pbNext:'M8 3L17 12L8 21'
  })
  const clock = seconds => Math.floor(seconds/60)+':'+String(seconds%60).padStart(2,'0')
  const control = (symbol,name,caption='') =>
    '<button type="button"'+(caption?' class="pbTitled"':'')+' aria-label="'+name+'" title="'+name+'">'+ico(symbol)+caption+'</button>'
  const rail = (name,max,value) => '<div class="pbRail"><input aria-label="'+name+'" type="range" min="0" max="'+max+'" value="'+value+'"><i></i><b></b></div>'
  function bindRail(root,step,apply) {
    const input = root.querySelector('input')
    input.oninput = () => {
      const n = input.valueAsNumber
      input.parentElement.style.setProperty('--level',100*n/input.max+'%')
      input.setAttribute('aria-valuetext',apply(n))
    }
    input.onkeydown = e => {
      const sign = {ArrowUp:1,ArrowRight:1,ArrowLeft:-1,ArrowDown:-1}[e.key]
      if (!sign) return
      e.preventDefault()
      input.value = input.valueAsNumber + step*sign
      input.oninput()
    }
    return input
  }

  registerComponent({
    ...bar, name:'视频进度条', api:'ScrubTrack', icon:'pbTrack',
    terms:'时间气泡 ScrubTooltip ScrubTooltipItem 拖动 缓冲 播放进度 视频控制条 VideoControlBar',
    desc:'在视频或放映控制条中定位画面。悬停只查看时间，点按或拖动才改变进度。',
    dims:'轨道高 4 · 圆点 12 · 热区高 28', timing:'气泡上移 23 pt',
    rules:'浅色表示已缓冲区域，强调色表示已播放区域。时间气泡绘制在玻璃外，中心对准指针，拖动时跟随圆点。',
    interaction:'指向轨道预览时间，拖动定位。聚焦后用方向键每次调 5 秒。示例演示时间变化，不实际播放视频。',
    code:'ScrubTrack(video: video, onHold: onHold)\n// 外层根据 ScrubTooltipKey 在控制条上方显示 ScrubTooltip。',
    input:'VideoPlayerController 提供总时长、已播放与已缓冲时间。onHold 管理控制条显隐。',
    output:'开始拖动时保持控制条可见，松开后结束定位并释放保持状态。悬停不提交位置。',
    check:'首尾不越界，静止悬停不改变已播放读数。逐帧提示与鼠标提示同一时间只显示一个。',
    variants:['已缓冲','时间气泡','起点','终点'],
    render(root,i,notify,compact) {
      const total=94
      root.innerHTML='<div class="pbBar pbSeek"><output></output>'+rail('播放进度',total,[34,63,0,total][i])+
        '<span>'+clock(total)+'</span></div>'
      const track=root.querySelector('.pbRail')
      track.style.setProperty('--buffer',i===3?'100%':'81%')
      const tip=document.createElement('span')
      tip.className='pbTooltip'
      tip.setAttribute('aria-hidden','true')
      track.append(tip)
      const show=n=>{
        tip.textContent=clock(n)
        tip.style.left=100*n/total+'%'
      }
      const input=bindRail(root,5,n=>{
        root.querySelector('output').value=clock(n)
        show(n)
        return clock(n)+' / '+clock(total)
      })
      input.oninput()
      if(i===1) track.classList.add('pbReadout')
      input.onpointermove=e=>{
        if(e.buttons) return
        const rect=track.getBoundingClientRect()
        show(Math.round(total*Math.max(0,Math.min(1,(e.clientX-rect.left)/rect.width))))
      }
      input.onpointerleave=()=>{track.classList.remove('pbReadout');show(input.valueAsNumber)}
      input.onchange=()=>notify('已定位到 '+clock(input.valueAsNumber))
    }
  })

  registerComponent({
    ...bar, name:'音量滑杆', api:'VolumeSlider', icon:'pbSpeaker',
    terms:'视频音量 静音 取消静音 音量条 喇叭 扬声器',
    desc:'音量滑杆与静音键相邻。视频控制条空间不足时保留喇叭，收起滑杆。',
    dims:'64 × 20 · 轨道高 4 · 圆点 10', timing:'方向键调 10%',
    rules:'静音时圆点归零，取消静音后回到之前的音量。手动把音量调到零与静音是两种状态。',
    interaction:'点击喇叭切换静音。拖到大于零的值会取消静音。网页只改变示例读数，不改系统音量。',
    code:'VolumeSlider(video: video, onHold: onHold)',
    input:'播放器的音量值、静音状态与 onHold 回调。',output:'更新播放器的 volume，范围为 0 到 1。拖动期间保持控制条可见。',
    check:'最小和最大位置的圆点都不超出轨道。静音期间不丢失原音量，窄栏仍能切换静音。',
    variants:['常规','静音','零音量','最大音量','窄栏'],
    render(root,i,notify) {
      let muted=i===1, level=[70,70,0,100,70][i]
      root.innerHTML='<div class="pbBar pbVolume">'+control('pbSpeaker','静音')+rail('音量',100,level)+'<output></output></div>'
      const button=root.querySelector('button'), output=root.querySelector('output')
      const display=()=>{
        button.innerHTML=ico(muted||!level?'pbMuted':'pbSpeaker')
        button.title=muted?'取消静音':'静音'
        button.setAttribute('aria-label',button.title)
        output.value=muted?'静音':level+'%'
        return (muted?0:level)+'%'
      }
      const input=bindRail(root,10,n=>{
        level=n
        if(n>0) muted=false
        return display()
      })
      input.parentElement.hidden=i===4
      const sync=()=>{
        input.value=muted?0:level
        input.parentElement.style.setProperty('--level',input.value+'%')
        input.setAttribute('aria-valuetext',display())
      }
      button.onclick=()=>{muted=!muted;sync();notify(muted?'已静音':'已取消静音 · '+level+'%')}
      input.onchange=()=>notify('音量 · '+output.value)
      sync()
    }
  })

  registerComponent({
    group, name:'倍速菜单', api:'SpeedMenu', source:'SpeedMenu', test:'VideoSpeedTests', icon:'pbSpeed',
    terms:'播放速度 变速 速率 倍速按钮 SpeedButtonLabel SpeedMenuRow 1× 2×',
    desc:'点开视频条上的倍速键，选择播放速度。当前速度有勾选标记，非原速时按钮保持高亮。',
    dims:'宽 128 · 外圆角 14 · 行高 26', timing:'五档单选',
    rules:'标题不可点。菜单内距 5 pt，选项圆角 9 pt。勾选槽固定宽 14 pt，五档数字沿同一列对齐。',
    interaction:'点倍速键展开，方向键切换焦点，回车提交，Esc 取消。网页只模拟速度选择。',
    code:'SpeedMenu(current: video.speed) { speed in\n    video.setSpeed(speed)\n}',
    input:'当前速度 current 与 onChoose 回调。',output:'提交后返回 Float 倍速，由调用方应用速度并关闭菜单。',
    check:'保持原有暂停或播放状态。悬停不改倍速，取消不改勾选，回到 1× 后不再高亮。',
    variants:['原速','半速','1.25 倍','1.5 倍','2 倍'],
    render(root,i,notify) {
      const speeds=[0.5,1,1.25,1.5,2]
      let selected=[1,0,2,3,4][i]
      root.innerHTML='<div class="pbBar pbSpeed"><button aria-label="播放速度" aria-haspopup="menu" aria-expanded="false"></button>'+
        '<div popover="auto" class="pbSpeedList" role="menu" aria-label="播放速度"><strong>播放速度</strong>'+
        speeds.map(n=>'<button role="menuitemradio" tabindex="-1">'+ico('check')+n+'×</button>').join('')+'</div></div>'
      const button=root.querySelector('button'), menu=root.querySelector('.pbSpeedList'), choices=[...menu.querySelectorAll('button')]
      const update=()=>{
        button.textContent=speeds[selected]+'×'
        button.setAttribute('aria-label','播放速度 · '+button.textContent)
        button.classList.toggle('pbOn',selected!==1)
        choices.forEach((b,n)=>b.setAttribute('aria-checked',n===selected))
      }
      function position() {
        const rect=button.getBoundingClientRect()
        const scale=menu.getBoundingClientRect().width/menu.offsetWidth
        const w=128*scale, h=menu.offsetHeight*scale
        // 总览比外层可视区高。靠近窗口顶端时让菜单向下展开。
        const top=Math.max(0,-(window.frameElement?.getBoundingClientRect().top||0))
        menu.style.left=Math.max(4,Math.min(innerWidth-w-4,rect.left+(rect.width-w)/2))/scale+'px'
        const y=rect.top-top>h+10?rect.top-h-8:rect.bottom+8
        menu.style.top=Math.min(innerHeight-h-4,y)/scale+'px'
        menu.style.visibility='visible'
      }
      button.popoverTargetElement=menu
      menu.onbeforetoggle=()=>{menu.style.visibility='hidden'}
      menu.ontoggle=()=>{
        const open=menu.matches(':popover-open')
        button.setAttribute('aria-expanded',open)
        if(open){position();choices[selected].focus({preventScroll:true})}
      }
      choices.forEach((choice,n)=>choice.onclick=()=>{
        selected=n
        update()
        menu.hidePopover()
        button.focus({preventScroll:true})
        notify('播放速度 · '+button.textContent)
      })
      menu.onkeydown=e=>{
        const at=choices.indexOf(document.activeElement)
        const count=choices.length
        const next={ArrowDown:(at+1)%count,ArrowUp:(at+count-1)%count,Home:0,End:count-1}[e.key]
        if(next!=null){e.preventDefault();choices[next].focus({preventScroll:true})}
        if(e.key==='Tab') menu.hidePopover()
      }
      const reposition=()=>{if(menu.matches(':popover-open'))position()}
      window.addEventListener('resize',reposition)
      document.addEventListener('scroll',reposition,true)
      update()
      return ()=>{
        window.removeEventListener('resize',reposition)
        document.removeEventListener('scroll',reposition,true)
      }
    }
  })

  registerComponent({
    ...bar, name:'视频动作按钮', api:'VideoActionLabel', icon:'pbFill',
    terms:'拷贝当前画面 复制 截帧 铺满窗口 退出铺满 FillGlyph FillButtonState VideoBarButtonStyle',
    desc:'视频条右端的拷贝和铺满各有独立热区。两个符号共用同一中心，保留叠页和横框各自的比例。',
    dims:'热区 27 · 图标槽 16', timing:'悬停与选中',
    rules:'叠页高 14 pt。横框角标向外表示铺满，铺满后角标向内收，按钮保持玉青。进入全屏时铺满键不可用。',
    interaction:'点左键模拟拷贝当前帧，点右键切换铺满状态。示例不会读写剪贴板或改变窗口大小。',
    code:'Button(action: copyFrame) { VideoActionLabel(action: .copyFrame) }\n    .buttonStyle(.plain)\n    .accessibilityLabel("拷贝当前画面")\nButton(action: toggleFill) { VideoActionLabel(action: .fill(fill)) }\n    .buttonStyle(.plain)\n    .accessibilityLabel(fill.accessibilityLabel)',
    input:'action 为 .copyFrame 或 .fill，后者接收 off、on、disabled 三种状态。',
    output:'只绘制标签，外层 Button 负责回调、帮助文字、读屏名称及可用状态。',
    check:'拷贝不可用时仍可铺满。全屏不允许重复铺满。切换两键的状态时中心和热区不偏移。',
    variants:['常规','铺满中','全屏','无法拷贝'],
    render(root,i,notify) {
      let filled=i===1
      root.innerHTML='<div class="pbBar pbVideo">'+control('pbCopy','拷贝当前画面')+control('pbFill','铺满窗口')+'</div>'
      const [copy,fill]=root.querySelectorAll('button')
      copy.disabled=i===3
      fill.disabled=i===2
      copy.onclick=()=>notify('已模拟拷贝当前画面')
      const update=()=>{
        const title=filled?'退出铺满窗口':'铺满窗口'
        fill.innerHTML=ico(filled?'pbUnfill':'pbFill')
        fill.title=fill.disabled?'全屏时画面已经占满':title
        fill.setAttribute('aria-label',title)
        fill.classList.toggle('pbOn',filled)
      }
      fill.onclick=()=>{filled=!filled;update();notify(filled?'已铺满窗口':'已退出铺满窗口')}
      update()
    }
  })

  registerComponent({
    group, name:'放映动作按钮', api:'PlaybackSymbol', source:'SlideshowBar', test:'SlideshowBarTests', icon:'pbFilm',
    terms:'放映图标 SlideshowRoundButton 缩略图栏 导出照片短片 导出 上一张 下一张 辅助按钮',
    desc:'放映条里的缩略图、上一张、下一张和导出共享图标槽。宽度不足时收起文字，保留可读名称。',
    dims:'槽 16 · 图标高 14 / 11 · 热区高 36', timing:'反馈 120 ms',
    rules:'图文按钮的水平内距 12 pt，图文间距 6 pt。纯图标以短边为直径，四周内缩 2 pt。紧凑热区 32 × 36 pt，反馈仍是 28 pt 正圆。',
    interaction:'切换缩略图栏，或用左右箭头在三张照片间切换。导出只显示提示。纯视频示例中导出照片短片不可用。',
    code:'Button(action: toggleStrip) {\n    HStack(spacing: 6) {\n        PlaybackSymbol(name: "film")\n        Text("缩略图")\n    }\n    .padding(.horizontal, 12).frame(height: YilanMetrics.playbackHeight)\n}\n.buttonStyle(YilanItemStyle(selected: strip))',
    input:'PlaybackSymbol 只接收符号名。放映条内部由 SlideshowRoundButton 指定标题、紧凑度、选中值、提示和动作。',
    output:'符号本身不响应点击。按钮把操作交给放映条，选中与禁用由外层回传。',
    check:'常规和紧凑的图标反馈均为正圆。图文版和纯图标版都有悬停提示，首尾按钮不越界，选中后仍居中。',
    variants:['图文','纯图标','紧凑','已选中','纯视频'],
    render(root,i,notify,compact) {
      const labels=!compact && i!==1 && i!==2
      root.innerHTML='<div class="pbBar pbShow'+(compact||i===2?' pbSmall':'')+'">'+
        control('pbFilm','显示缩略图栏',labels?'缩略图':'')+control('pbPrev','上一张')+control('pbNext','下一张')+
        control('pbExport','导出照片短片…',labels?'导出':'')+'</div>'
      const [strip,prev,next,save]=root.querySelectorAll('button')
      let selected=i===3, position=2
      const update=()=>{
        strip.setAttribute('aria-pressed',selected)
        strip.title=selected?'隐藏缩略图栏':'显示缩略图栏'
        strip.setAttribute('aria-label',strip.title)
        prev.disabled=position===1
        next.disabled=position===3
      }
      strip.onclick=()=>{selected=!selected;update();notify(selected?'已显示缩略图栏':'已隐藏缩略图栏')}
      const step=n=>{position+=n;update();notify('第 '+position+' 张 · 共 3 张')}
      prev.onclick=()=>step(-1)
      next.onclick=()=>step(1)
      save.disabled=i===4
      save.onclick=()=>notify('已模拟打开导出页')
      update()
    }
  })
})()
