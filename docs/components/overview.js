// 总览与单项文档共用 library、控件模板、交互色和图标。所有动作只改样例状态。
function overview(){
  document.body.classList.toggle('switchFallback',!('switch' in document.createElement('input')))
  const photos=[0,5,9,2,1,4,7,10,3,6]
  const image=(i,thumb=false)=>window.exhibit[photos[(i+photos.length)%photos.length]][thumb?'thumb':'src']
  const playBar='<div class="glass">'+transportButtons+'</div>'
  const cover=[1,-1,0].map((side,i)=>'<img data-image="'+(2-i)+'" alt="" src="'+image(2-i,true)+'" style="--side:'+side+'">').join('')
  const views=[
    '<button class="action primary">'+ico('photo')+'选取这一帧</button>',
    '<div class="glass"><button aria-pressed="false">'+ico('frame')+'相框</button><button aria-pressed="false">'+ico('slideshow')+'放映</button></div>',
    transport,
    '<div class="segs" role="radiogroup" aria-label="分组">'+rbuttons(['日','月','年'],1)+'</div>',
    choice('拍摄时间',true),
    flip('环境光'),
    captionOptions,
    searchField('查找文件夹','过滤文件夹','清空'),
    '<button class="action" aria-expanded="false" aria-controls="ovPanel">放映选项 '+ico('down','sm')+'</button><div class="pane ovFloat" id="ovPanel" hidden>'+playbackOptions+flip('循环播放')+'</div>',
    '<div class="nativeScroll" tabindex="0" role="region" aria-label="示例文件夹"></div>',
    '<button class="coverFlip" title="切换相册封面"><span class="stack">'+cover+'</span>海岸漫游 '+ico('chev','sm')+'</button>',
    '<div class="ovTree"><div class="row"><button aria-label="展开或收起旅行摄影" aria-expanded="true">'+ico('chev','sm')+'</button><button>'+ico('folder')+'旅行摄影</button></div><button class="branch">'+ico('folder')+'海岸漫游</button></div>',
    '<div class="controlPanel">'+opacityControl('ovRange',100)+'</div>',
    '<div class="controlPanel">'+formatRadio('format')+'</div>',
    '<div class="controlPanel"><div class="row"><button>推进 20%</button><span class="grow"></span><output>60%</output></div><progress value="60" max="100" aria-label="示例进度"></progress></div>',
    '<button class="action" id="tryUpdate">'+ico('info')+'查看更新说明</button>',
    '<div class="search"><input type="text" aria-label="照片署名" placeholder="输入署名"></div>',
    '<button class="action">'+ico('noticeRing')+'显示提醒卡</button>',
    '<button class="ovPreviewButton" aria-label="预览删除确认"><span class="smallPrint"><img alt="" src="'+image(0,true)+'"></span>'+ico('chev','sm')+'</button>',
    '<button class="ovMark" aria-label="切换品牌字标大小">'+brandIcon+markAt(16)+'</button>',
    '<div class="tagSample"></div>'
  ]
  $('main').innerHTML=`<div class="lib overview">
    <div class="ovTitle row"><h2>组件总览</h2><small id="ovCount" aria-live="polite">${library.length} 个组件</small><label class="search ovFind">${ico('search')}<input type="search" id="find" placeholder="查找组件" aria-label="查找组件"><kbd>/</kbd></label><span class="grow"></span>
      <div class="segs" role="radiogroup" aria-label="模拟状态">${rbuttons(['交互','悬停','按下','焦点','禁用'])}</div>
      ${flip('减弱动态',false,'tick')}<button class="ghost" id="ovReset">重置</button></div>
    <section class="ovStage" aria-label="效果模拟">
      <div class="ovText"><div class="sub">${ico('ways')} 效果模拟 <span id="ovDate"></span></div>
        <strong id="ovName"></strong><div role="status" id="ovMessage"></div>
        <a href="#blocks">查看组合区块 ↓</a>
      </div>
      <div class="prints" aria-hidden="true"><img alt=""><img alt=""><img alt=""></div>
      <div class="ovRight"><div class="ovFX"><div class="glass"><button aria-haspopup="menu" aria-expanded="false" aria-controls="fxChoices" title="切换预览特效"></button></div><div id="fxChoices" class="pane" role="menu" aria-label="特效" hidden></div></div>${playBar}<output></output></div>
    </section>
    <div class="ovCards" data-state="live">${library.map(([name,api],i)=>`<section class="ovCard" aria-label="${name}">
      <a href="#component/${i}" title="查看 ${api}"><span>${String(i+1).padStart(2,'0')}</span>${name}${ico('chev','sm')}</a>
      <div class="ovSample">${views[i] ?? '<div class="partPreview"></div>'}</div></section>`).join('')}</div>
    <div id="emptyGallery" hidden>未找到组件，换个名称或 Swift 类型试试。</div></div>`
  const stage=$('.ovStage'), prints=stage.querySelector('.prints'),cards=$('.ovCards')
  const samples=[...cards.querySelectorAll('.ovSample')]
  const elem=(i,s='button')=>samples[i].querySelector(s)
  const all=(i,s='button')=>[...samples[i].querySelectorAll(s)]
  const msg=text=>$('#ovMessage').textContent=text
  const disposeParts=[]
  for (const [i,part] of registeredParts) {
    const dispose=part.render(elem(i,'.partPreview'),0,msg,true)
    if(typeof dispose==='function')disposeParts.push(dispose)
  }
  const find=$('#find')
  find.oninput=()=>{
    let count=0
    samples.forEach((node,i)=>{
      const show=matchesComponent(i,find.value)
      node.closest('.ovCard').hidden=!show
      if(show)count++
    })
    $('#emptyGallery').hidden=count!==0
    $('#ovCount').textContent=find.value.trim()?count+' / '+library.length+' 个组件':library.length+' 个组件'
  }
  find.onkeydown=e=>{
    if(e.isComposing)return
    if(e.key==='Escape'){e.preventDefault();find.value='';find.oninput()}
    if(e.key==='Enter')cards.querySelector('.ovCard:not([hidden]) a')?.click()
  }
  document.onkeydown=e=>{
    if(e.key==='/'&&!e.isComposing&&!e.metaKey&&!e.ctrlKey&&!e.target.closest('input,textarea,dialog,[contenteditable]')){
      e.preventDefault();find.select()
    }
  }
  const bar=[...stage.querySelectorAll('.ovRight>.glass button')],tools=all(1)
  const playback=[bar,all(2)]
  const pref=matchMedia('(prefers-reduced-motion:reduce)')
  const reduce=$('.ovTitle input[type=checkbox]')
  const search=elem(7,'input'), list=elem(9,'.nativeScroll'), panel=$('#ovPanel')
  const format=()=>elem(13,'input:checked').value
  const caption=()=>'DSC0'+(4137+index)+'.'+(format()==='JPEG'?'JPG':'PNG')
  let index=0, timer, grouping=1, byTime=true
  function refresh(){
    const date=['2026','06',String(index+1).padStart(2,'0')]
    $('#ovDate').textContent=date.slice(0,3-grouping).join(' / ')
    $('#ovName').textContent=scrollNames[index]
    $('.ovRight output').textContent=String(index+1).padStart(2,'0')+' / '+photos.length
    const labels=all(6,'input')
    prints.dataset.caption=[labels[0].checked?caption():'',labels[1].checked?'00:'+String(index*3).padStart(2,'0'):'',elem(16,'input').value.trim()].filter(Boolean).join('  ')
    stage.style.setProperty('--scenery','url("'+new URL(image(index,true),document.baseURI).href+'")')
    ;[...prints.children].forEach((img,j)=>{img.src=image(index+[-1,1,0][j])})
    for(const buttons of playback)showTransport(buttons,index,photos.length,timer)
    tools[1].setAttribute('aria-pressed',!!timer)
    tools[1].innerHTML=ico(timer?'pauseShow':'slideshow')+(timer?'暂停':'放映')
    list.querySelectorAll('button').forEach(b=>b.setAttribute('aria-current',Number(b.dataset.photo)===index))
  }
  function seek(i){
    elem(0).disabled=false
    index=(i+photos.length)%photos.length
    refresh()
    msg(caption()+'　·　'+(timer?'正在放映':'预览中'))
  }
  function stop(){clearInterval(timer);timer=null}
  function toggle(){
    if(timer){stop();refresh();msg('已暂停');return}
    if(index===photos.length-1)seek(0)
    timer=setInterval(()=>{
      if(index===photos.length-1&&!panel.querySelector('input').checked){stop();refresh();msg('放映结束');return}
      seek(index+1)
    },3000)
    refresh();msg('正在放映 · 每张 3 秒')
  }
  function drawList(){
    const entries=scrollNames.map((name,id)=>({name,id})).filter(f=>f.name.includes(search.value.trim()))
    if(!byTime)entries.sort((a,b)=>a.name.localeCompare(b.name,'zh-CN'))
    list.innerHTML=entries.map(({name,id})=>'<button data-photo="'+id+'" aria-current="'+(index===id)+'">'+ico('folder')+name+'</button>').join('')
    list.scrollTop=0
    return entries.length
  }
  function showPanel(v,focus=true){
    panel.hidden=!v;elem(8).setAttribute('aria-expanded',v)
    if(focus)(v?panel.querySelector('button'):elem(8)).focus({preventScroll:true})
  }
  const focusTargets=['.action','button','.icon:nth-child(2)','.segs .sel','.pick','input','input','.search','.action','.nativeScroll','.coverFlip','button','input','input:checked','button','button','.search','button','button','button','[data-tag-remove],[data-tag-reset]']
  bindSegments($('.ovTitle .segs'),mode=>{
    cards.dataset.state=['live','hover','pressed','focus','disabled'][mode]
    showPanel(false,false)
    $('.previewNotice')?.remove()
    if(mode)stop()
    refresh()
    samples.forEach((view,i)=>{
      view.inert=mode!==0
      view.querySelector('.simulated')?.classList.remove('simulated','keyFocus')
      if(mode){
        const target=registeredParts.has(i)
          ? view.querySelector('button:enabled,input:enabled,select:enabled,[tabindex="0"]') || view.querySelector('.partPreview > *')
          : elem(i,focusTargets[i])
        target.classList.add('simulated')
        if(mode===3)target.classList.add('keyFocus')
      }
    })
    msg(['直接操作下方组件，预览变化','悬停预览 · 指针移入时的反馈','按下预览 · 保持当前值','焦点预览 · 切回交互后用 Tab 体验','禁用预览 · 保留当前值，停止响应'][mode])
  })
  reduce.checked=pref.matches
  reduce.onchange=()=>document.body.classList.toggle('still',reduce.checked)
  reduce.onchange()
  effectPicker($('.ovFX'),effectNames,i=>{prints.dataset.effect=i})
  $('#ovReset').onclick=()=>{stop();disposeParts.forEach(fn=>fn());overview();refreshSegments();$('#ovReset').focus({preventScroll:true})}
  elem(0).onclick=()=>{stop();refresh();msg('已选取 '+caption()+' · 仅模拟');elem(0).disabled=true;bar[1].focus({preventScroll:true})}
  tools[0].onclick=()=>{
    const on=prints.classList.toggle('framed')
    tools[0].setAttribute('aria-pressed',on)
    msg(on?'已加相框':'已收起相框')
  }
  tools[1].onclick=toggle
  for(const [back,play,next] of playback){
    back.onclick=()=>seek(index-1);play.onclick=toggle;next.onclick=()=>seek(index+1)
  }
  bindSegments(elem(3,'.segs'),i=>{grouping=i;refresh();msg('按'+'日月年'[i]+'分组')})
  elem(4).onclick=()=>{
    byTime=!byTime;setChoice(elem(4),byTime)
    drawList();msg('文件夹按'+(byTime?'拍摄时间':'名称')+'排序')
  }
  elem(5,'input').onchange=e=>{stage.classList.toggle('noLight',!e.target.checked);msg(e.target.checked?'环境光已开启':'环境光已关闭')}
  for(const input of all(6,'input'))input.onchange=()=>{refresh();msg('照片标注已更新')}
  bindSearch(elem(7,'.search'),()=>msg('滚动区域 · '+drawList()+' 个文件夹'))
  elem(8).onclick=()=>showPanel(panel.hidden)
  panel.querySelector('button').onclick=()=>showPanel(false)
  panel.onkeydown=e=>{if(e.key==='Escape')showPanel(false)}
  samples[8].onfocusout=e=>{if(!samples[8].contains(e.relatedTarget))showPanel(false,false)}
  $('.overview').onpointerdown=e=>{if(!samples[8].contains(e.target))showPanel(false,false)}
  list.onclick=e=>{const b=e.target.closest('button');if(b)seek(+b.dataset.photo)}
  elem(10).onclick=()=>{
    const stack=elem(10,'.stack');stack.prepend(stack.lastElementChild)
    ;[...stack.children].forEach((img,i)=>img.style.setProperty('--side',[1,-1,0][i]))
    seek(Number(stack.lastElementChild.dataset.image))
  }
  const [arrow,parent,child]=all(11)
  arrow.onclick=()=>{child.hidden=!child.hidden;arrow.setAttribute('aria-expanded',!child.hidden)}
  parent.onclick=()=>seek(0);child.onclick=()=>seek(8)
  bindOpacity(elem(12,'input'),prints,(value,formatted)=>msg('相纸不透明度 · '+formatted))
  for(const input of all(13,'input'))input.onchange=()=>{refresh();msg('输出预览 · '+caption())}
  elem(14).onclick=()=>{
    const p=elem(14,'progress')
    p.value=p.value===100?0:p.value+20;elem(14,'output').value=p.value+'%'
    elem(14).textContent=p.value===100?'重置进度':'推进 20%'
    msg(p.value===100?'模拟完成 · 未写入文件':'模拟进度 · '+p.value+'%')
  }
  const credit=elem(16,'input')
  credit.oninput=()=>{refresh();msg(credit.value.trim()?'已预览署名':'已清除署名')}
  credit.onkeydown=e=>{if(!e.isComposing&&e.key==='Escape'){credit.value='';credit.oninput()}}
  elem(17).onclick=()=>{
    stop();refresh()
    let popup=$('.previewNotice')
    if(popup){popup.remove();return}
    popup=document.createElement('div')
    popup.className='previewNotice'
    stage.append(popup)
    mountNotice(popup,msg,false)
    popup.querySelector('[data-close]').addEventListener('click',()=>{popup.remove();elem(17).focus()})
    popup.onkeydown=e=>{if(e.key==='Escape'){popup.remove();elem(17).focus()}}
    popup.querySelector('[data-dialog]').focus()
  }
  elem(18).onclick=()=>{stop();refresh();showSampleDialog('delete',elem(18),msg)}
  mountTagSample(elem(20,'.tagSample'),msg)(0)
  let wordSize=0
  elem(19).onclick=()=>{
    wordSize=(wordSize+1)%3
    const size=[16,22,28][wordSize]
    elem(19).innerHTML=brandIcon+markAt(size)
    msg('字标高度 · '+size+' pt')
  }
  for(const input of document.querySelectorAll(".overview input"))input.autocomplete="off"
  elem(15).onclick=()=>{stop();refresh();showSampleDialog('update',elem(15),msg)}
  window.onpagehide=stop
  window.onpageshow=e=>{if(e.persisted)refresh()}
  refresh()
  msg('直接操作下方组件，预览变化')
}

