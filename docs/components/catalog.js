// 浏览器演示只复现交互。系统控件由原生样例核对，尺寸单位为 pt。
const library=[
['操作按钮','YilanActionStyle','pointer','选择示例，试用下方按钮。一个操作区只突出一个主要动作。','主操作用玉青底和墨绿字，增强对比度时换成瓷白底。次操作用普通边框，破坏性操作标红。','点击「选取这一帧」预览结果。点「重置」恢复初始画面。','34 布局高 · 最小宽 72','系统按钮','Button("选取这一帧") { choose() }\n    .buttonStyle(YilanActionStyle(.primary))'],
['工具组','YilanItemStyle','ways','相邻操作共用一块背景，每个入口独立响应。','选中的工具保留状态，悬停时只反馈指针下的操作。','展开特效菜单，用方向键浏览、回车选择。相框与放映可独立开关。','36 高 · 32 热区 · 2 内距','120 ms','Button("特效") { showEffects.toggle() }\n    .buttonStyle(YilanItemStyle(selected: showEffects))'],
['图标按钮','YilanIconButton','slideshow','用于播放、上一张和下一张等熟悉的操作。','图标居中，整块圆形区域可以点击。读屏与悬停提示说明动作。','点击两侧箭头换片。首尾禁用越界方向，中间的播放位置保持不变。','32 热区 · 15 图标','120 ms','YilanIconButton(symbol: "chevron.right", label: "下一张") {\n    next()\n}'],
['分段选择','YilanSegments','split','适合名称简短、彼此互斥的选项。','横向排布，始终选中一项。标签、选中底色与键盘焦点由系统管理。','点按或用左右键切换分组。网页示例还支持 Home 和 End。','32 行高 · 24 控件','系统分段','YilanSegments("分组", options: groups, selection: $group) {\n    $0.title\n}'],
['单选行','YilanChoiceRow','list','在菜单中展示需要完整名称的选项。','行尾为勾选标记留出固定空间，选中时名称不会移动。','选择新的排序方式。悬停或移动焦点时，保留当前选项。','34 高 · 16 勾选列','120 ms','YilanChoiceRow(title: "文件名", selected: sort == .name) {\n    sort = .name\n}'],
['开关','YilanToggleStyle','toggle','适合立即生效、可随时切换的偏好。','使用小尺寸系统开关。隐藏文字时仍保留完整的操作区域。','点击标签、开关或按空格切换。观察左侧环境光和底片的变化。','32 行高 · 44 × 20','系统开关','Toggle(isOn: $ambient) {\n    Text("环境光").frame(maxWidth: .infinity, alignment: .leading)\n}.toggleStyle(YilanToggleStyle())'],
['复选框','YilanCheckboxStyle','box','适合可以任意组合的选项。','使用系统复选框。多项的值不同时，显示混合状态。','分别勾选文件名、时间码，预览图中的标注会同步更新。','32 行高 · 方框 16','系统复选框','Toggle("时间码", isOn: $timecode)\n    .toggleStyle(YilanCheckboxStyle())'],
['搜索框','YilanSearchField','search','按名称缩小当前范围，一键恢复全部内容。','使用系统文本输入和选择。只有输入内容后才显示清除按钮。','输入「海」过滤样例。按 Esc 清空内容，空框再次按 Esc 离开。','32 高 · 9 左内距','系统输入','YilanSearchField(text: $query, prompt: "查找素材")'],
['浮层','YilanPanel','panel','为放映选项等局部设置提供独立的阅读区域。','默认使用系统常规材质，开启降低透明度后改用实色。','点击关闭或按 Esc 收起，再次打开保留原有选择。','22 圆角 · 14 内距','系统材质','VStack { options }\n    .padding(14)\n    .modifier(YilanPanel())'],
['滚动区域','YilanScrollView','scroll','列表内容超过可用高度时，沿纵向浏览。','内容放得下时隐藏滚动条。长列表显示细滑块，首尾行都能完整显示。','指针移到滑块上时加宽，便于拖动。也可用滚轮、触控板，或按 Tab 聚焦列表后用方向键浏览。','常态 3 · 悬停和拖动 5','系统滚动','YilanScrollView {\n    LazyVStack(alignment: .leading) { rows }\n}'],
['叠片封面','YilanAlbumCover','photo','用当前文件夹的照片识别位置，封面和标题共享一个路径入口。','最多展示三张照片。空文件夹使用文件夹图标，窄窗优先留出目录名。','指向封面展开叠片，点标题查看路径。开启减弱动态后只改变明暗。','52 × 34 · 前片宽 39','展开 200 ms · 收回 160 ms','YilanAlbumCover(items: model.allItems, menuOpen: menuOpen)'],
['目录树','SidebarPanel','folder','展开层级时保留当前画面，打开目录后再切换内容。','查找框在最上面。当前目录滚出视野时，目录树边上浮出「回到 名称」。玉青底色标出当前目录。已确认没有子目录的行隐藏箭头。网络位置、权限不足或探查未完成时保留手动展开。','箭头只展开或收起。点击名称进入目录，也可用方向键定位、回车打开。','32 行高 · 14 缩进','系统目录树','SidebarPanel(model: model, presentation: model.sidebarPresentation,\n             height: height)'],
['滑块','YilanSlider','range','连续调节数值。拖动下方滑块，左侧相纸的不透明度会同步变化。','输入 Double 绑定和闭区间。调节时写回数值，百分号仅用于显示。','按 Tab 聚焦，用方向键微调。禁用后保留数值，停止写回。','10% 至 100%','系统滑块','YilanSlider("不透明度", value: $opacity, in: 10...100)'],
['菜单选择器','YilanMenuPicker','menuPick','从互斥选项中选择输出格式。示例只更新文件名，不写入磁盘。','选项与绑定类型一致。选 JPEG 写回 false，选 PNG 写回 true。','用 Tab 聚焦，方向键切换。弹出菜单还可按 Esc 取消。禁用时保留选择。','单选 · Bool','系统菜单','YilanMenuPicker("格式", options: [false, true], selection: $png) {\n    $0 ? "PNG" : "JPEG"\n}'],
['进度指示器','YilanProgress','gauge','总量已知时用进度线显示完成比例。不知道总量时用转圈。','转圈是 YilanProgress，进度线是 YilanProgressBar，高 4，宽度由外面定。越界时按边界显示，总量无效时按 0 算。','进度只读。用 Tab 和空格操作按钮，试试总量无效时的反馈。','进度线高 4','系统转圈','YilanProgressBar(value: progress, total: 100)\nYilanProgress("正在读取照片…")'],
['弹窗','UpdateSheet','dialogBox','等待用户决定时打开弹窗。界面只使用示例数据，所有按钮均可安全试用。','更新说明宽 540，圆角 26，顶部与操作区固定。正文过长时可滚动。新建和确认用较窄的居中弹窗。','点提醒中的「查看更新说明」或选择下方场景。Tab 在弹窗内移动，Esc 取消，关闭后回到触发按钮。','遮罩 38% · 顶距 40','焦点隔离','UpdateSheet(release: release, current: current, language: language,\n    maxHeight: min(620, height - 80), onSkip: skip,\n    onLater: later, onDownload: openDownload)'],
['文本框','YilanTextField','editField','输入可编辑的名称或署名，保留系统选字、粘贴和输入法。','字段和校验分开。无效内容保留原值，同时显示原因。焦点与错误描边在布局以外。','输入署名后按回车提交到照片，按 Esc 恢复。可切换示例检查超长与禁用。','示例高 32 · 圆角 9','系统编辑','YilanTextField("输入署名", text: $credit)\n    .padding(.horizontal, 9).frame(height: 32)\n    .modifier(YilanFieldSurface(radius: 9, focused: focused))'],
['更新提醒卡','UpdateNoticeCard','noticeRing','自动检查发现新版本时展示提醒。打开说明后由弹窗接管操作。','常规卡片宽 470，窄窗收为单行。关闭提醒卡不会自动跳过这个版本。','切换常规或窄窗。关闭后可重新显示。点「查看更新说明」试用完整弹窗。','常规 470 · 窄窗 < 760','模拟提醒','UpdateNoticeCard(version: version, current: current, narrow: width < 760,\n    onOpen: showNotes, onClose: dismissNotice)'],
['照片缩略图','StackThumbnail','photo','在移到废纸篓等确认框里指明操作对象。','使用原图比例居中裁切，尺寸固定。加载期间保留深色占位。缩略图仅展示内容，标题提供文件名。','切换横图、竖向示例与加载状态。查看缩略图在删除确认框中的位置。','68 × 46 · 圆角 7','缓存与异步加载','StackThumbnail(item: item)'],
['品牌字标','YilanWordmark','markGlyph','独立展示应用名时使用矢量字标。菜单、窗口标题与句子使用本地化文字。','简体中文使用模板图，宽度为字号的 2.36 倍。其他语言使用本地化系统文字。','切换字标高度和语言，观察小尺寸下的笔画与间距。','16 / 22 / 28 pt','保持原比例','YilanWordmark(size: 22, language: .simplifiedChinese)'],
['标签','TagCapsule','finderLabel','在信息面板用名字和色点标记照片。移除标签时，缩略图和文件名旁的色点同步更新。','胶囊用 TagMark 标记颜色，无色标签显示空心圆。TagDots 只取最后三个有色标签，最新的在左。','原生悬停后点 × 移除。网页示例还支持 Tab 聚焦后按空格或回车。重置可恢复示例，不改动文件。','胶囊高 22 · 色点 9 · 间隔 6','只读时隐藏移除按钮','TagCapsule(tag: tag, onRemove: { remove(tag) })\nTagMark(color: tag.color, size: 9)\nTagDots(colors: FinderTags.dotColors(tags), style: .infoRow)']
]
const searchTerms={0:'主要 次要 危险 破坏 轻量 文字 纯文字 行内 链接 图标 切换 菜单 圆形 分离 组合 确认 快捷键 紧凑 设置 通栏 播放',16:'普通输入 编辑 署名 YilanFieldSurface',17:'更新 通知 版本 提示 立即检查',18:'图片 缩略图 确认 占位',19:'logo 图标 品牌 SVG 字样',20:'访达 FinderTag TagColor TagMark TagDots 颜色 色点 无色 胶囊 移除 只读',12:'不透明度 百分比 范围',13:'格式 JPEG PNG',14:'进度条 忙碌 读取',15:'弹框 对话框 版本更新 提醒 查看更新说明 更新弹窗 模态 下载 删除 移到废纸篓 确认 新建文件夹 快捷键 冲突 alert sheet modal dialog NewFolderDialog DeleteConfirm ShortcutDialog'}
const parts={0:'操作与命令',3:'选择与输入',8:'容器与导航',10:'一览专属',12:'调节与反馈',15:'提示与确认',16:'表单与消息',18:'图像与品牌',20:'素材信息'}
Object.assign(paths,{
  dialogBox:'M3 4H21V20H3ZM7 9H17M7 13H11M14 16H18',
  editField:'M3 5H21V19H3ZM8 9V15M6 9H10M6 15H10M13 12H18',
  noticeRing:'M21 12A9 9 0 1 1 3 12A9 9 0 1 1 21 12M12 7V16M8 12L12 16L16 12',
  finderLabel:'M3 5Q3 3 5 3H12L21 12Q22 13 21 14L14 21Q13 22 12 21L3 12ZM7 8A1 1 0 1 0 9 8A1 1 0 1 0 7 8',
  markGlyph:'M5 6H19M12 6V19M8 19H16M5 6V9M19 6V9',
  range:'M3 12h5m6 0h7M14 12a3 3 0 1 1-6 0 3 3 0 1 1 6 0',
  menuPick:'M4 5h16q2 0 2 2v10q0 2-2 2H4q-2 0-2-2V7q0-2 2-2M6 12h4m4-1 2 2 2-2',
  gauge:'M21 12a9 9 0 1 1-9-9M12 3v9h9M16 4.2l.1.1m3.6 3.6.1.1'
})
const ctl=(name,title)=>`<button class="icon" title="${title}" aria-label="${title}">${ico(name)}</button>`
const flip=(name,checked=true,kind='lever')=>`<label class="opt ${kind}"><input type="checkbox" ${kind==='lever'?'switch role="switch"':''} ${checked?'checked':''}>${name}</label>`
const rbuttons=(names,index=0)=>names.map((text,i)=>`<button class="${i===index?'sel':''}" role="radio" aria-checked="${i===index}">${text}</button>`).join('')
const choice=(name,selected=false)=>`<button class="pick ${selected?'chosen':''}" aria-pressed="${selected}">${name}<span class="grow"></span>${ico('check','check')}</button>`
const scrollNames=['晨雾','海湾','北欧之夏','山雨','冰湖','奥斯陆','渔村','海边黄昏','海岸漫游','归途']
const scrollDemo=(names,label)=>`<div class="nativeScroll" role="region" aria-label="${label}" tabindex="0">${names.map(t=>'<div>'+ico('folder')+t+'</div>').join('')}</div>`
// 总览和详情共用控件。播放队列、筛选结果和提示文案由所在场景提供。
const transportButtons=ctl('prev','上一张')+ctl('run','播放')+ctl('next','下一张')
const transport='<div class="glass transport">'+transportButtons+'</div>'
const captionOptions=flip('文件名',true,'tick')+flip('时间码',false,'tick')
const playbackOptions='<div class="paneTitle"><b>放映选项</b><span class="grow"></span><button class="ghost close" aria-label="关闭">'+ico('x')+'</button></div>'
const effectNames=['无特效','环幕','悬影','相机','放映机']
function showTransport([back,play,next],index,count,playing){
  const active=document.activeElement
  back.disabled=index===0
  next.disabled=index===count-1
  if((active===back&&back.disabled)||(active===next&&next.disabled))play.focus({preventScroll:true})
  const title=playing?'暂停':'播放'
  if(play.title===title)return
  play.title=title
  play.setAttribute('aria-label',title)
  play.innerHTML=ico(playing?'pauseShow':'run')
}
function bindSegments(container,change){
  const buttons=[...container.children]
  buttons.forEach((b,i)=>b.onclick=()=>{
    buttons.forEach(t=>t.classList.toggle('sel',b===t))
    segment(container)
    change(i)
  })
}
function setChoice(button,selected){
  button.classList.toggle('chosen',selected)
  button.setAttribute('aria-pressed',selected)
}
const searchField=(placeholder,label,clear)=>`<div class="search">${ico('search')}<input type="text" placeholder="${placeholder}" autocomplete="off" aria-label="${label}"><button hidden aria-label="${clear}">${ico('x')}</button></div>`
function bindSearch(field,change){
  const input=field.querySelector('input'),clear=field.querySelector('button')
  input.oninput=()=>{clear.hidden=!input.value;change(input.value.trim())}
  clear.onclick=()=>{input.value='';input.oninput();input.focus()}
  field.onkeydown=e=>{
    if(e.isComposing||e.key!=='Escape')return
    if(input.value)clear.click()
    else input.blur()
  }
  input.oninput()
}
const opacityControl=(id,initial)=>`<div class="row"><label for="${id}">不透明度</label><span class="grow"></span><output for="${id}"></output></div>
  <input id="${id}" type="range" min="10" max="100" step="0.1" value="${initial}">`
