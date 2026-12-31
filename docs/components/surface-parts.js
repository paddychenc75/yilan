// 弹出面板、提示卡、确认框、提示条和关闭键的外壳。示例只改变页面内的状态。
;(()=>{
  const group='面板与提示'
  const closeKey='<button type="button" class="sfClose" aria-label="关闭" title="关闭">'+ico('x')+'</button>'
  const button=(label,style='')=>'<button type="button" class="action '+style+'">'+label+'</button>'

  // 关掉以后留一个按钮把示例找回来
  function closable(root,selector,notify,label){
    const card=root.querySelector(selector)
    const again=document.createElement('button')
    again.type='button';again.className='action sfAgain';again.textContent='重新打开';again.hidden=true
    root.append(again)
    const close=()=>{card.hidden=true;again.hidden=false;again.focus({preventScroll:true});notify('已关闭'+label)}
    again.onclick=()=>{again.hidden=true;card.hidden=false;card.querySelector('button')?.focus({preventScroll:true});notify('已打开'+label)}
    root.querySelectorAll('[data-close],.sfClose').forEach(b=>b.onclick=close)
    card.onkeydown=e=>{if(e.key==='Escape'){e.stopPropagation();close()}}
    return close
  }

  registerComponent({
    name:'弹出面板',api:'YilanPopoverSurface',icon:'panel',group,source:'Components/YilanPopover',test:'LookUsageTests',
    covers:['YilanPopoverBackdrop','YilanPopoverHeader','YilanPopoverSection','YilanSegmentTrack','YilanSegmentThumb'],
    terms:'筛选 排序 特效 放映选项 缩放 标签 相机预览图 拍摄参数 深底 箭头 标题行 分区 YilanPopoverBackdrop YilanPopoverHeader YilanPopoverSection YilanSegmentTrack YilanSegmentThumb',
    desc:'工具栏按钮打开的面板都用同一种深底。画在窗口里的用 YilanPopoverSurface，系统弹窗的内容用 YilanPopoverBackdrop。',
    rules:'标题 14 号半粗，分区小标题 13 号半粗，说明用次要文字。单选用玉青实底，多选用玉青描边。',
    interaction:'点选项切换，点关闭键或按 Esc 收起，再点「重新打开」。',
    dims:'圆角 18 · 底 #26292A 95%',timing:'反馈 120 ms',
    code:'content\n    .modifier(YilanPopoverSurface(tip: tip))',
    input:'箭头位置 tip，不给就没有箭头。系统弹窗自带箭头，不用传。',
    output:'只负责底色、描边和阴影。关闭、滚动和焦点由外层处理。',
    check:'减少透明度或增强对比度时换成纯实底。面板被窗口边挤开时，箭头仍指着按钮。',
    variants:['筛选','系统弹窗'],
    examples:[null,'content\n    .modifier(YilanPopoverBackdrop())'],
    render(root,i,notify,compact){
      const seg=(names,on)=>'<div class="sfSegs" role="group">'+names.map((n,k)=>'<button type="button" aria-pressed="'+(k===on)+'">'+n+'</button>').join('')+'</div>'
      root.innerHTML=i?
        '<div class="sfPanel sfSmall" role="group" aria-label="标签"><div class="sfHead"><b>标签</b><small>已有 1 个</small></div>'+
          ['红色','橙色','黄色'].map((n,k)=>'<label class="opt tick"><input type="checkbox" '+(k?'':'checked')+'><i style="--dot:'+Object.values(finderPalette)[k]+'"></i>'+n+'<kbd>⌃'+(k+1)+'</kbd></label>').join('')+'</div>':
        '<div class="sfPanel'+(compact?' sfSmall':'')+'" role="group" aria-label="筛选"><div class="sfHead"><b>筛选</b><small>'+(compact?'':'符合 12 个 · 共 48 个')+'</small>'+closeKey+'</div>'+
          '<strong>类型</strong>'+seg(['全部','照片','视频'],1)+
          (compact?'':'<strong>格式</strong><div class="sfPicks"><button type="button" aria-pressed="true">JPEG</button><button type="button" aria-pressed="false">RAW</button><button type="button" aria-pressed="true">HEIC</button></div>')+'</div>'
      root.querySelectorAll('.sfSegs button').forEach(b=>b.onclick=()=>{
        root.querySelectorAll('.sfSegs button').forEach(o=>o.setAttribute('aria-pressed',String(o===b)))
        notify('类型 · '+b.textContent)
      })
      root.querySelectorAll('.sfPicks button').forEach(b=>b.onclick=()=>{
        const on=b.getAttribute('aria-pressed')!=='true'
        b.setAttribute('aria-pressed',String(on));notify((on?'已选 ':'已取消 ')+b.textContent)
      })
      if(!i)closable(root,'.sfPanel',notify,'筛选')
    }
  })

  registerComponent({
    name:'提示卡',api:'YilanNotice',icon:'noticeRing',group,source:'Components/YilanNotice',test:'CameraPreviewHintTests',
    covers:['YilanNoticeIcon'],
    terms:'顶部提示 首次说明 相机预览图 知道了 YilanNoticeIcon',
    desc:'第一次遇到某件事时，在顶部说明一次。底和圆角同弹出面板。',
    rules:'左边图标块 34，标题 13 号半粗，说明 12 号。只有「知道了」一个动作时不再放关闭键。',
    interaction:'点按钮或关闭键收起，再点「重新打开」。',
    dims:'圆角 18 · 图标块 34',timing:'由外层决定',
    code:'YilanNotice(symbol: "eye", tint: Theme.yellow, title: title) {\n    message\n} actions: {\n    Button("知道了", action: dismiss)\n}',
    input:'图标、标题、说明、按钮，可选的关闭动作。',
    output:'按钮和关闭键各自执行传入的动作，组件不记录是否看过。',
    check:'说明折行时卡片变高，关闭键不压标题。系统减少透明度时换成实底。',
    variants:['只有知道了','带关闭键'],
    render(root,i,notify,compact){
      root.innerHTML='<div class="sfNotice" role="group" aria-label="提示"><span class="sfMark">'+ico(i?'download':'info')+'</span><div><b>'+(i?'有新版本':'正在显示相机预览图')+'</b>'+
        (compact?'':'<p>'+(i?'可以先看看改了什么，再决定要不要下载。':'macOS 还不支持这台相机的 RAW，这里先显示相机自带的预览图。')+'</p>')+
        '<button type="button" class="action primary" data-close>'+(i?'查看更新说明':'知道了')+'</button></div>'+(i?closeKey:'')+'</div>'
      closable(root,'.sfNotice',notify,'提示')
    }
  })

  registerComponent({
    name:'确认框',api:'YilanDialog',icon:'dialogBox',group,source:'Components/YilanDialog',test:'NewFolderTests',
    covers:['YilanDim','YilanDialogCard','YilanDialogLead','YilanDialogHead','YilanDialogBox','YilanDialogList','YilanDialogFile','YilanDialogHint','YilanDialogActions','YilanWorkDialog','YilanProgressBar','YilanPhotoFrame'],
    terms:'提示框 压暗 模态 警告 移到废纸篓 新建文件夹 批量结果 清单 资料框 正在导出 停止 格式 快捷键 YilanDim YilanDialogCard YilanDialogLead YilanDialogHead YilanDialogBox YilanDialogList YilanDialogFile YilanDialogHint YilanDialogActions YilanWorkDialog',
    desc:'需要先回答才能继续时，压暗后面的画面，在中间放一个框。左边是照片或图标，右边是标题和说明。',
    rules:'宽 400，四边 18，窗口窄时左右各留 16。标题 14 号半粗，说明 12 号，都靠左。清单和补充说明放进资料框。按钮靠右，高 32，次要的在左、主要的在右。',
    interaction:'点任意按钮收起。只有“好”的框，回车和 Esc 都等于“好”；有“取消”的框，Esc 等于“取消”。',
    dims:'宽 400 · 圆角 18 · 压暗 38%',timing:'等待框 0.5 秒后出现',
    code:'YilanDialog(escape: onDone) {\n    YilanDialogHead(.warning) {\n        Text(title).yilanDialogTitle()\n        Text(message).yilanDialogMessage()\n    }\n    YilanDialogList(items: rows) { YilanDialogFile(name: $0.name, detail: $0.reason) }\n    YilanDialogActions { okButton }\n}',
    input:'左边放照片、叠片、图标、警告或转圈，只有“好”的框再给 escape。',
    output:'按钮执行调用处的动作。点压暗的地方不关框，也不会点到后面。',
    check:'读屏当成模态框。标题折行时完整显示，清单超过 5 行在框里滚动。',
    variants:['确认','提示','进度'],
    examples:['YilanDialog {\n    YilanDialogHead(.item(item)) {\n        Text(title).yilanDialogTitle()\n        Text(message).yilanDialogMessage()\n    }\n    YilanDialogActions { cancelButton; trashButton }\n}',null,'YilanWorkDialog(title: title, detail: detail, progress: (done, total),\n    photo: photo, file: name, stop: "停止", onStop: stop)'],
    render(root,i,notify){
      const photo='<img alt="" src="'+window.exhibit[0].thumb+'">',label=['确认框','提示框','进度框'][i]
      root.innerHTML='<div class="sfDialog" role="group" aria-label="'+label+'">'+[
        '<div class="sfHead">'+photo+'<div><b>将“DSC04137.JPG”移到废纸篓？</b><p>可以在废纸篓里恢复。</p></div></div>',
        '<div class="sfHead"><span class="sfWarn sfAlert">'+ico('mpWarn')+'</span><div><b>2 个文件没有移动</b><p>其余 9 个已移动。</p></div></div>'+
          '<div class="sfBox"><span>海岸.jpg<small>没有权限</small></span><span>灯塔.jpg<small>没有权限</small></span></div>',
        '<div class="sfHead">'+photo+'<div><b class="sfTitle">正在导出副本…<small>2 / 4</small></b><div class="sfTrack" role="progressbar" aria-label="正在导出副本" aria-valuemin="0" aria-valuemax="4" aria-valuenow="2"><i style="width:50%"></i></div><p>停下来的话，已导出的会保留。</p></div></div>'
        ][i]+'<div class="sfActions">'+[button('取消')+button('移到废纸篓','warn'),button('好','primary'),button('停止')][i]+'</div></div>'
      const close=closable(root,'.sfDialog',notify,label)
      root.querySelectorAll('.sfActions button').forEach(b=>b.onclick=close)
    }
  })

  registerComponent({
    name:'提示条',api:'YilanToastBar',icon:'mpToast',group,source:'Components/YilanToast',test:'ToastActionTests',
    covers:['YilanToastSurface','YilanToastAction','YilanToastSpinner'],
    terms:'底部提示 标签提示 找下一个文件夹 解码 核对 复制 撤销 停止 YilanToastSurface YilanToastAction YilanToastSpinner',
    desc:'操作结果和进行中的任务都用这一种外壳。文字和进度由调用处放进去。',
    rules:'一行高 34、字号 12、左右各 16。右边带按钮时只留 4，按钮高 26。折成两行时高 50，按钮在右边上下居中。警告条用实底。',
    interaction:'点「撤销」或「停止」查看反馈。',
    dims:'高 34 · 按钮高 26',timing:'停留时间由外层决定',
    code:'YilanToastBar(trailing: 4) {\n    Text("已移动 3 张照片")\n    YilanToastAction(title: "撤销", shortcut: "⌘Z", action: undo)\n}',
    input:'右边距、是否实底和一行内容。',
    output:'只画外壳。按钮执行传入的动作，鼠标停在上面或键盘焦点在按钮上时不消失。',
    check:'宽度跟着内容走，放不下时先截文字，按钮始终完整。压在亮照片上也看得清。',
    variants:['带按钮','进行中','警告'],
    examples:[null,'YilanToastBar {\n    YilanToastSpinner()\n    Text("正在找下一个文件夹…")\n}','content\n    .modifier(YilanToastSurface(solid: true))'],
    render(root,i,notify){
      root.innerHTML=[
        '<div class="sfToast sfWithKey">'+ico('check')+'<span>已移动 3 张</span><button type="button">撤销<small>⌘Z</small></button></div>',
        '<div class="sfToast"><i class="fbSpinner" aria-hidden="true"></i><span>正在找下一个文件夹…</span></div>',
        '<div class="sfToast sfSolid">'+ico('mpWarn')+'<span>这个文件已锁定，没有删除。</span></div>'
      ][i]
      const key=root.querySelector('button')
      if(key)key.onclick=()=>notify('已撤销 · 仅示例')
    }
  })

  registerComponent({
    name:'关闭键',api:'YilanCloseButton',icon:'x',group,source:'Components/YilanChoice',test:'YilanComponentsTests',
    covers:['YilanClearButton'],
    terms:'关闭 清除 小叉 清空 移除 YilanClearButton 信息面板 短片窗口',
    desc:'面板右上角的关闭键都用这一个。筛选条件、标签里的小叉用 YilanClearButton。',
    rules:'关闭键圆形 24，图形 13，平时没有底。小叉画出来 16，能点 24，平时浅底，悬停和按下时变亮。',
    interaction:'点小叉清掉条件，点关闭键查看反馈。',
    dims:'24 · 小叉 16，能点 24',timing:'反馈 120 ms',
    code:'YilanCloseButton(action: close)',
    input:'读屏名称、悬停提示和动作。小叉另可指定大小、能点的范围和颜色。',
    output:'只触发传入的动作，不自己收起面板。',
    check:'读屏念得出要关掉或清掉的是什么。Esc 由外层处理。',
    variants:['关闭','清除条件'],
    examples:[null,'YilanClearButton(label: "清除筛选", action: clear)'],
    render(root,i,notify){
      root.innerHTML=i?'<span class="sfChip">四星及以上<button type="button" class="sfClear" aria-label="清除筛选"><i>'+ico('x')+'</i></button></span>':closeKey
      root.querySelector('button').onclick=()=>notify(i?'已清除筛选 · 仅示例':'已点关闭 · 仅示例')
    }
  })
})()
