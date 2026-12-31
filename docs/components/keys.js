// 键帽本身只显示。这里由外层按钮切换演示状态，不监听电脑的快捷键。
paths.keyCap = 'M4 5h16q2 0 2 2v10q0 2-2 2H4q-2 0-2-2V7q0-2 2-2ZM6 9h.5M10 9h.5M14 9h.5M18 9h.5M6 12h.5M10 12h.5M14 12h.5M18 12h.5M8 15h8'
const capSamples = [
  ['常规','⇧⌘C','normal','拷贝当前画面'],
  ['自定义','⌥⌘C','changed','拷贝当前画面'],
  ['固定','Esc','fixed','关闭面板'],
  ['未设置','未设置','unset','拷贝文件名'],
  ['录入中','请按键','recording','拷贝当前画面'],
  ['警告','⌘Q','warning','与退出一览冲突']
]
function keyMarkup(i) {
  const [label,text,type]=capSamples[i]
  return '<kbd class="ylKey '+type+'" data-style="'+type+'" title="'+label+'">'+text+'</kbd>'
}
registerComponent({
  name:'快捷键键帽', api:'KeyCap', icon:'keyCap', group:'快捷键与导航',
  terms:'键盘 键位 键帽 速查 快捷键录入 常用文件夹 FavoriteKeyCap 组合键 Shift Cmd kbd CatalogKeyCaps KeycapText ShortcutTable ⇧⌘C',
  desc:'一个键帽显示一组按键。速查表里只读，设置中可修改的按键由外层按钮接收点击。',
  rules:'常规键用半透明底，自定义键用玉青。固定和未设置用虚线区分，录入时显示外圈，冲突用黄色。提示语中的小键帽由 KeycapText 排版。常用文件夹使用只读的 FavoriteKeyCap，最小宽度 30 pt。',
  interaction:'点下方样本切换状态。点示例里的可编辑键帽进入模拟录入，取消后还原。不会监听快捷键或修改偏好。',
  dims:'高 22 · 圆角 6 · 字号 12',timing:'可编辑时悬停加亮',
  source:'KeyCap', test:'ShortcutRecorderTests',
  input:'text 由外层按键盘布局生成。style 决定状态，hovering 仅用于可编辑项。minWidth 默认 22 pt，动作行 24 pt。',
  output:'只显示按键，不处理录入或冲突。ShortcutTable 持有录入动作，CatalogKeyCaps 负责组合与排列。',
  check:'单键与组合键等高。左右各留 6 pt，录入中为 9 pt。固定键不响应点击，切换状态不改变行高。',
  code:'KeyCap(text: "⇧⌘C", style: .normal, minWidth: 24)',
  variants:capSamples.map(s=>s[0]).concat('行内提示','常用文件夹'),
  examples:capSamples.map(([,text,type])=>'KeyCap(text: "'+text+'", style: .'+type+', minWidth: 24)').concat('KeycapText("按 [Z] 切换大小")','FavoriteKeyCap(stroke: shortcut, layout: layout)'),
  render(root,i,notify,compact) {
    if(compact){
      root.innerHTML='<button class="keyCycle" aria-label="切换键帽状态"></button>'
      const cycle=root.firstChild
      const paint=()=>{cycle.innerHTML=keyMarkup(i);cycle.setAttribute('aria-label',capSamples[i][0]+' '+capSamples[i][1]+'，切换键帽状态')}
      cycle.onclick=()=>{i=(i+1)%capSamples.length;paint();notify('键帽 · '+capSamples[i][0])}
      paint()
      return
    }
    const modes=$('.partModes')
    modes.classList.add('keyModes')
    if(i!==4)delete modes.dataset.restore
    const choices=[...modes.children]
    if(!modes.querySelector('kbd'))choices.forEach((button,n)=>{
      const sample=n===7?'<kbd class="ylKey favorite">⌥1</kbd>':n===6?'<kbd class="ylKey inlineKey">Z</kbd>':keyMarkup(n)
      button.innerHTML='<span aria-hidden="true">'+sample+'</span>'+button.textContent
    })
    const source=$('#contract .contractlinks a')
    source.setAttribute('href','../app/Yilan/Views/'+(i===7?'FavoriteFoldersSettings':i===6?'StarBar':'KeyCap')+'.swift')
    if(i===7){
      root.innerHTML='<div class="keyExample"><span>复制到「喜欢」</span><kbd class="ylKey favorite">⌥1</kbd></div>'
      return
    }
    if(i===6){
      root.innerHTML='<div class="keyExample inlineHint">按 <kbd class="ylKey inlineKey">Z</kbd> 切换大小</div>'
      return
    }
    const editable=[0,1,3].includes(i)
    root.innerHTML='<div class="keyExample"><span>'+capSamples[i][3]+'</span>'+
      (editable?'<button class="keyEdit" aria-label="模拟录入">'+keyMarkup(i)+'</button>':keyMarkup(i))+
      (i===4?'<button class="action recordKey">取消</button>':'')+'</div>'
    const action=root.querySelector('button')
    if(action)action.onclick=()=>{
      const target=editable?4:Number(modes.dataset.restore||0)
      delete modes.dataset.restore
      choices[target].click()
      if(editable)modes.dataset.restore=i
      $('.keyExample button')?.focus({preventScroll:true})
      notify(editable?'正在模拟录入，点击取消还原':'已取消模拟录入')
    }
  }
})

function sidebarButtons(english=false) {
  const button=(cmd,name,text,help)=>'<button class="sideCommand" data-cmd="'+cmd+'" aria-label="'+help+'" title="'+help+'">'+ico(name)+'<span>'+text+'</span></button>'
  return button('settings','gear',english?'Settings':'设置',english?'Settings':'设置')+
    button('keys','keyCap',english?'Shortcuts':'快捷键',english?'Keyboard Shortcuts (?)':'快捷键（?）')
}
registerComponent({
  name:'侧栏底部操作',api:'SidebarFooterActions',icon:'side',group:'快捷键与导航',terms:'设置 快捷键 键盘 图标 SidebarAction SidebarPanel',
  desc:'设置和快捷键共用同一套尺寸。空间充足时两边都带文字，放不下时同时只保留图标。',
  rules:'图文按钮高 32，图文间隔 6，圆角 9。纯图标热区直径 32，反馈层直径 28。欢迎页只保留设置。',
  interaction:'切换语言和宽度观察标题变化。悬停查看完整名称。点击只提示将要打开的面板。',
  dims:'高 32 · 符号 14',timing:'按两侧内容总宽适配',
  code:'SidebarFooterActions(onSettings: showSettings, onShortcuts: showCheatSheet)',
  source:'SidebarView',test:'SidebarLayoutTests',
  input:'onSettings 和 onShortcuts 两个动作。标题来自本地化资源，提示跟随用户实际快捷键。',
  output:'点击左侧进入设置，点击右侧显示快捷键速查。动作由宿主处理。',
  check:'拖动宽度时标题成对显示与收起。禁用时无动作。英文完整名称可通过悬停或读屏获得。',
  variants:['中文','English','窄栏','停用'],
  render(root,i,notify,compact) {
    root.innerHTML='<div class="sideExample"><div class="sidePair" lang="'+(i===1||i===2?'en':'zh')+'">'+sidebarButtons(i===1||i===2)+'</div></div>'
    if(!compact)root.firstChild.style.width=i===2?'180px':'232px'
    for(const b of root.querySelectorAll('button')){
      b.disabled=i===3
      b.onclick=()=>notify(b.dataset.cmd==='settings'?'打开设置 · 示例':'打开快捷键速查 · 示例')
    }
  }
})
