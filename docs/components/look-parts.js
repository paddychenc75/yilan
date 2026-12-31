// 分隔线、小标签、文字链接、圆形播放键、行内提示和下拉。只追加，不插到前面，旧链接的编号不变。
;(()=>{
  const group='小件与下拉', source='Components/YilanParts', test='YilanPartsTests'
  Object.assign(paths,{
    lkError:'M12 2a10 10 0 1 0 0 20 10 10 0 1 0 0-20M12 7v6m0 3v.1',
    lkWarn:'M12 3 2 20h20ZM12 9v5m0 3v.1',
    lkKeys:'M2 6h20v12H2zM6 10h.1M10 10h.1M14 10h.1M18 10h.1M8 14h8',
    lkTag:'M3 7q0-2 2-2h14q2 0 2 2v10q0 2-2 2H5q-2 0-2-2zM8 12h8',
    lkLine:'M3 12h18M3 5h10M3 19h14',
    lkNote:'M9 18V5l10-2v13M9 18a3 3 0 1 1-6 0 3 3 0 1 1 6 0M19 16a3 3 0 1 1-6 0 3 3 0 1 1 6 0'
  })
  const songs=[['跟随特效','窗边'],['窗边','轻钢琴与纸面轻触'],['海平线','钢琴、竖琴与空间回响'],['小路','木吉他与相纸声'],['周末散步','电钢琴与机械过片'],['最后一排','旧钢琴与片门声']]

  registerComponent({
    name:'下拉',api:'YilanDropdown',icon:'menuPick',group,source:'Components/YilanDropdown',test:'YilanDropdownTests',
    covers:['YilanDropdownAnchor','YilanDropdownStyle','YilanOptionList','YilanChoiceLabel'],
    terms:'下拉框 下拉菜单 选项列表 排序方式 缩放步长 照片配声 选择音乐 换一首 YilanDropdownAnchor YilanDropdownStyle YilanOptionList YilanChoiceLabel YilanOption',
    desc:'按钮写着现在的选项，点开是自己的面板和选项行，不弹系统菜单。',
    rules:'小号高 24、圆角 7，大号高 30、圆角 9、宽 142。列表和按钮右边对齐，离按钮 4。下面放不下往上开，上下都放不下就开在旁边。',
    interaction:'点开后用 ↑ ↓、Home、End 移动，回车或空格选定，Esc 或 Tab 关闭。点别处只关列表。',
    dims:'行高 34 / 48 · 最多 8 行 · 圆角 18',timing:'选定后马上写回',
    code:'YilanDropdown("排序方式", options: SortKey.allCases,\n    selection: $sort, size: .large()) { $0.title }',
    examples:[null,'YilanDropdown("缩放步长", options: steps, selection: $step) { $0.title }',
      'button.modifier(YilanDropdownAnchor(presented: $open,\n    options: { menu.rows }, selection: { menu.selected },\n    beside: true) { menu.pick($0) })',
      'YilanDropdown("相纸题注", options: captions, selection: $caption,\n    size: .large()) { $0.title }\n    .disabled(effect != .suspended)'],
    input:'读屏名称、选项、绑定和标题映射。YilanDropdownAnchor 把同一个列表接到别的按钮上。',
    output:'只在换了选项时写回。没换、按 Esc、点别处都不写。',
    check:'同一时间只开一个。在弹层里点开时，Esc 和点别处只关列表，外面的弹层还开着。右键菜单和屏幕顶上的菜单栏仍用系统的。',
    variants:['大号','小号','两行说明','不能点'],
    render(root,i,notify,compact){
      const sets=[demoSortKeys.map(k=>k.name),['常用档位','10 个百分点','25 个百分点','50 个百分点'],songs.map(s=>s[0]),['仅限悬影']]
      const titles=['排序方式','缩放步长','照片配声','相纸题注']
      let value=0, song=false
      root.innerHTML='<div class="lkRow"><span>'+titles[i]+'</span><button type="button" class="menuKey'+(i===1?'':' lkLarge')+'"'+(i===3?' disabled':'')+'><span></span>'+ico('carets')+'</button></div>'
      const button=root.querySelector('button')
      const rows=()=>i!==2?sets[i].map(text=>({text})):[
        ...songs.map(([text,detail])=>({text,detail})),
        ...(song?[{text:'海边的下午.mp3',detail:'你选的音乐',separated:true}]:[]),
        {text:song?'换一首':'选择音乐',icon:'lkNote',action:true,separated:!song}]
      const show=()=>{button.firstChild.textContent=rows()[value].text;button.setAttribute('aria-label',titles[i]+' · '+button.firstChild.textContent)}
      yilanDropdown(button,{label:titles[i],title:i===2?titles[i]:'',options:rows,selected:()=>value,minimum:i===2?264:0,choose(n){
        if(rows()[n].action){song=true;value=songs.length;notify('示例 · 已换成“海边的下午.mp3”')}
        else{value=n;notify(titles[i]+' · '+rows()[n].text)}
        show()
      }})
      show()
    }
  })

  registerComponent({
    name:'分隔线',api:'YilanDivider',icon:'lkLine',group,source,test,
    terms:'横线 竖线 分割线 Divider ToolbarDivider PanelSeparator',
    desc:'把列表的行、面板的分区和工具条里的几组按钮分开。',
    rules:'普通用白 12%，浮在照片上的控制条里用白 24%，提高对比度时都用白 38%。列表行之间的横线，左边和文字对齐，右边到头。',
    interaction:'只显示，不能点，读屏跳过。',dims:'横线粗 1 · 竖线 1 × 16',timing:'无',
    code:'YilanDivider()',examples:[null,'YilanDivider(axis: .vertical)','YilanDivider(axis: .vertical, overPhoto: true)'],
    input:'方向、是不是浮在照片上、竖线的长。',output:'没有事件。',check:'不用系统的 Divider，也不自己画 1 点高的方块。',
    variants:['横线','竖线','照片上'],
    render(root,i,notify,compact){
      root.innerHTML=i?'<div class="lkBar'+(i===2?' lkOver':'')+'">'+ico('photo')+'<i></i>'+ico('settings')+'<i></i>'+ico('info')+'</div>':
        '<div class="lkCard"><div>JPEG</div><hr><div>PNG</div>'+(compact?'':'<hr><div>HEIF</div>')+'</div>'
    }
  })

  registerComponent({
    name:'小标签',api:'YilanTag',icon:'lkTag',group,source,test,
    terms:'文件类型 版本号 新 相机预览图 正在看 PreviewTag PeekChip SettingsNewTag',
    desc:'一两个词的标记，写文件类型、版本号、“新”和提醒。筛选和照片标签不用它，那些是胶囊。',
    rules:'小号高 16、圆角 5、字 10.5，大号高 20、圆角 6、字 11.5，都是半粗。普通用白 14%，“新”用玉青，提醒用黄 16%。',
    interaction:'平时只显示。只有相机预览图和“正在看”两种能点，才有悬停。',dims:'高 16 / 20',timing:'无',
    code:'YilanTag(text: "RAW", width: 40)',examples:[null,'YilanTag(text: String(localized: "新"), tone: .new)','YilanTag(text: String(localized: "相机预览图"), tone: .warning)','YilanTag(text: "v0.9.0", size: .large)'],
    input:'文字、颜色、大小。上下要对齐时给固定宽。',output:'没有事件，能点的由外面包成按钮。',check:'文字不折行。版本号的数字等宽。',
    variants:['文件类型','新','提醒','大号'],
    render(root,i){
      root.innerHTML='<div class="lkTags">'+[['RAW','JPEG'],['新'],['相机预览图'],['v0.9.0','RAW · 24 次']][i].map(t=>'<span class="lkTag'+['',' lkNew',' lkWarn',' lkBig'][i]+'">'+t+'</span>').join('')+'</div>'
    }
  })

  registerComponent({
    name:'文字链接按钮',api:'YilanLinkButton',icon:'pointer',group,source,test,
    terms:'清除筛选 移出 清除已存署名 本组全部设为默认 链接',
    desc:'面板里次要的小动作。平时没有底，鼠标放上去才有。',
    rules:'字 12 中粗，高 24，左右 6，圆角 7。文字和旁边的内容对齐，底往外多出 6。空状态里不用它，用带底的按钮。',
    interaction:'点按执行。鼠标用普通箭头，和其他按钮一样。',dims:'高 24 · 圆角 7',timing:'反馈 120 ms',
    code:'YilanLinkButton(String(localized: "清除筛选")) { clearFilter() }',
    examples:[null,'YilanLinkButton(String(localized: "移出"), symbol: "minus") { remove() }','YilanLinkButton(String(localized: "清除筛选")) { }\n    .disabled(true)'],
    input:'文字、可选的图标和动作。',output:'每点一次执行一次。',check:'文字的左边和同一列的内容对齐，不因为有底而缩进。',
    variants:['清除筛选','带图标','不能点'],
    render(root,i,notify){
      root.innerHTML='<div class="lkCard lkPad"><button type="button" class="lkLink"'+(i===2?' disabled':'')+'>'+(i===1?'<b aria-hidden="true">−</b>移出':'清除筛选')+'</button></div>'
      root.querySelector('button').onclick=()=>notify(i===1?'示例 · 已移出':'示例 · 已清除筛选')
    }
  })

  registerComponent({
    name:'圆形播放键',api:'YilanPlayButton',icon:'slideshow',group,source,test,
    terms:'播放 暂停 视频控制条 放映条 从视频取一帧',
    desc:'视频控制条、放映条和从视频取一帧都用它。',
    rules:'主要的用玉青底。旁边已经有玉青主按钮时用白 19%，悬停 31%。播放三角往右偏 1，看起来才居中。',
    interaction:'点按在播放和暂停之间切换。',dims:'直径 36 · 图形 15',timing:'马上切换',
    code:'YilanPlayButton(playing: video.isPlaying, label: label) { video.togglePlay() }',
    examples:[null,'YilanPlayButton(playing: video.isPlaying, label: label, quiet: true) {\n    video.togglePlay()\n}'],
    input:'在不在播放、读屏名称、悬停说明和要不要用次要的底。',output:'每点一次执行一次，状态由外面传回来。',check:'快捷键、悬停说明和读屏的字由调用处给，三处说法一致。',
    variants:['主要','次要'],
    render(root,i,notify){
      let playing=false
      root.innerHTML='<button type="button" class="'+(i?'lkPlay':'roundKey')+'"></button>'
      const button=root.firstChild
      const show=()=>{button.innerHTML=ico(playing?'pauseShow':'run');button.classList.toggle('lkPaused',!playing);button.title=playing?'暂停':'播放';button.setAttribute('aria-label',button.title)}
      button.onclick=()=>{playing=!playing;show();notify(playing?'示例 · 正在播放':'示例 · 已暂停')}
      show()
    }
  })

  registerComponent({
    name:'行内提示',api:'YilanInlineNote',icon:'lkError',group,source,test,
    terms:'出错 提醒 说明 名字不合规 快捷键冲突 找不到文件夹',
    desc:'跟在出问题的那一项下面，说清哪里不对。',
    rules:'图标 12，间距 6，字 11.5，行高 16，可以折行。出错用红，提醒用黄，都一定带图标。说明用次要文字，图标可以没有。',
    interaction:'右边可以放一个按钮。',dims:'字 11.5 · 行高 16',timing:'出现时读屏读一遍',
    code:'YilanInlineNote(problem, tone: .error)',examples:[null,'YilanInlineNote(message, tone: .warning)','YilanInlineNote(hint, tone: .info(symbol: "keyboard"))'],
    input:'文字、种类和右边的内容。',output:'没有事件。',check:'出错的读屏先说“错误”。一直在那里的说明不打断读屏。',
    variants:['出错','提醒','说明'],
    render(root,i){
      root.innerHTML='<div class="lkCard lkPad"><p class="lkNote '+['lkBad','lkCare',''][i]+'">'+ico(['lkError','lkWarn','lkKeys'][i])+'<span>'+
        ['已经有这个名字了，换一个。','找不到这个文件夹，它所在的磁盘可能没有接上。','有些键会被系统先拿走，按了这里不会有反应。'][i]+'</span></p></div>'
    }
  })
})()
