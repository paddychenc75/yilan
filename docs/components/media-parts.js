// 只操作演示数据。角标、叠片等只读内容由外层按钮负责切换样本。
;(()=>{
  Object.assign(paths,{
    mpStar:'M12 3.8 14.5 9 20.2 9.8 16.1 13.8 17.1 19.5 12 16.8 6.9 19.5 7.9 13.8 3.8 9.8 9.5 9Z',
    mpPick:'M22 12a10 10 0 1 1-20 0 10 10 0 1 1 20 0ZM7 12l4 4 6-7',
    mpFilter:'M4 5.5h16l-6.2 7.2V18l-3.6 1.8v-7.1Z',
    mpBadge:'M3 6Q3 4 5 4H19Q21 4 21 6V18Q21 20 19 20H5Q3 20 3 18ZM11 13H18V17H11Z',
    mpStack:'M3 9h13v11H3zM6 6h13v11M9 3h13v11',
    mpToast:'M7 7h10a5 5 0 0 1 0 10H7A5 5 0 0 1 7 7ZM7 12h4m4 0h2',
    mpTip:'M4 4H20Q22 4 22 6V14Q22 16 20 16H15L12 20 9 16H4Q2 16 2 14V6Q2 4 4 4ZM7 10H17',
    mpLock:'M5 10H19V21H5ZM8 10V7a4 4 0 0 1 8 0V10',
    mpLive:'M17 12a5 5 0 1 1-10 0 5 5 0 0 1 10 0M21 12a9 9 0 1 1-18 0 9 9 0 0 1 18 0',
    mpWarn:'M12 3 1 21H23ZM12 10V14M12 17V17.4'
  })
  const shot=n=>'<img alt="" src="'+window.exhibit[n].thumb+'">'
  const ratingBadge=n=>'<span class="mpBadge mpRating">'+ico('mpStar')+n+'</span>'
  const selectGroup='选择与标记'

  registerComponent({
    name:'星级评分',api:'StarRow',source:'StarBar',test:'RatingModelTests',icon:'mpStar',group:selectGroup,
    terms:'评星 星标 评级 评分 星星 筛选 星级角标 RatingStar RatingBadge StarBar StarShape RatingFlash',
    desc:'点星为照片评分。信息面板、筛选条件和按键评星的反馈共用同一组星形。',
    rules:'信息面板用 19 pt 星形，筛选用 21 pt。实心星表示当前值，浅色星用于悬停预览或表示也包含更高星级。',
    interaction:'点第 N 颗设为 N 星，再点当前最后一颗亮星清除。「批量反馈」中点星可重播 StarBar，胶囊本身不接收点击。',
    dims:'5 颗 · 19 / 21 / 22 pt',timing:'0–5 星',
    code:'StarRow(rating: rating, size: 19, spacing: 7) { value in\n    onRate(value)\n}\nif rating > 0 { RatingBadge(rating: rating) }',
    input:'rating、size、spacing、enabled、flash 与 includesHigher。筛选可传每一级的 help。',
    output:'onRate 回传 0–5。0 清除星级，写入、撤销和刷新由调用方负责。',
    check:'未评星时不画星级角标。只读场景由外层禁止点击，减弱动态时不放大闪现的星。',
    variants:['单张评星','未评星','及以上','批量反馈','只读'],
    examples:[null,null,
      'StarRow(rating: rating, size: 21, spacing: 4, includesHigher: true, onRate: onRate)',
      'StarBar(rating: rating, enabled: false, flash: flash)',
      'StarRow(rating: rating, size: 19, spacing: 7, enabled: false) { _ in }\n    .allowsHitTesting(false)'],
    render(root,i,notify,compact){
      let rating=i===1?0:3
      const batch=i===3
      root.innerHTML='<div class="mpStars"><div class="mpStarRow'+(i===2?' mpThreshold':'')+'" role="group" aria-label="为照片评星">'+
        [1,2,3,4,5].map(n=>'<button type="button" aria-label="'+n+' 星">'+ico('mpStar')+'</button>').join('')+
        '</div>'+(compact?'':'<div class="mpStarResult" aria-live="polite"></div>')+'</div>'
      const buttons=[...root.querySelectorAll('button')]
      const result=root.querySelector('.mpStarResult')
      function paint(hover=0){
        buttons.forEach((button,j)=>{
          button.dataset.look=j<rating?'on':j<hover?'preview':i===2&&rating?'included':'off'
          button.setAttribute('aria-pressed',rating===j+1)
        })
      }
      function commit(){
        paint()
        if(!result)return
        if(batch){
          result.innerHTML='<span class="mpFlash" aria-hidden="true">'+buttons.map((b,j)=>ico('mpStar',j<rating?'mpLit':'')).join('')+'<span>12 张图片</span></span>'
          if(rating)result.querySelectorAll('svg')[rating-1].classList.add('mpPop')
        }else{
          result.innerHTML=rating?ratingBadge(rating)+'<span>'+(i===2?'及以上':'已评星')+'</span>':'未评星'
        }
      }
      buttons.forEach((button,j)=>{
        button.disabled=i===4
        button.onmouseenter=()=>{if(!button.disabled)paint(j+1)}
        button.onmouseleave=()=>paint()
        button.onclick=()=>{
          rating=rating===j+1?0:j+1
          commit()
          notify(rating?'已选 '+rating+' 星'+(i===2?'及以上':''):'已清除星级')
        }
      })
      commit()
    }
  })

  registerComponent({
    name:'勾选角标',api:'PickBadge',source:'PickBadge',test:'PickingTests',icon:'mpPick',group:selectGroup,
    terms:'网格 选择 多选 勾选 圆圈 焦点 图标视图 GridCellView GridFolderCellView',
    desc:'在勾选模式中标记选中的照片或文件夹，焦点圈与勾号可以分别出现。',
    rules:'图格右上角预留 26 pt 方框，内缩 3 pt 画圆。已选取控制色，键盘焦点额外向外描一圈。',
    interaction:'点击图片任意位置改变勾选，用 Tab 检查焦点。「浏览」中只打开样例的勾选模式。',
    dims:'圆直径 20 · 外框 26 pt',timing:'整格响应',
    code:'let badge = PickBadge()\nbadge.place(in: box)\nbadge.update(picking: picking, picked: picked, focused: focused)',
    input:'place(in:) 接收格子区域。update 分别接收是否处于勾选模式、已选中、拥有焦点。',
    output:'PickBadge.hitTest 返回 nil。勾选结果由所在的媒体格子或文件夹格子处理。',
    check:'离开勾选模式隐藏标记。移动键盘焦点不改变已选项，点击圆内或图片都只切换一次。',
    variants:['已勾选','未勾选','焦点','浏览'],
    render(root,i,notify){
      let picking=i!==3,picked=i===0
      root.innerHTML='<button class="mpPick" type="button">'+shot(9)+'<span>'+ico('check')+'</span></button>'
      const tile=root.querySelector('button')
      function paint(){
        tile.setAttribute('aria-label',picking?'勾选湖景照片':'进入勾选模式')
        tile.setAttribute('aria-pressed',picked)
        tile.querySelector('span').hidden=!picking
        tile.classList.toggle('mpHasFocus',i===2)
      }
      tile.onclick=()=>{
        if(!picking){picking=true;notify('已进入勾选模式')}
        else{picked=!picked;notify(picked?'已勾选湖景照片':'已取消勾选')}
        paint()
      }
      paint()
    }
  })

  registerComponent({
    name:'筛选胶囊',api:'FilterChip',source:'FilterViews',test:'CaptureFilterTests',icon:'mpFilter',group:selectGroup,
    terms:'筛选条件 格式 访达标签 无色 标签筛选 FlowLayout',
    desc:'在筛选面板列出多个可选条件，数量随筛选结果更新。色点表示访达标签。',
    rules:'文字与计数留 6 pt 间隔。普通条件可预留数字宽度，能选多个时选中是玉青描边加淡底，只能选一个时是玉青实底。',
    interaction:'点按可多选或取消。「零结果」仍可点按，「禁用」会阻止操作。标签色保留访达原色。',
    dims:'高 26 · 两侧各 10 pt',timing:'多选',
    code:'FilterChip(title: Text("RAW"), count: "8",\n    selected: selected, enabled: true) { toggleFilter() }',
    input:'title、count、countMinWidth、selected、enabled、dimmed。前面可以放色点或空心圈。',
    output:'每次点按只发送一次 action。宿主更新条件集合与计数，条件间是否互斥由宿主决定。',
    check:'数量是 0 但还能点的，底不变，字变淡。不能点的整个减淡到 46%。已选的零结果条件仍可取消。',
    variants:['格式','颜色标签','零结果','禁用'],
    examples:[null,
      'FilterChip(title: Text(tag.title), mark: .dot(tag.color), count: "4",\n    selected: true, enabled: true) { toggleTag() }\nFilterChip(title: Text("没有颜色标签"), mark: .ring, count: "12",\n    selected: false, enabled: true) { toggleUntagged() }',
      'FilterChip(title: Text("广角"), count: "0", selected: false,\n    enabled: true, dimmed: true) { toggleFilter() }',
      'FilterChip(title: Text("已保护"), count: "0", selected: false, enabled: false) { }'],
    render(root,i,notify){
      const options=[
        [['RAW',8,true],['JPEG',24,false]],
        [['红色',4,true,'red'],['没有颜色标签',12,false,'none']],
        [['广角',0,false],['长焦',3,true]],
        [['已保护',0,false],['未评星',0,false]]
      ][i]
      root.innerHTML='<div class="mpFilters" role="group" aria-label="筛选条件">'+options.map(([label,count,selected,dot])=>
        '<button type="button" aria-pressed="'+selected+'"'+(i===3?' disabled':'')+(i===2&&!count?' class="mpDim"':'')+'>'+
        (dot?'<span class="mpDot" data-color="'+dot+'"></span>':'')+label+'<span class="mpCount">'+count+'</span></button>'
      ).join('')+'</div>'
      root.querySelectorAll('button').forEach((button,j)=>{
        button.onclick=()=>{
          const active=button.getAttribute('aria-pressed')!=='true'
          button.setAttribute('aria-pressed',active)
          notify((active?'已选中':'已取消')+options[j][0])
        }
      })
    }
  })

  registerComponent({
    name:'媒体角标',api:'Badge',source:'ThumbnailDock',test:'PairDisplayTests',icon:'mpBadge',group:selectGroup,
    terms:'照片 视频 时长 缩略图 预览 实况 保护 锁定 GIF RAW RatingBadge PreviewBadge PreviewTag LockBadge LiveBadge ThumbnailCell LookBadgeCapsule TypeBadge',
    desc:'用缩略图的四角显示评分、保护状态、媒体类型或时长，保留照片的中心区域。',
    rules:'左上依次放评分与锁，右下放类型或时长。相机预览图使用黄色提示。只有照片完整可见时才展示评分与锁。',
    interaction:'点击缩略图轮换视频、实况照片、RAW 配对和相机预览。角标只显示状态，不会修改素材。',
    dims:'类型高 15 · 评分、锁高 16 pt',timing:'跟随缩略图',
    code:'Badge { Text(verbatim: "RAW") }\nLiveBadge()\nPreviewBadge()\nLockBadge()',
    input:'Badge 接收标签内容。ThumbnailCell 结合媒体类型、加载结果、星级和锁定状态选择角标。',
    output:'仅展示。媒体激活与选中由图格接收，信息行另用 PreviewTag 提示相机预览图。',
    check:'缩略图未读出时不显示锁。无星级时小锁靠左。时长用等宽数字，深浅照片上均应可读。',
    variants:['视频','实况','配对','相机预览'],
    examples:['Badge { Text(Formatting.duration(88)) }\nRatingBadge(rating: 4)\nLockBadge()',
      'LiveBadge()\nLockBadge()','Badge { Text(verbatim: "RAW + J") }','PreviewBadge()\nPreviewTag(text: "相机预览图")'],
    render(root,i,notify,compact){
      const kinds=['视频，时长 1 分 28 秒','实况照片','RAW 与 JPEG 配对','相机预览图']
      const marks=[ico('run')+'1:28',ico('mpLive')+'实况','RAW + J','预览']
      root.innerHTML='<div class="mpMedia"><button type="button" class="mpThumb"></button><span class="mpPreviewTag">相机预览图</span></div>'
      const thumb=root.querySelector('button')
      function paint(){
        thumb.setAttribute('aria-label',kinds[i]+(i===0?'，4 星，已保护':i===1?'，已保护':'')+'。点按切换示例')
        thumb.innerHTML=shot([6,0,5,7][i])+
          '<span class="mpMarks">'+(i===0?ratingBadge(4):'')+(i<=1?'<span class="mpBadge mpLock">'+ico('mpLock')+'</span>':'')+'</span>'+
          '<span class="mpBadge mpType" data-type="'+i+'">'+marks[i]+'</span>'
        root.querySelector('.mpPreviewTag').hidden=compact||i!==3
      }
      thumb.onclick=()=>{
        i=(i+1)%kinds.length
        const mode=compact?null:root.closest('.lib')?.querySelector('.partModes')?.children[i]
        if(mode){
          mode.click()
          $('.mpThumb').focus({preventScroll:true})
        }else paint()
        notify(kinds[i])
      }
      paint()
    }
  })

  registerComponent({
    name:'批量叠片',api:'ConfirmStack',source:'BatchViews',test:'BatchTrashTests',icon:'mpStack',group:selectGroup,
    terms:'批量确认 删除 新建文件夹 计数 确认框 叠放 缩略图 ConfirmTint StackThumbnail BatchConfirmShell',
    desc:'批量操作前展示部分预览和实际总数，用角标颜色区别普通操作与移到废纸篓。',
    rules:'最前一张保持水平，后两张分别向右、左旋转 7° 和 9°。总数在右上角，位数增加时向左延展。',
    interaction:'点叠片依次查看 1、2、12 和 1,248 项的效果。这里仅切换样本，不会进行文件操作。',
    dims:'84 × 60 · 单片 68 × 46 pt',timing:'最多预览 3 项',
    code:'ConfirmStack(preview: Array(items.prefix(3)), count: items.count,\n    tint: deleting ? .red : .primary)',
    input:'preview 提供按展示顺序排列的预览，count 为操作对象总量，tint 指定 .primary 或 .red。',
    output:'只读预览。确认、取消和实际处理交给外层弹窗。',
    check:'计数独立于缩略图数量。核对一张、两张、三张及千位分隔，不遮挡前片的主要内容。',
    variants:['普通操作','移到废纸篓','单项','大数量'],
    render(root,i,notify){
      const counts=[1,2,12,1248]
      let position=[2,2,0,3][i]
      root.innerHTML='<button type="button" class="mpStack"></button>'
      const stack=root.querySelector('button')
      function paint(){
        const count=counts[position],text=count.toLocaleString('zh-CN')
        stack.setAttribute('aria-label',(i===1?'移到废纸篓':'普通操作')+'，共 '+text+' 项。点按切换数量')
        stack.innerHTML=[0,5,3].slice(0,count).map(n=>shot(n)).join('')+
          '<span class="'+(i===1?'mpDanger':'')+'">'+text+'</span>'
      }
      stack.onclick=()=>{position=(position+1)%counts.length;paint();notify('共 '+counts[position]+' 项')}
      paint()
    }
  })

  registerComponent({
    name:'底部提示',api:'BottomToastView',source:'BottomToastView',test:'ToastActionTests',icon:'mpToast',group:'操作反馈',
    terms:'ToastView ToastAction YilanToastBar 顶部提示 行内恢复 撤销 显示 提醒 成功 警告 忙碌 进度',
    desc:'底部提示在缩略图栏上方展示操作结果。顶部的 ToastView 用同样的按钮提供“恢复”等动作。',
    rules:'底部胶囊内依次是图标、单行结果和可选操作。宽度跟着内容走，放不下时从正文中间省略，操作保持完整。外壳是 YilanToastBar。',
    interaction:'点击「撤销」「显示」或「恢复」查看结果，再点「重播」复原。预览保持可见，不执行文件操作，也不接管系统撤销键。',
    dims:'高 34 · 操作高 26 pt',timing:'时长由宿主管理',
    code:'BottomToastView(toast: toast) { action in\n    model.performToastAction(action)\n}',
    input:'toast 提供图标、文字、语气和可选动作。左右各留 32 由外层定。',
    output:'点击操作触发一次 onAction(ToastAction)。停留时间和移开后是否重新计时由模型管理。',
    check:'无动作时隐藏按钮。警告用黄色图标，任务进行中显示 YilanProgress，鼠标停在提示上或键盘焦点在按钮上时不消失。',
    variants:['撤销','显示文件','警告','进行中','顶部恢复'],
    examples:[null,null,null,null,'ToastView(toast: toast) { action in\n    model.performToastAction(action)\n}'],
    render(root,i,notify,compact){
      const [icon,message,action,after]=[
        ['check',compact?'已移动':'已移动 3 张照片','撤销','已撤销移动'],
        ['photo','已保存当前画面','显示','已显示照片'],
        ['mpWarn','无法保存星级'],
        ['mpBusy','正在设为桌面壁纸…'],
        [null,'已清除筛选','恢复','已恢复筛选']
      ][i]
      const mark=icon==='mpBusy'?'<i aria-hidden="true"></i>':icon?ico(icon):''
      root.innerHTML='<div class="mpToast" data-state="'+i+'">'+mark+'<span role="status">'+message+'</span>'+
        (action?'<button type="button"></button>':'')+'</div>'
      if(!action)return
      const button=root.querySelector('button')
      let done=false
      function paint(){
        root.querySelector('[role=status]').textContent=done?after:message
        button.innerHTML=done?'重播':action+(i===0?'<span>⌘Z</span>':'')
      }
      button.onclick=()=>{done=!done;paint();notify(done?after:'已重播示例')}
      paint()
    }
  })

  registerComponent({
    name:'悬停提示',api:'GlassTipView',source:'GlassTip',test:'GlassTipTests',icon:'mpTip',group:'操作反馈',
    terms:'浮动提示 气泡 工具提示 实况标记 实况照片 播放进度 Tooltip GlassTipContent GlassTipPlacement GlassTipAlignment glassTipLayer LivePhotoStageBadge LiveBadgeText',
    desc:'在控件旁补充操作名称、数量或时长。实况标记进入播放状态后，时长提示让位给进度。',
    rules:'默认在下方间隔 8 pt，底部空间不足时翻到上方。可沿左缘、居中或沿右缘对齐，窗口两侧至少留 8 pt。',
    interaction:'悬停或聚焦显示提示，按 Esc 收起。点实况标记模拟 2.8 秒播放进度，再点停止。示例不加载视频。',
    dims:'高 26 · 圆角 8 pt',timing:'淡入淡出 120 ms',
    code:'.glassTip(GlassTipContent(title: "播放实况", detail: "2.8 秒"),\n          shown: hovering && !playing, alignment: .leading)',
    input:'content 包含 title 和可选 detail。shown 由控件给出，alignment 决定对齐边。',
    output:'glassTipLayer 在窗口最外层绘制提示。提示不拦点击，LivePhotoStageBadge 的 onTap 交给宿主切换播放。',
    check:'空标题不展示。边缘不裁切，正文与补充信息只读一次。减弱动态时立即显示和收起。',
    variants:['左对齐','居中','右对齐','下方不足'],
    examples:['leading','center','trailing','center'].map(value=>
      '.glassTip(GlassTipContent(title: "播放实况", detail: "2.8 秒"),\n          shown: hovering && !playing, alignment: .'+value+')'),
    render(root,i,notify){
      root.innerHTML='<div class="mpHint" data-side="'+i+'" data-visible="true">'+
        '<button type="button" aria-label="播放实况，2.8 秒" aria-pressed="false">'+ico('mpLive')+'实况<span aria-hidden="true" hidden></span></button>'+
        '<span aria-hidden="true">播放实况<span>2.8 秒</span></span></div>'
      const hint=root.firstElementChild,button=hint.querySelector('button')
      const progress=button.querySelector('span')
      let timer
      function show(value){
        hint.dataset.visible=value&&!timer
      }
      function stop(){
        clearTimeout(timer)
        timer=undefined
        progress.hidden=true
        button.setAttribute('aria-pressed',false)
        button.setAttribute('aria-label','播放实况，2.8 秒')
        show(button.matches(':hover,:focus-visible'))
      }
      button.onmouseenter=()=>show(true)
      button.onmouseleave=()=>show(button.matches(':focus-visible'))
      button.onfocus=()=>{if(button.matches(':focus-visible'))show(true)}
      button.onblur=()=>show(false)
      button.onkeydown=e=>{if(e.key==='Escape'){stop();show(false);e.stopPropagation()}}
      button.onclick=()=>{
        if(timer){stop();notify('已停止模拟');return}
        show(false)
        button.setAttribute('aria-pressed',true)
        button.setAttribute('aria-label','停止播放实况')
        progress.hidden=false
        progress.textContent='0.0 / 2.8'
        notify('正在模拟实况进度')
        const start=performance.now()
        function tick(){
          const elapsed=performance.now()-start
          if(elapsed>=2800||!root.isConnected){
            stop()
            if(root.isConnected)notify('实况模拟结束')
            return
          }
          progress.textContent=(elapsed/1000).toFixed(1)+' / 2.8'
          timer=setTimeout(tick,Math.min(100,2800-elapsed))
        }
        timer=setTimeout(tick,100)
      }
      return ()=>clearTimeout(timer)
    }
  })
})()
