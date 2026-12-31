// 先选按钮用途，再看场景中的真实组合及其中一个动作的五态。所有动作均在示例内完成。
function mountActionVariants(studio,dock,screen) {
  const area=$('.variations'), prints=studio.querySelector('.prints')
  const [,api,,,rule,interaction,dims]=library[0]
  const photo=ico('photo')
  const action=(label,style='')=>'<button class="action '+style+'">'+label+'</button>'
  const glass=content=>'<div class="glass">'+content+'</div>'
  const opened=ico('open')+'打开<span class="keyHint">⌘O</span>'
  const split=glass('<button>'+ico('slideshow')+'放映</button><i class="splitLine"></i>'+ctl('gear','放映选项'))
  const item='YilanItemStyle'
  const rows=[
    ['primary','主要操作','check',api,action(photo+'选取这一帧','primary'),dims,rule,interaction,
      'Button(action: choose) { Label("选取这一帧", systemImage: "photo") }\n    .buttonStyle(YilanActionStyle(.primary))'],
    ['secondary','次要操作','x',api,action('重置'),'高 34 · 最小宽 72','常规文字按钮与主操作等高。重置和取消保留中性色。','先选取一帧，再按「重置」恢复。重置不会打开弹窗。',
      'Button("重置", action: reset)\n    .buttonStyle(YilanActionStyle(.secondary))'],
    ['destructive','破坏性操作','bin',api,action('移到废纸篓','warn'),'高 34 · 字号 13','红色专用于可能丢失数据的操作，标签写出明确后果。','点击查看删除确认，Esc 取消。预览不会触碰本机文件。',
      'Button("移到废纸篓", role: .destructive, action: askToMove)\n    .buttonStyle(YilanActionStyle(.destructive))'],
    ['quiet','轻量文字','minus',item,'<button class="quietKey">跳过这个版本</button>','高 32 · 两侧 10','低频操作用透明底。悬停和按下只在当前文字周围着色。','试试跳过提醒。示例不保存更新偏好。',
      'Button(action: skip) { Text("跳过这个版本").padding(.horizontal, 10).frame(height: 32) }\n    .buttonStyle(YilanItemStyle(inset: 0))'],
    ['link','行内链接','link','Button · .plain','<button class="textKey">拷贝当前画面</button>','字号 12 · 半粗','嵌入提示语的动作只占文字区域，保留链接指针与独立焦点。','点击模拟拷贝，剪贴板保持原样。网页额外示意悬停下划线。',
      'Button(action: copyFrame) { Text("拷贝当前画面").font(.system(size: 12, weight: .semibold)) }\n    .buttonStyle(.plain).pointerStyle(.link)'],
    ['icon','图标按钮','next','YilanIconButton',glass(ctl('next','下一张')),'直径 32 · 图标 15','在空间有限时只显示符号。悬停提示与辅助功能名称表达同一动作。','点击轮换三张样片。指向图标查看名称。',
      'YilanIconButton(symbol: "chevron.right", label: "下一张") { next() }'],
    ['toggle','切换按钮','toggle',item,glass('<button aria-pressed="false">'+ico('frame')+'相框</button>'),'高 32 · 反馈内缩 2','开关值由业务持有。按下反馈结束后，选中状态持续可见。','点击为照片加上白框，再点还原。也可以用空格切换。',
      'Button(action: { framed.toggle() }) { Label("相框", systemImage: "photo") }\n    .buttonStyle(YilanItemStyle(selected: framed))'],
    ['menu','菜单按钮','menuPick','YilanCompactMenu','<button class="menuKey" aria-haspopup="menu" aria-expanded="false">按顺序'+ico('carets')+'</button>','高 24 · 圆角 7 · 字号 12.5','标题显示当前值。菜单用勾选标示唯一选项，少于两项时禁用。','展开后用上下方向键移动，回车选择，Esc 取消。焦点返回按钮。',
      'YilanCompactMenu(selection: $order, options: [(0, "按顺序"), (1, "倒序"), (2, "随机")])'],
    ['round','圆形播放','run',api,'<button class="roundKey" aria-label="播放" title="播放">'+ico('run')+'</button>','直径 36 · 水平内距 0','放映使用玉青底、墨绿符号，增强对比度时改用瓷白底。视频与选帧使用半透明底，直径分别为 32 和 34。','点击播放或暂停。符号和辅助名称随播放状态变化，位置保持不变。',
      'let side = YilanMetrics.playbackHeight\nButton(action: play) {\n    Image(systemName: "play.fill").font(.system(size: 13, weight: .semibold))\n        .frame(width: side, height: side).contentShape(Circle())\n}\n.buttonStyle(YilanActionStyle(.primary, height: side, minWidth: side, horizontalPadding: 0))'],
    ['split','分离按钮','split',item,split,'外高 36 · 热区 32 · 分隔槽 13','同一底板内分成两个动作。左边立即执行，右边打开选项。','左侧开始或暂停放映。右侧改变顺序，选择后不会自动播放。',
      'HStack(spacing: 0) { Button("放映", action: start)\n    Divider().frame(width: 13); Button("选项", action: showOptions)\n}.buttonStyle(YilanItemStyle())'],
    ['shortcut','快捷键提示','open',api,action(opened,'primary openKey'),'最小宽 146 · 高 38 / 35','快捷键作为标签的补充，降低字重并与标题留出间距。','点击打开示例相册，不读取本机目录。⌘O 由浏览器处理。',
      'Button(action: open) { HStack { Label("打开", systemImage: "folder"); Text("⌘O").accessibilityHidden(true) } }\n    .buttonStyle(YilanActionStyle(.primary, height: 38, minWidth: 146))'],
    ['confirm','确认框按钮','dialogBox',api,action('移到废纸篓','warn confirmKey'),'高 32 · 最小宽 72 · 间距 8','在确认框右下角，取消在左，确认在右，宽度跟着文字走。焦点只围住一个动作。','试点任意一侧。这里仅模拟确认结果，完整键盘流程见弹窗组件。',
      'YilanDialogActions {\n    Button("取消", action: cancel).buttonStyle(YilanActionStyle.confirmation(.secondary))\n    Button("移到废纸篓", action: move).buttonStyle(YilanActionStyle.confirmation(.destructive))\n}'],
    ['wide','通栏操作','slideshow',api,action(ico('run')+'开始放映 · 3 项<span>0:09</span>','primary wideKey'),'高 36 · 两侧 14','动作和数量靠左，可播放时长靠右。下方标本展示收窄效果。','点击预览 3 张照片，每张 3 秒。可提前停止，结束后回到开头。',
      'Button(action: start) { HStack { Text("开始放映 · 3 项"); Spacer(); Text("0:09").monospacedDigit() } }\n    .buttonStyle(YilanActionStyle(.primary, height: 36, horizontalPadding: 14, expand: true))'],
    ['settings','设置小号','gear',api,action('恢复默认','settingsKey'),'高 26 · 字号 12 · 两侧 13','用在设置行末尾，宽度随文字伸缩，为左侧说明留出空间。','点击把画布背景恢复为默认。可以先点右下角切换背景。',
      'Button("恢复默认", action: restore)\n    .buttonStyle(YilanActionStyle.settings())'],
    ['record','快捷键录入','editField',api,action('取消','recordKey'),'高 22 · 字号 11.5 · 两侧 9','紧邻键帽的操作使用小号胶囊，保持同一条水平中线。','点击取消或重新录入。此处只演示控件状态，不监听系统快捷键。',
      'Button("取消", action: cancelRecording)\n    .buttonStyle(YilanActionStyle.recording())']
  ]
  Object.assign(paths,{
    bin:'M3 6H21M9 6V3H15V6M5 6L6 21H18L19 6M10 10V17M14 10V17',
    link:'M10 14L14 10M8 11L5 14A4 4 0 0 0 11 20L14 17M16 13L19 10A4 4 0 0 0 13 4L10 7',
    minus:'M5 12H19'
  })
  const picker=document.createElement('div')
  picker.className='actionPalette'
  picker.setAttribute('role','group')
  picker.setAttribute('aria-label','切换按钮示例，使用方向键浏览')
  picker.innerHTML=rows.map(([id,label,icon],i)=>
    (i%5===0?'<span>'+['操作层级','控件形态','布局场景'][i/5]+'</span>':'')+
    '<button data-button-kind="'+id+'">'+ico(icon)+label+'</button>').join('')
  studio.before(picker)
  area.dataset.kind='0'
  const title=area.previousElementSibling
  title.className='buttonStateTitle'
  studio.after(title,area)
  const options=[...picker.querySelectorAll('button')]
  let active=0,dispose
  function select(index) {
    dispose?.()
    const [id,label,,style,html,spec,look,use,swift]=rows[index]
    active=index
    options.forEach((b,i)=>{b.tabIndex=i===index?0:-1;b.setAttribute('aria-pressed',i===index)})
    $('.libbody .tech').textContent=style
    $('.guide').innerHTML='<div><b>形态 <small>'+spec+'</small></b><p>'+look+'</p></div><div><b>交互</b><p>'+use+'</p></div>'
    $('.demoCode pre').textContent=swift
    $('#copyCode').innerHTML=ico('copy')+'复制'
    $('#contract')?.remove()
    $('#contractToggle').setAttribute('aria-expanded','false')
    mountContract(style)
    title.innerHTML=label+'<small>交互状态</small>'
    area.innerHTML='<div class="actionStates" role="group" aria-label="'+label+'五种状态"></div>'
    for(const [i,caption] of ['常态','悬停','按下','键盘焦点','不可用'].entries()){
      const slot=document.createElement('div')
      slot.className='swatch buttonState'
      slot.innerHTML='<div class="statebox" inert>'+html+'</div><small>'+caption+'</small>'
      const target=slot.querySelector('button')
      if(i>0&&i<4)target.classList.add(['','demoHover','demoPress','keyFocus'][i])
      if(i===4)slot.querySelectorAll('button').forEach(b=>b.disabled=true)
      area.firstChild.append(slot)
    }
    screen('')
    prints.className='prints'
    prints.querySelectorAll('img').forEach(img=>img.className='')
    dock.innerHTML={
      primary:examples[0],secondary:examples[0],
      confirm:action('取消','confirmKey')+html,
      record:keyMarkup(4)+html
    }[id]||html
    const buttons=[...dock.querySelectorAll('button')]
    const target=buttons[+(id==='primary'||id==='confirm')]
    target.dataset.buttonPreview=''
    let current=0,timer
    const step=n=>{
      current=n%3
      prints.querySelectorAll('img').forEach((img,i)=>img.classList.toggle('current',i===current))
      screen('第 '+(current+1)+' 张，共 3 张')
    }
    if(index<2){
      buttons[0].onclick=()=>{buttons[1].disabled=false;screen('已重置')}
      buttons[1].onclick=()=>{buttons[1].disabled=true;screen('已选取这一帧',true);buttons[0].focus({preventScroll:true})}
    }
    if(id==='destructive')target.onclick=()=>showSampleDialog('delete',target,screen)
    if(id==='confirm'){
      buttons[0].onclick=()=>screen('已取消')
      target.onclick=()=>screen('模拟移除完成，文件保持不变',true)
    }
    if(id==='icon')target.onclick=()=>step(current+1)
    if(id==='toggle')target.onclick=()=>{
      const selected=prints.classList.toggle('framed')
      target.setAttribute('aria-pressed',selected)
      screen(selected?'已加相框':'已去掉相框',selected)
    }
    if(id==='menu'||id==='split')mountOrderMenu(dock,buttons.at(-1),screen)
    if(['split','round','wide'].includes(id)){
      const original=target.innerHTML
      const render=()=>{
        const name=timer?(id==='wide'?'停止':'暂停'):'播放'
        target.title=name
        target.setAttribute('aria-label',name)
        target.innerHTML=timer?ico('pauseShow')+(id==='split'?name:id==='wide'?name+'放映<span>0:09</span>':''):original
      }
      const pause=()=>{clearInterval(timer);timer=null;render()}
      target.onclick=()=>{
        if(timer){pause();screen(id==='wide'?'已停止':'已暂停');if(id==='wide')current=0;return}
        step(current)
        let count=1
        timer=setInterval(()=>{
          if(id==='wide'&&count++>=3){pause();step(0);screen('放映结束');return}
          const n=Number(buttons.at(-1).dataset.order||0)
          step(current+(n===0?1:n===1?2:Math.random()<.5?1:2))
        },id==='wide'?3000:1600)
        render()
      }
    }
    if(id==='settings')target.onclick=()=>{studio.dataset.bg=0;screen('已恢复默认背景')}
    if(id==='record')target.onclick=()=>{
      const editing=target.textContent==='取消'
      target.textContent=editing?'重新录入':'取消'
      dock.querySelector('kbd').outerHTML=keyMarkup(editing?0:4)
      screen(editing?'已取消录入':'等待按键 · 示例')
    }
    const hint={quiet:'已模拟跳过，不保存偏好',link:'已模拟拷贝，剪贴板保持不变',shortcut:'已打开示例相册'}
    if(hint[id])target.onclick=()=>screen(hint[id],true)
    dispose=()=>{clearInterval(timer);document.querySelector('dialog.yilanDemoDialog[open]')?.close()}
  }
  options.forEach((button,i)=>button.onclick=()=>select(i))
  picker.onkeydown=e=>{
    const index={ArrowRight:active+1,ArrowLeft:active-1,ArrowDown:active+5,ArrowUp:active-5,Home:0,End:rows.length-1}[e.key]
    if(index==null)return
    e.preventDefault()
    const next=(index+rows.length)%rows.length
    select(next)
    options[next].focus()
  }
  select(0)
  return ()=>dispose?.()
}

function mountOrderMenu(dock,trigger,screen){
  const options=['按顺序','倒序','随机']
  trigger.dataset.order=trigger.dataset.order||0
  const {close}=yilanDropdown(trigger,{label:'播放顺序',options:()=>options.map(text=>({text})),selected:()=>Number(trigger.dataset.order),choose(i){
    trigger.dataset.order=i
    if(trigger.classList.contains('menuKey'))trigger.firstChild.textContent=options[i]
    screen('放映顺序 · '+options[i])
  }})
  return close
}