function bindOpacity(slider,prints,change){
  const output=slider.closest('.controlPanel').querySelector('output')
  slider.oninput=()=>{
    const value=slider.valueAsNumber,formatted=value+'%'
    output.value=formatted
    slider.setAttribute('aria-valuetext',formatted)
    const fraction=(value-Number(slider.min))/(Number(slider.max)-Number(slider.min))
    slider.style.setProperty('--level','calc('+fraction*100+'% + '+(10-20*fraction)+'px)')
    prints.style.opacity=value/100
    change(value,formatted)
  }
  slider.oninput()
}
const formats=['JPEG','PNG']
const formatRadio=(name,labelId,values=formats)=>`<div class="formatRadio" role="radiogroup" ${labelId?'aria-labelledby="'+labelId+'"':'aria-label="格式"'}>
  ${formats.map((format,i)=>`<label><input type="radio" name="${name}" value="${values[i]}" ${i?'':'checked'}>${format}</label>`).join('')}</div>`
// 设置、单选行和网格共用排序项。缺省方向与 SortKey.startsAscending 一致。
const demoSortKeys = [
  {name:'文件名', directions:['升序','降序']},
  {name:'拍摄时间', field:'taken'},
  {name:'添加时间', field:'added', descending:true},
  {name:'创建时间', field:'created'},
  {name:'修改时间', field:'modified'},
  {name:'星级', directions:['从低到高','从高到低'], descending:true}
]
const examples=[
'<button class="action">重置</button><button class="action primary">'+ico('photo')+'选取这一帧</button>',
'<div class="glass tools"><button>'+ico('ways')+'特效 '+ico('down','sm')+'</button><button>'+ico('frame')+'加相框</button><button>'+ico('slideshow')+'放映</button></div>',
transport,
'<div class="segs" role="radiogroup" aria-label="分组">'+rbuttons(['不分组','按远近','按日','按月','按年'],1)+'</div>',
'<div class="pane sortPane">'+demoSortKeys.map((key,i)=>choice(key.name,!i)).join('')+'</div>',
'<div class="pane preferences">'+flip('环境光')+flip('显示底片')+'</div>',
'<div class="pane captions">'+captionOptions+'</div>',
'<div class="pane findPane">'+searchField('查找素材','查找素材','清除查找')+'<div id="matches" role="status"></div></div>',
'<button hidden class="action" id="launch">放映选项</button><div class="pane prefsPanel">'+playbackOptions+'<div class="line"></div>'+flip('循环播放')+'</div>',
'<div class="pane scrollPanel">'+scrollDemo(scrollNames,'示例文件夹')+'</div>'
]
function catalog(index){
  // Safari 可直接显示 switch 输入。其他浏览器保留同一原生输入和键盘事件。
  document.body.classList.toggle('switchFallback',!('switch' in document.createElement('input')))
  $('main').innerHTML=`<div class="lib"><aside><label class="search">${ico('search')}<input id="find" autocomplete="off" aria-label="搜索组件" placeholder="查找组件"><kbd>/</kbd></label><div id="result"></div><div class="grow"></div><div class="line"></div><label class="librow" id="reduce">${ico('motion')}减弱动态<span class="grow"></span><input type="checkbox" switch role="switch"></label></aside><article class="libbody"></article></div>`
  const find=$('#find'),result=$('#result'),reduce=$('#reduce input')
  let pick=index,stop
  function filter(){
    let group=''
    result.innerHTML=library.map(([name,api,icon],i)=>{
      if(parts[i])group=parts[i]
      if(!matchesComponent(i,find.value))return ''
      const heading=group
      group=''
      return (heading?'<div class="section">'+heading+'</div>':'')+`<button data-index="${i}" class="librow ${i===pick?'on':''}" aria-current="${i===pick}">${ico(icon)}${name}<span class="grow"></span>${ico('chev','sm')}</button>`
    }).join('')||'<p class="dim" style="padding:18px">未找到组件</p>'
  }
  find.oninput=()=>{filter();result.scrollTop=0;edge()}
  find.onkeydown=e=>{
    if(e.key==='Enter')result.querySelector('button')?.click()
    if(e.key==='Escape'){find.value='';filter();reveal();find.blur()}
    if(e.key==='ArrowDown')result.querySelector('button')?.focus()
  }
  document.addEventListener('keydown',e=>{
    if(e.key==='/'&&!document.querySelector('dialog[open]')&&!e.metaKey&&!e.ctrlKey&&e.target.type!=='text'){e.preventDefault();find.select()}
  })
  result.onclick=e=>{
    const b=e.target.closest('button')
    if(!b)return
    pick=Number(b.dataset.index);parent.galleryNavigate('#component/'+pick, true)
    draw()
    result.querySelector('button.on')?.focus({preventScroll:true})
  }
  result.onkeydown=e=>{
    const rows=[...result.querySelectorAll('button')],i=rows.indexOf(e.target)
    if(['ArrowUp','ArrowDown'].includes(e.key)){
      e.preventDefault()
      const next=i+(e.key==='ArrowDown'?1:-1)
      if(next<0)find.focus();else rows[next]?.focus()
    }
  }
  function motion(v){document.body.classList.toggle('still',v);reduce.checked=v}
  function edge(){
    result.classList.toggle('moreBelow',result.scrollHeight-result.clientHeight-result.scrollTop>1)
  }
  result.addEventListener('scroll',edge,{passive:true})
  new ResizeObserver(edge).observe(result)
  function reveal(){
    const row=result.querySelector('button.on')
    if(!row)return
    const top=row.offsetTop,bottom=top+row.offsetHeight
    if(top<result.scrollTop||bottom>result.scrollTop+result.clientHeight)result.scrollTop=top-result.clientHeight/2
  }
  motion(matchMedia('(prefers-reduced-motion:reduce)').matches)
  reduce.onchange=()=>motion(reduce.checked)
  function draw(){
    stop?.()
    if(!library[pick])pick=0
    filter()
    reveal()
    edge()
    const [name,api,,desc,rules,motion,dims,timing,code]=library[pick]
    $('.libbody').innerHTML=`<div class="row"><h2>${name}</h2><span class="grow"></span><span class="tech">${api}</span></div><p>${desc}</p>
      <section class="studio"><div class="prints" aria-hidden="true">${[2,0,9].map(i=>'<img src="'+window.exhibit[i].src+'" alt="">').join('')}</div>
        <div class="dock">${examples[pick]||''}</div><button id="backdrop" title="切换背景">${ico('photo')}背景</button><div role="status" class="announce"></div>
      </section>
      <div class="guide"><div><b>形态 <small>${dims}</small></b><p>${rules}</p></div><div><b>交互 <small>${timing}</small></b><p>${motion}</p></div></div>
      <div class="row"><h3>${api==='PickBadge'||api==='FrameSwatch'?'Swift':'SwiftUI'} 用法</h3><span class="grow"></span><button id="contractToggle" aria-controls="contract" aria-expanded="false">替换约定 ${ico('down','sm')}</button></div><div class="demoCode"><pre></pre><button id="copyCode">${ico('copy')}复制</button></div>
      <h3>${pick===0?'用途与状态':pick===15?'弹窗场景':pick>=10?'切换示例':'状态'}</h3><div class="variations"></div>`
    if (pick === 2) {
      const pager = document.createElement('a')
      pager.href = '#motion/Look.pagerFadeIn'
      pager.className = 'pagerLink'
      pager.textContent = '试用大图翻页键 →'
      $('.libbody .tech').before(pager)
    }
    $('.libbody').scrollTop=0
    $('.demoCode pre').textContent=code
    $('#copyCode').onclick=async function(){
      try{await navigator.clipboard.writeText($('.demoCode pre').textContent);this.textContent='已复制'}
      catch{const range=document.createRange();range.selectNodeContents($('.demoCode pre'));getSelection().removeAllRanges();getSelection().addRange(range);this.textContent='按 ⌘C 复制'}
    }
    if(pick!==0)mountContract(api)
    stop=activate(pick)
  }

  draw()
}