// 效果选择器保留已选项，临时预览和提交分开。
function effectPicker(root,choices,preview){
  const trigger=root.querySelector('button'),menu=root.querySelector('[role=menu]')
  let selected=0, cursor=0
  Object.assign(paths,{
    noFX:'M3 6Q3 4 5 4H19Q21 4 21 6V18Q21 20 19 20H5Q3 20 3 18ZM3 16L8 11L12 15L16 10L21 15M14 8H14.5',
    hallFX:'M2 6Q12 2 22 6V19Q12 15 2 19ZM8 5V17M16 5V17',
    hangFX:'M6 2V7M18 2V7M3 7H21V20H3ZM6 15L10 11L14 16L16 14L18 16',
    cameraFX:'M2 8Q2 6 4 6H8L10 3H14L16 6H20Q22 6 22 8V18Q22 20 20 20H4Q2 20 2 18ZM16 13A4 4 0 1 1 8 13A4 4 0 1 1 16 13M18 9H19',
    filmFX:'M3 3H21V21H3ZM7 3V21M17 3V21M3 9H7M3 15H7M17 9H21M17 15H21M7 12H17'
  })
  const symbol=i=>ico(['noFX','hallFX','hangFX','cameraFX','filmFX'][i])
  menu.innerHTML=choices.map((label,i)=>'<button role="menuitemradio" tabindex="-1">'+symbol(i)+label+'<span class="grow"></span>'+ico('check')+'</button>').join('')
  const items=[...menu.children]
  function display(i){
    cursor=i
    items.forEach((b,k)=>b.classList.toggle('current',k===i))
    preview(i)
  }
  function commit(i){
    selected=i
    trigger.innerHTML=symbol(i)+'<span>'+choices[i]+'</span>'+ico('down','sm')
    trigger.setAttribute('aria-label','预览特效，'+choices[i])
    items.forEach((b,k)=>b.setAttribute('aria-checked',i===k))
    display(i)
  }
  function close(focus=true){
    if(menu.hidden)return
    menu.hidden=true
    trigger.setAttribute('aria-expanded','false')
    display(selected)
    if(focus)trigger.focus({preventScroll:true})
  }
  function open(i){
    $('.previewNotice')?.remove()
    menu.hidden=false
    trigger.setAttribute('aria-expanded','true')
    items[i].focus({preventScroll:true})
    display(i)
  }
  trigger.onclick=()=>menu.hidden?open(selected):close()
  trigger.onkeydown=e=>{
    if(!['ArrowDown','ArrowUp'].includes(e.key))return
    e.preventDefault();open(e.key==='ArrowDown'?0:items.length-1)
  }
  items.forEach((b,i)=>{
    b.onpointerenter=()=>display(i)
    b.onclick=()=>{commit(i);close()}
  })
  menu.onpointerleave=()=>display(selected)
  menu.onkeydown=e=>{
    if(e.key==='Tab'){close();return}
    if(e.key==='Escape'){e.preventDefault();close();return}
    if(e.key==='Enter'||e.key===' '){e.preventDefault();commit(cursor);close();return}
    const n=items.length
    const dest={Home:0,End:n-1,ArrowDown:(cursor+1)%n,ArrowUp:(cursor+n-1)%n}[e.key]
    if(dest!=null){e.preventDefault();open(dest)}
  }
  root.onfocusout=e=>{if(!root.contains(e.relatedTarget))close(false)}
  const dismiss=e=>{if(!root.contains(e.target))close(false)}
  root.closest('.overview').addEventListener('pointerdown',dismiss)
  commit(0)
}