function activate(k){
  const studio=$('.studio'),dock=$('.dock'),note=$('.announce'),prints=studio.querySelector('.prints')
  const screen=(msg,advance=false)=>{note.textContent=msg;studio.classList.toggle('unfold',!!advance)}
  let stop
  $('#backdrop').onclick=()=>{studio.dataset.bg=(Number(studio.dataset.bg||0)+1)%3}
  studio.dataset.example=k
  if(registeredParts.has(k))return mountPart(registeredParts.get(k),dock,screen)
  if(k===10||k===11)return businessExample(k,studio,dock,screen)
  if(k>=16)return companionExample(k,dock,prints,screen)
  if(k===15){
    const variants=$('.variations')
    variants.classList.add('modalSamples')
    const kinds={update:'更新说明',folder:'新建文件夹',delete:'移到废纸篓',shortcut:'快捷键冲突'}
    variants.innerHTML=Object.entries(kinds).map(([id,name])=>'<button class="action" data-dialog="'+id+'">'+name+'</button>').join('')
    mountNotice(dock,screen)
    for(const b of variants.querySelectorAll('[data-dialog]'))b.onclick=()=>showSampleDialog(b.dataset.dialog,b,screen)
    return ()=>document.querySelector('dialog.yilanDemoDialog')?.close()
  }
  if(k>=12)return controlExample(k,dock,prints,screen)
  const buttons=[...dock.querySelectorAll('button')]
  if(k===0)return mountActionVariants(studio,dock,screen)
  if(k===1)stop=showGroup(studio,buttons,screen)
  if(k===2){
    let index=1,timer
    const step=i=>{
      index=i
      showTransport(buttons,index,3,timer)
      prints.querySelectorAll('img').forEach((img,j)=>img.classList.toggle('current',j===i))
      screen('0'+(i+1)+' / 03')
    }
    const pause=()=>{
      clearInterval(timer);timer=null
      showTransport(buttons,index,3,false)
    }
    buttons[0].onclick=()=>{pause();step(index-1)}
    buttons[2].onclick=()=>{pause();step(index+1)}
    buttons[1].onclick=()=>{
      if(timer){pause();return}
      timer=setInterval(()=>step((index+1)%3),1600)
      showTransport(buttons,index,3,true)
    }
    stop=pause;step(index)
  }
  if(k===3)bindSegments(dock.querySelector('.segs'),i=>screen('当前分组 · '+buttons[i].textContent.trim(),i%2))
  if(k===4){
    buttons.forEach((b,i)=>b.onclick=()=>{
      buttons.forEach(t=>setChoice(t,t===b))
      screen('当前排序 · '+b.textContent.trim(),i%2)
    })
    dock.onkeydown=e=>{
      if(!['ArrowDown','ArrowUp'].includes(e.key))return
      e.preventDefault()
      buttons[(buttons.indexOf(e.target)+(e.key==='ArrowDown'?1:-1)+buttons.length)%buttons.length].focus()
    }
  }
  const inputs=dock.querySelectorAll('.opt input')
  function display(){
    if(k===5){
      studio.classList.toggle('lightOff',!inputs[0].checked)
      prints.classList.toggle('stripOff',!inputs[1].checked)
    }
    if(k===6){
      prints.dataset.caption=[inputs[0].checked&&'DSC04146.JPG',inputs[1].checked&&'00:04:12'].filter(Boolean).join('  ·  ')
    }
  }
  display()
  inputs.forEach(control=>control.onchange=()=>{
    display()
    screen(control.parentElement.textContent+(control.checked?'已开启':'已关闭'))
  })
  if(k===7)bindSearch(dock.querySelector('.search'),query=>{
    const matches=['山谷','海岸漫游','海湾'].filter(n=>n.includes(query))
    $('#matches').innerHTML=matches.map(n=>'<div class="cell">'+ico('folder')+n+'</div>').join('')||'<div class="cell">未找到</div>'
  })
  if(k===8){
    const panel=dock.querySelector('.pane')
    function show(v){panel.hidden=!v;buttons[0].hidden=v;buttons[+v].focus()}
    buttons[0].onclick=()=>show(true)
    buttons[1].onclick=()=>show(false)
    dock.onkeydown=e=>{if(e.key==='Escape')show(false)}
  }
  drawStates(k)
  return stop
}
function showGroup(studio,buttons,screen){
  const [effects,frame,play]=buttons,preview=studio.querySelector('.prints')
  const pop=document.createElement('div')
  pop.className='fx-menu pane'
  pop.hidden=true
  pop.setAttribute('role','menu');pop.setAttribute('aria-label','特效')
  pop.innerHTML=effectNames.map((n,j)=>`<button role="menuitemradio" aria-checked="${j===0}" tabindex="-1">${n}${ico('check')}</button>`).join('')
  const dock=effects.closest('.dock')
  dock.append(pop)
  let index=0,timer=null
  effects.setAttribute('aria-expanded','false')
  effects.setAttribute('aria-haspopup','menu')
  for(const b of [frame,play])b.setAttribute('aria-pressed','false')
  function choose(i){
    index=i
    preview.dataset.effect=i
    effects.classList.toggle('active',i!==0)
    pop.querySelectorAll('button').forEach((item,n)=>item.setAttribute('aria-checked',i===n))
  }
  function open(v){
    pop.hidden=!v;effects.setAttribute('aria-expanded',v)
    if(v)pop.children[index].focus({preventScroll:true})
  }
  effects.onclick=()=>open(pop.hidden)
  effects.onkeydown=e=>{if(e.key==='ArrowDown'){e.preventDefault();open(true)}}
  pop.onclick=e=>{
    const item=e.target.closest('button')
    if(!item)return
    choose([...pop.children].indexOf(item));open(false);effects.focus()
    screen('当前效果 · '+item.innerText)
  }
  pop.onkeydown=e=>{
    const i=[...pop.children].indexOf(document.activeElement)
    if(e.key==='Escape'){open(false);effects.focus()}
    if(['ArrowDown','ArrowUp'].includes(e.key)){e.preventDefault();pop.children[(i+(e.key==='ArrowDown'?1:-1)+effectNames.length)%effectNames.length].focus()}
    if(e.key==='Tab'){open(false);effects.focus()}
  }
  studio.addEventListener('pointerdown',e=>{if(!pop.hidden&&!pop.contains(e.target)&&!effects.contains(e.target))open(false)})
  dock.onfocusout=e=>{if(!dock.contains(e.relatedTarget))open(false)}
  frame.onclick=()=>{
    const active=preview.classList.toggle('framed')
    frame.setAttribute('aria-pressed',active)
    screen(active?'相框预览 · 暖白':'已收起相框')
  }
  play.onclick=()=>{
    play.setAttribute('aria-pressed',!timer)
    if(timer){clearInterval(timer);timer=null;play.innerHTML=ico('slideshow')+'放映';screen('已暂停');return}
    play.innerHTML=ico('pauseShow')+'暂停'
    let n=0
    const advance=()=>{
      preview.querySelectorAll('img').forEach((img,j)=>img.src=window.exhibit[(n+j)%18].src)
      screen('放映中 · '+(n+1)+' / 18');n=(n+1)%18
    }
    advance();timer=setInterval(advance,1800)
  }
  return ()=>clearInterval(timer)
}
function drawStates(k){
  const area=$('.variations')
  area.dataset.kind=k
  function swatch(title,html,i){
    return `<div class="swatch st${i}"><div ${k===9?'':'inert'} class="statebox">${html}</div><small>${title}</small></div>`
  }
  if(k===8){
    const panel='<div class="pane miniPanel">'+playbackOptions+'<div class="line"></div>'+flip('循环播放')+'</div>'
    area.innerHTML=['收起','展开','降低透明度','键盘焦点'].map((title,i)=>swatch(title,i?panel:'<button class="action">放映选项</button>',i)).join('')
    area.querySelector('.st3 .close').classList.add('keyFocus')
    return
  }
  if(k===9){
    area.innerHTML=['短列表','长列表 · 顶部','长列表 · 底部'].map((title,i)=>swatch(title,scrollDemo(i?scrollNames:scrollNames.slice(0,2),title),i)).join('')
    const last=area.querySelector('.st2 .nativeScroll');last.scrollTop=last.scrollHeight
    return
  }
  const names={
    3:['第一项','第二项','第三项','键盘焦点','不可用'],
    4:['常态','悬停','已选','键盘焦点','不可用'],
    5:['关','开','不可用 · 关','键盘焦点','不可用 · 开'],
    6:['未选','已选','混合','键盘焦点','不可用'],
    7:['空值','输入中','有内容','键盘焦点','不可用']
  }
  const states=names[k]||['常态','悬停','按下','键盘焦点','不可用']
  const visual=[
    null,
    ()=>'<div class="glass single"><button>'+ico('ways')+'特效 '+ico('down','sm')+'</button></div>',
    ()=>'<div class="glass single transport">'+ctl('run','播放')+'</div>',
    i=>'<div class="segs">'+rbuttons(['日','月','年'],i%3)+'</div>',
    i=>choice('拍摄时间',i===2),
    i=>flip('环境光',[1,3,4].includes(i)),
    i=>flip('时间码',i!==0,'tick'),
    i=>'<div class="search">'+ico('search')+(i===1||i===2?(i===1?'海<i class="caret"></i>':'海岸')+'<span class="grow"></span>'+ico('x','sm'):'查找素材')+'</div>'
  ]
  area.innerHTML=states.map((s,i)=>swatch(s,visual[k](i),i)).join('')
  // 让示意态与实际键盘焦点落在同一控件上，避开标签和布局容器。
  const focusPart=['.action','.glass button','.glass button','.segs .sel','.pick','input','input','.search'][k]
  area.querySelector('.st'+states.indexOf('键盘焦点')+' '+focusPart).classList.add('keyFocus')
  if(k===6)area.querySelector('.st2 input').indeterminate=true
  area.querySelectorAll('.st4 input,.st4 button').forEach(b=>b.disabled=true)
  if(k===5)area.querySelector('.st2 input').disabled=true
}

// 控件只读写样例的内存值。使用浏览器原生控件保留键盘、焦点和辅助功能。
function controlExample(k,dock,prints,screen){
  const states=$('.variations'),code=$('.demoCode pre')
  const original=library[k][8]
  states.classList.add('controlModes')
  states.setAttribute('role','group')
  states.setAttribute('aria-label','切换示例')
  function modes(names,change){
    states.innerHTML=names.map(name=>'<button aria-pressed="false">'+ico('check')+name+'</button>').join('')
    const buttons=[...states.children]
    buttons.forEach((b,i)=>b.onclick=()=>change(i))
    return i=>buttons.forEach((b,j)=>b.setAttribute('aria-pressed',i===j))
  }
  function updateCode(text){
    if(code.textContent===text)return
    code.textContent=text
    $('#copyCode').innerHTML=ico('copy')+'复制'
  }
  if(k===12){
    dock.innerHTML='<div class="pane controlPanel">'+opacityControl('alpha',75)+'</div>'
    const slider=$('#alpha'),values=[10,75,100]
    const selected=modes(['最低 · 10%','默认 · 75%','最高 · 100%','不可用'],i=>{
      if(i===3)slider.disabled=!slider.disabled
      else{slider.disabled=false;slider.value=values[i]}
      slider.oninput()
    })
    bindOpacity(slider,prints,(value,formatted)=>{
      selected(slider.disabled?3:values.indexOf(value))
      screen(slider.disabled?'已停用 · 保留 '+formatted:'相纸预览')
    })
  }
  if(k===13){
    dock.innerHTML='<div class="pane controlPanel"><div class="row"><span id="formatLabel">格式</span><span class="grow"></span>'+
      formatRadio('kind','formatLabel',formats.map(f=>f.toLowerCase()))+
      '<button type="button" class="menuKey formatMenu" hidden><span></span>'+ico('carets')+'</button></div>'+
      '<div class="filename">'+ico('photo')+'<output></output></div></div>'
    const radios=dock.querySelectorAll('input'),inline=dock.querySelector('.formatRadio'),menu=dock.querySelector('.formatMenu')
    let png=false
    const selected=modes(['内联单选','弹出菜单','不可用'],show)
    function show(i){
      if(i===2&&menu.disabled)i=inline.hidden?1:0
      if(i!==2){
        inline.hidden=i===1
        menu.hidden=!inline.hidden
      }
      for(const control of [...radios,menu])control.disabled=i===2
      selected(i)
      updateCode(inline.hidden?original.replace('selection: $png)', 'selection: $png, inline: false)'):original)
      update()
    }
    function update(){
      radios[+png].checked=true
      menu.firstChild.textContent=formats[+png]
      menu.setAttribute('aria-label','格式 · '+formats[+png])
      const name='DSC04146.'+(png?'PNG':'JPG')
      dock.querySelector('output').value=name
      prints.dataset.caption=name
      screen((menu.disabled?'保留选择':'选中值')+' · '+String(png))
    }
    yilanDropdown(menu,{label:'格式',options:()=>formats.map(text=>({text})),selected:()=>+png,choose(n){png=n===1;update()}})
    for(const control of radios)control.onchange=()=>{
      png=control.value==='png'
      update()
    }
    show(0)
  }
  if(k===14){
    dock.innerHTML='<div class="pane controlPanel"><div class="row"><label for="taskProgress"></label><span class="grow"></span><output for="taskProgress"></output></div>'+
      '<progress id="taskProgress" max="100"></progress><div class="advance"><button class="ghost">'+ico('restart')+'重置</button><button class="action primary">推进 20%</button></div></div>'
    const meter=$('#taskProgress'),label=dock.querySelector('label'),output=dock.querySelector('output')
    const [reset,advance]=dock.querySelectorAll('button')
    const selected=modes(['正在读取','进行中','已完成','总量无效'],i=>update([null,60,100,60][i],i===3?0:100))
    function update(value,total=100){
      const busy=value===null,valid=total>0
      if(busy){
        meter.removeAttribute('value')
        label.textContent='正在读取照片…'
        output.value=''
        screen('等待任务总量')
        selected(0)
      }else{
        meter.max=valid?total:100
        meter.value=valid?Math.min(total,Math.max(0,value)):0
        label.textContent=valid&&meter.value===total?'已完成':'正在处理照片'
        output.value=Math.round(meter.position*100)+'%'
        screen(valid?'已处理 '+meter.value+' / '+total:'总量为 0 · 进度按 0 显示')
        selected(!valid?3:meter.value===total?2:1)
      }
      updateCode(original.split('\n')[value===null?1:0].replace('total: 100','total: '+total))
      const focused=document.activeElement===advance
      advance.disabled=busy||!valid||meter.value===total
      if(focused&&advance.disabled)reset.focus({preventScroll:true})
      prints.classList.toggle('stripOff',busy)
    }
    reset.onclick=()=>update(0)
    advance.onclick=()=>update(meter.value+20)
    update(60)
  }
}

// 按 Swift 接口名关联，调整列表顺序不会导致说明串页。输入来自调用方，交互状态由组件消费。
const contracts={
  TagCapsule:['TagViews','FinderTag 的名称和可选颜色，以及可选的 onRemove 回调。','仅移除按钮触发回调。省略回调时只读，点名字或色点不移除标签。','保持标签原名和七种访达颜色。无色标签保留名字，叠放色点不重复朗读。缩略图空间不足时依次减到两个、一个或隐藏。','FinderTagsTests'],
  YilanTextField:['Components/YilanForm','本地化提示与 Binding<String>。','逐字写回，校验与是否提交由外层决定。','保留输入法、键盘选字和粘贴。示例限制 12 字只作用于此署名场景。'],
  UpdateNoticeCard:['UpdateViews','新版本、当前版本、窄窗标记及两个动作。','打开调用 onOpen，关闭调用 onClose。','关闭、稍后和跳过是不同操作。手动检查发现新版时直接展示 UpdateSheet。','UpdateCheckerTests'],
  StackThumbnail:['Components/YilanAlbumCover','当前 MediaItem。','只绘制缩略图，不改变选择或删除文件。','换项时取消旧请求。缓存未命中时保留 68 × 46 布局，读屏名称由所属确认框提供。'],
  YilanWordmark:['Components/YilanWordmark','字号 size 和语言 language。','输出独立的应用名，随前景色变化。','核对中文模板图、英文文字、16 / 22 / 28 pt 和读屏名称。'],
  UpdateSheet:['UpdateViews','ReleaseInfo、当前版本、语言和可用高度。提示卡与手动检查共用更新说明。','跳过、稍后、前往下载分别交给 onSkip、onLater、onDownload。文件夹、删除及快捷键对话框有各自的操作回调。','正文可滚动，标题和操作固定。背景不响应，键盘焦点不离开弹窗，返回后恢复触发位置。手动检查不受跳过版本的限制。','UpdateCheckerTests'],
  'Button · .plain':['StateCards','文本、链接可用性和操作回调。','只响应文字热区。','不覆盖同一行中的其他操作，保留链接指针与键盘焦点。'],
  YilanActionStyle:['Components/YilanComponents','按钮角色、尺寸、标签和系统 Button 动作。','鼠标释放或键盘确认只触发一次。禁用时不调用。','默认键和取消键由外层指定。失焦时底色和文字一起恢复系统外观。主次按钮同高。'],
  YilanItemStyle:['Components/YilanComponents','当前选中状态、内缩量、圆角、是否圆形反馈与静止底色。','只绘制当前按钮的反馈，选中值由外部动作更新。','禁用优先于按下，按下优先于选中，选中优先于悬停。焦点和命中范围不随动画移动。'],
  YilanIconButton:['Components/YilanChoice','符号名称、可读名称、悬停提示、选中状态、热区与图标大小。','执行一次 action，不自行切换媒体。','首尾禁用时保留占位，辅助技术可读出名称和选中状态。'],
  YilanSegments:['Components/YilanChoice','唯一的选项值、Binding<Value>、本地化标题，可选图标与最小高度。','写回原始业务值。外部切换时立即更新选中段。','同名、排序变化和可选空值都能区分。键盘可切换，禁用不改值。紧凑模式允许使用系统本身的高度。'],
  YilanChoiceRow:['Components/YilanChoice','标题、可选图标、是否选中、行高与动作。','只触发 action。选择结果和菜单关闭由调用方决定。','勾选位始终占宽，标签不跳动。保留整行热区、朗读名称和选中提示。'],
  YilanToggleStyle:['Components/YilanInput','系统 Toggle 的标签、开关绑定和可用状态。','一次操作只更新一次绑定，不写偏好文件。','标签隐藏时也保留焦点与读屏名称。设置行使用 YilanSwitch 复用同一标题。'],
  YilanCheckboxStyle:['Components/YilanInput','系统 Toggle 配置和 compact 紧凑开关。','把勾选交给原始绑定，保留系统的混合值语义。','标题和方框都能操作。紧凑布局用于相框面板，禁用不丢选中值。'],
  YilanSearchField:['Components/YilanInput','Binding<String>、提示文案和使用位置，可传入窗口原有焦点绑定。','实时写回文本，提交交给外层 onSubmit，组件内不发起检索。','独立搜索框先清空再退出。目录和设置沿用窗口的 Esc 路由。分别保留 32、31、28 点高度与输入法选区。'],
  YilanPanel:['Components/YilanComponents','内容视图和圆角半径。','只承载内容并提供材质，不接管关闭、滚动或业务状态。','调高对比度或降低透明度时检查边缘。背景不截获按钮和拖动事件。'],
  YilanScrollView:['Components/YilanScrollView','内容视图，可选 Binding<ScrollPosition>。','有绑定时与调用方同步位置。未绑定时保留外层按 ID 定位。','网页预览中，滑块常态宽 3 px，悬停和拖动时宽 5 px，拖动热区保持 10 px。增强对比度时沿用系统样式。隐藏再显示后首尾仍可达。','YilanScrollTests'],
  YilanAlbumCover:['Components/YilanAlbumCover','当前目录的媒体列表、路径菜单是否展开。','封面只显示缩略图。打开菜单和跳转目录由标题按钮执行。','0 到 3 张都占 52 × 34 点。减弱动态时停用位移，悬停不产生第二个键盘焦点。'],
  SidebarPanel:['SidebarView','目录模型、侧栏显示方式和可用高度。内部用稳定 NodeID 表示节点。','箭头交给 onExplore，打开目录交给 onVisit。右键菜单、键盘焦点与当前目录分别处理。','窄栏深层能辨认当前行。加载时后续行不跳动。重试、路径跳转、拖放与目录键盘导航都要验证。','SidebarLayoutTests'],
  YilanSlider:['Components/YilanForm','本地化标题、Binding<Double> 和数值闭区间。','拖动或键盘微调写回数值，单位、舍入和保存由调用方决定。','读屏名称保留。禁用后再启用，原值不变。网页示例按 0.1 微调，原生接口不限步长。'],
  YilanMenuPicker:['Components/YilanChoice','本地化标题、选项值、Binding<Value>、标题映射和 inline。','内联和弹出共用一个值，写回选项本身。','默认嵌在 Menu 中，传 inline: false 可独立弹出。保留系统勾选、Esc 取消，以及可选值中的「跟随特效」。'],
  YilanProgress:['Components/YilanProgress','转圈可带任务名。进度线输入 Double 数值和总量。','只显示状态，不推进任务或改变总量。','进度限制在 0 到总量之间，非有限或总量无效时为 0。进度线不单独读屏，由外面和任务名一起读成一句。','YilanProgressTests']
}
function mountContract(api){
  const [name,input,output,verify,test=name==='Components/YilanInput'?'YilanInputTests':'YilanComponentsTests']=contracts[api]
  const code=document.querySelector('.demoCode')
  const region=document.createElement('section')
  region.className='contract'
  region.id='contract'
  region.hidden=true
  region.innerHTML='<dl></dl><div class="contractlinks"><a href="../app/Yilan/Views/'+name+'.swift">Swift 源码 ↗</a><a href="../app/YilanTests/'+test+'.swift">回归测试 ↗</a><a href="#colors">颜色规范 ↗</a><a href="../docs/components.md">组件规范 ↗</a></div>'
  if(api==='UpdateSheet'||api==='UpdateNoticeCard'){
    const link=region.querySelector('.contractlinks a:last-child')
    link.href='../app/Yilan/Update/UpdateChecker.swift'
    link.textContent='更新逻辑 ↗'
  }
  if(['TagCapsule','YilanWordmark','StackThumbnail','YilanTextField'].includes(api)){
    const link=region.querySelector('.contractlinks a:last-child')
    const target={TagCapsule:['../app/Yilan/Metadata/FinderTags.swift','访达标签'],YilanWordmark:['../app/Yilan/Views/Components/YilanWordmark.swift','字标源码'],StackThumbnail:['../app/Yilan/Views/DeleteConfirm.swift','删除确认'],YilanTextField:['../app/Yilan/Views/Components/YilanInput.swift','输入容器']}[api]
    link.href=target[0]
    link.textContent=target[1]+' ↗'
  }
  const dl=region.querySelector('dl')
  for(const [key,value] of [['输入',input],['输出',output],['替换检查',verify]]){
    const title=document.createElement('dt'),description=document.createElement('dd')
    title.textContent=key
    description.textContent=value
    dl.append(title,description)
  }
  code.after(region)
  const trigger=document.querySelector('#contractToggle')
  trigger.onclick=()=>{
    region.hidden=!region.hidden
    trigger.setAttribute('aria-expanded',!region.hidden)
    if(!region.hidden)region.scrollIntoView({block:'nearest'})
  }
  region.addEventListener('keydown',e=>{
    if(e.key==='Escape'){e.preventDefault();trigger.click();trigger.focus()}
  })
}

const wordmarkURL='../app/Yilan/Assets.xcassets/YilanWordmark.imageset/YilanWordmark.svg'
const markAt=height=>'<img class="brandGlyph" alt="一览" src="'+wordmarkURL+'" style="height:'+height+'px;width:'+height*2.36+'px">'
const brandIcon='<img class="sampleBrand" src="../app/Yilan/AppIcon.icon/Assets/Clear.png" alt="">'
function companionExample(k,dock,prints,screen){
  const modes=$('.variations')
  modes.classList.add('controlModes')
  const code=$('.demoCode pre')
  const pair=(input,action)=>{dock.innerHTML='<div class="pane companion">'+input+action+'</div>'}
  function variants(names,render,initial=0){
    modes.innerHTML=names.map(n=>'<button>'+ico('check')+n+'</button>').join('')
    const buttons=[...modes.children]
    buttons.forEach((b,i)=>b.onclick=()=>{
      buttons.forEach(t=>t.setAttribute('aria-pressed',String(t===b)))
      render(i)
      $('#copyCode').innerHTML=ico('copy')+'复制'
    })
    buttons[initial].click()
  }
  if(k===16){
    pair('<div class="search"><input type="text" placeholder="输入署名" aria-label="输入署名" aria-describedby="editReason" autocomplete="off"></div>','<button class="action primary">应用</button>')
    const field=dock.querySelector('input'),button=dock.querySelector('button')
    $('.announce').id='editReason'
    let saved='海岸漫游'
    function validate(){
      const invalid=Array.from(field.value.trim()).length>12
      field.setAttribute('aria-invalid',invalid)
      button.disabled=invalid||field.disabled||!field.value.trim()
      screen(field.disabled?'不可用 · 保留原值':invalid?'署名最多 12 个字':field.value.trim()?'回车应用 · Esc 恢复':'请输入署名')
    }
    field.oninput=e=>{if(!e.isComposing)validate()}
    field.oncompositionend=validate
    button.onclick=()=>{saved=field.value.trim();prints.dataset.caption=saved;screen('署名已更新')}
    field.onkeydown=e=>{
      if(e.isComposing)return
      if(e.key==='Enter')button.click()
      if(e.key==='Escape'){field.value=saved;validate()}
    }
    variants(['空值','已填写','超长','禁用'],i=>{
      field.disabled=i===3
      field.value=['',saved,'这是一段超过十二个字的示例署名',saved][i]
      validate()
    },1)
    return
  }
  if(k===17){
    variants(['常规','窄窗'],i=>mountNotice(dock,screen,i===1))
    return
  }
  if(k===18){
    pair('<span class="smallPrint" aria-hidden="true"></span>','<button class="action">试用删除确认</button>')
    const sample=dock.querySelector('.smallPrint'),trigger=dock.querySelector('button')
    trigger.onclick=()=>showSampleDialog('delete',trigger,screen)
    variants(['横图','竖向裁切','加载中'],i=>{
      sample.innerHTML=i===2?'':'<img alt="" src="'+window.exhibit[i===1?1:0].thumb+'">'
      sample.classList.toggle('portraitSample',i===1)
      trigger.disabled=i!==0
      screen(['DSC04137.JPG','竖向构图片段 · 居中填充','等待缩略图 · 保留尺寸'][i])
    })
    return
  }
  if(k===20){
    const show=mountTagSample(dock,screen,prints)
    variants(['可移除','只读','无色','禁用'],i=>{
      show(i)
      const sample=library[k][8]
      code.textContent=i===1?sample.replace(', onRemove: { remove(tag) }',''):
        i===2?'let tag = FinderTag(name: "海岸")\n'+sample:i===3?sample.replace('})','}).disabled(true)'):sample
    })
    return
  }
  dock.innerHTML='<div class="brandDemo"></div>'
  variants(['16 pt','22 pt','28 pt','English'],i=>{
    const size=[16,22,28,22][i]
    dock.querySelector('.brandDemo').innerHTML=brandIcon+(i===3?'<b>Yilan</b>':markAt(size))
    code.textContent='YilanWordmark(size: '+size+(i===3?', language: .english)':', language: .simplifiedChinese)')
    screen(i===3?'英文 · 系统文字':'简体中文 · '+size+' pt')
  },1)
}
