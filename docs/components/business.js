// 组件文档中的业务示例。仅操作样例数据，不读取本机目录。
function businessExample(k,studio,dock,screen){
  const variants=studio.closest('.libbody').querySelector('.variations')
  const hero=studio.querySelector('.prints')||document.createElement('div')
  if(!hero.parentElement)studio.prepend(hero)
  hero.className='yhHero'
  hero.setAttribute('aria-hidden','true')
  studio.classList.add('yhStudio')
  variants.classList.add('yhStates')
  const url=i=>window.exhibit[i].src
  const blank='../app/Yilan/Assets.xcassets/VacantFolder.imageset/VacantFolder.svg'
  const style=document.createElement('style')
  style.textContent=`
  .yhStudio .yhHero{position:absolute;left:20%;top:50%;transform:translate(-50%,-50%);pointer-events:none}
  .yhStudio .dock{width:56%;margin-left:39%}
  .yhStudio .dock:has(.yhTitle){top:-10px}
  .yhStudio .yhTitle{gap:6px;height:38px;padding:0 9px;border-radius:11px;font-size:16px;font-weight:600}
  .yhStudio .yhTitle:hover,.yhStudio .yhTitle[aria-expanded=true]{background:#ffffff16}
  .yhStudio .yhTitle:active{background:#ffffff24}
  .yhStudio .yhTitle[aria-expanded=true] svg{transform:rotate(180deg)}
  .yhStudio .yhTitle svg{transition:transform var(--yl-coverCollapseDuration) ease-out}
  .yhStudio[data-bg="2"] .yhTitle:hover,.yhStudio[data-bg="2"] .yhTitle[aria-expanded=true]{background:#102c2313}
  :is(.yhStudio,.yhStates) .yhCover{position:relative;width:52em;height:34em;font-size:1px;flex:none;display:block;isolation:isolate}
  .yhStudio .yhHero .yhCover{font-size:4.35px}
  :is(.yhStudio,.yhStates) .yhCover img{position:absolute;width:39em;height:26.2em;top:3.9em;left:6.5em;object-fit:cover;border-radius:4em;box-shadow:0 3.4em 4em #0006;outline:.85em solid #fffd;outline-offset:-.85em;transition:transform var(--yl-coverCollapseDuration) ease-out;pointer-events:none}
  :is(.yhStudio,.yhStates) .yhCover .emptyCover{inset:0;width:100%;height:100%;object-fit:contain;border-radius:0;box-shadow:none;outline:none}
  :is(.yhStudio,.yhStates) .yhRear{transform:translate(calc(var(--side) * 4em),-1em) rotate(calc(var(--side) * 9deg))}
  :is(.yhStudio,.yhStates) .yhFront{transform:translateY(2em)}
  .yhStudio:has(.yhTitle[aria-expanded=true]) .announce{visibility:hidden}
  body:not(.still) .yhStudio:has(.yhTitle[aria-expanded=true],.yhTitle .yhCover:hover) .emptyCover{filter:brightness(1.08)}
  .still .yhStudio:has(.yhTitle[aria-expanded=true],.yhTitle .yhCover:hover) .yhCover{filter:brightness(1.08)}
  @media(prefers-reduced-motion:no-preference){
    body:not(.still) .yhStudio:has(.yhTitle[aria-expanded=true],.yhTitle .yhCover:hover) .yhCover img{transition-duration:var(--yl-coverExpandDuration)}
    body:not(.still) .yhStudio:has(.yhTitle[aria-expanded=true],.yhTitle .yhCover:hover) .yhRear{transform:translate(calc(var(--side) * 8em),-1em) rotate(calc(var(--side) * 15deg)) scale(.94)}
    body:not(.still) .yhStudio:has(.yhTitle[aria-expanded=true],.yhTitle .yhCover:hover) .yhFront{transform:translateY(-1em) scale(1.04)}
  }
  .yhStudio .yhPath{position:absolute;width:176px;top:calc(100% + 3px);padding:4px;border-radius:12px;z-index:2}
  .yhStudio .yhPath button{width:100%;height:24px;justify-content:start;padding:0 7px;border-radius:7px;font-size:12.5px}
  .yhStudio .yhPath button svg{width:15px}
  .yhStudio .yhPath button[aria-checked=true]{color:var(--jade)}
  .yhStudio .yhPath button:hover,.yhStudio .yhPath button:focus-visible{background:#ffffff16;outline-offset:-2px}
  .yhStates{align-items:stretch}
  .yhStates .yhSample{display:flex;flex:1;flex-direction:column;min-width:0;align-items:center;justify-content:center;gap:9px;padding:9px 3px;border-radius:11px;background:#ffffff05;box-shadow:inset 0 0 0 1px #ffffff0c}
  .yhStates .yhSample:hover{background:var(--hover)}
  .yhStates .yhSample[aria-pressed=true]{box-shadow:inset 0 0 0 1px #97ddc53d;background:#90d9c414}
  .yhStates .yhSample[aria-pressed=true]:hover{background:var(--selection)}
  .yhStates .yhSample small{line-height:16px}
  .yhStates .yhSample[aria-pressed=true] small,.yhStates .yhDeep{color:var(--jade)}
  .yhStudio .yhTree{width:232px;padding:8px;border-radius:15px;position:relative;top:-9px}
  .yhStudio .yhRows{height:128px;overflow-y:auto;overscroll-behavior:contain}
  .yhStudio .yhNode,.yhStates .yhMini{display:flex;gap:3px;align-items:center;height:32px;border-radius:8px;color:#e8e9eb;padding:0 9px 0 calc(var(--level,0) * 14px + 2px);cursor:pointer;font-size:13px}
  .yhStudio .yhNode:hover{background:var(--hover)}
  .yhStudio .yhNode[aria-selected=true],.yhStates .yhChosen{background:var(--selection);font-weight:600;color:white}
  .yhStudio .yhNode[aria-selected=true]:hover{background:var(--selectionHover)}
  .yhStudio .yhNode[aria-selected=false]:active{background:var(--pressed)}
  .yhStates .yhSample:is(:hover,[aria-pressed=true]):active{background:var(--pressed)}
  :is(.yhStudio,.yhStates) .yhArrow{width:21px;height:32px;display:grid;place-items:center;color:#b6c3be}
  .yhStudio .yhArrow:empty{pointer-events:none}
  .yhStudio .yhArrow:hover{color:#fff}
  :is(.yhStudio,.yhStates) .yhArrow svg{stroke-width:2.3}
  :is(.yhStudio,.yhStates) .yhFolder{width:16.5px;height:16.5px;margin-right:5px;color:#cdd4d0}
  .yhStudio [aria-selected=true] .yhFolder,.yhStates .yhChosen .yhFolder{color:var(--jade);stroke-width:1.95}
  .yhStudio .yhNode small{margin-left:auto;font-variant-numeric:tabular-nums;font-weight:450;color:#d3dcd9}
  .yhStudio .yhRows .yhNode:focus-visible{background:var(--highlightFill);color:var(--highlightText)}
  .yhStudio .yhRows .yhNode:focus-visible :is(.yhArrow,.yhFolder,small){color:inherit}
  .yhStudio .yhScene{position:relative;width:202px;height:134px;border-radius:10px;box-shadow:0 9px 20px #061f1a4d;overflow:hidden;background:#182827}
  .yhStudio .yhScene img{height:100%;width:100%;object-fit:cover}
  .yhStudio .yhScene span{position:absolute;inset:auto 0 0;padding:25px 12px 10px;background:linear-gradient(transparent,#091412d4);display:flex;gap:7px;align-items:center;font-weight:550}
  .yhStates .yhDeep svg{width:15px}
  .yhStates .yhDeep:hover{text-decoration:underline}
  @media(prefers-contrast:more){.yhStudio .yhNode[aria-selected=true],.yhStates .yhSample[aria-pressed=true]{outline:1px solid var(--jade);outline-offset:-1px}}
  `
  studio.append(style)
  function sample(label,visual,idx){
    return `<button class="yhSample" data-sample="${idx}" aria-pressed="false">${visual}<small>${label}</small></button>`
  }
  function mark(index){
    variants.querySelectorAll('[data-sample]').forEach(b=>b.setAttribute('aria-pressed',Number(b.dataset.sample)===index))
  }
  if(k===10){
    const albums=[
      {name:'图片',photos:[9,10,0]},
      {name:'旅行摄影',photos:[7,11,6]},
      {name:'海岸漫游',photos:[5,1,0]}
    ]
    let album=2,count=3
    function cover(n){
      const photos=albums[album].photos.slice(0,n)
      const cards=photos.map((i,index)=>`<img src="${url(i)}" alt="" draggable="false" class="${index?'yhRear':'yhFront'}" style="--side:${index===1?-1:1}">`).reverse()
      return `<span class="yhCover" aria-hidden="true">${cards.join('')||'<img class="emptyCover" alt="" src="'+blank+'">'}</span>`
    }
    dock.innerHTML='<button class="yhTitle" aria-haspopup="menu" aria-expanded="false" aria-controls="yhPath"></button><div hidden role="menu" id="yhPath" aria-label="路径" class="yhPath pane"></div>'
    const [trigger,menu]=dock.children
    function paint(){
      hero.innerHTML=cover(count)
      trigger.innerHTML=cover(count)+albums[album].name+ico('down','sm')
      trigger.setAttribute('aria-label',albums[album].name+'，显示路径')
      mark(count)
    }
    function scenes(){
      variants.innerHTML=['空文件夹','1 张','2 张','3 张'].map((label,i)=>sample(label,cover(i),i)).join('')
      paint()
    }
    function open(value){
      trigger.setAttribute('aria-expanded',value)
      menu.hidden=!value
      if(value){
        menu.innerHTML=albums.map(({name},i)=>`<button role="menuitemradio" aria-checked="${i===album}" tabindex="-1" data-album="${i}">${ico(i?'folder':'photo')}${name}<span class="grow"></span>${i===album?ico('check'):''}</button>`).join('')
        menu.children[album].focus({preventScroll:true})
      }
    }
    trigger.onclick=()=>open(menu.hidden)
    menu.onclick=e=>{
      const b=e.target.closest('[data-album]')
      if(!b)return
      album=Number(b.dataset.album)
      open(false);scenes();trigger.focus({preventScroll:true})
      screen('已打开「'+albums[album].name+'」')
    }
    dock.onkeydown=e=>{
      if(menu.hidden){
        if(e.key==='ArrowDown'){e.preventDefault();open(true)}
        return
      }
      if(e.key==='Escape'){e.preventDefault();open(false);trigger.focus({preventScroll:true});return}
      const step={ArrowDown:1,ArrowUp:-1}[e.key]
      if(step){e.preventDefault();const i=[...menu.children].indexOf(document.activeElement)
        menu.children[(i+step+albums.length)%albums.length].focus({preventScroll:true})}
    }
    studio.addEventListener('pointerdown',e=>{if(!menu.hidden&&!dock.contains(e.target))open(false)})
    dock.onfocusout=e=>{if(!dock.contains(e.relatedTarget)&&!menu.hidden)open(false)}
    variants.onclick=e=>{
      const b=e.target.closest('[data-sample]')
      if(!b)return
      count=Number(b.dataset.sample)
      open(false);paint()
      screen(count?'已切换为 '+count+' 张照片':'已切换为空文件夹')
    }
    scenes()
    return
  }

  // 箭头只探查子级。焦点所在行和当前已打开的目录分别保存。
  const nodes=[
    ['图片','photo',null,9,18],['旅行摄影','folder',0,10,8],['海岸漫游','folder',1,5,13],
    ['精修','folder',2,1,6],['交付','folder',2,7,4],['北欧之夏','folder',1,14,12]
  ]
  const parent=i=>nodes[i][2]
  const kids=i=>nodes.map((_,j)=>j).filter(j=>parent(j)===i)
  const path=i=>parent(i)==null?nodes[i][0]:path(parent(i))+' / '+nodes[i][0]
  const glyph=(i,expanded)=>`<span class="yhArrow" aria-hidden="true">${kids(i).length?ico(expanded?'down':'chev','sm'):''}</span>${ico(nodes[i][1],'yhFolder')}${nodes[i][0]}`
  const presets=[['收起',1,false],['展开',1,true],['当前目录',2,false],['末级目录',3,false]]
  variants.innerHTML=presets.map(([title,i,expanded],n)=>sample(title,`<span aria-hidden="true" class="yhMini ${n===2?'yhChosen':''}">${glyph(i,expanded)}</span>`,n)).join('')+
    '<a class="yhSample yhDeep" href="#sidebar">'+ico('sidebar')+'面板与目录 →</a>'
  dock.innerHTML='<div class="yhTree pane"><div role="tree" class="yhRows" aria-label="本地目录示例"></div></div>'
  const tree=dock.querySelector('[role=tree]')
  let expanded=new Set([0,1]),current=2,focus=2,visible=[]
  function preview(){
    hero.innerHTML=`<div class="yhScene"><img alt="" src="${url(nodes[current][3])}"><span>${ico('folder')}${nodes[current][0]}</span></div>`
  }
  function draw(move=false){
    visible=[]
    function row(i,level){
      visible.push(i)
      const more=kids(i).length>0,opened=expanded.has(i)
      return `<div class="yhNode" role="treeitem" data-node="${i}" tabindex="${focus===i?0:-1}" aria-label="${nodes[i][0]}" style="--level:${level}" aria-level="${level+1}" aria-selected="${i===current}" ${more?'aria-expanded="'+opened+'"':''} title="${path(i)}">${glyph(i,opened)}${i===current?'<small>'+nodes[i][4]+'</small>':''}</div>`+
        (opened?kids(i).map(j=>row(j,level+1)).join(''):'')
    }
    tree.innerHTML=row(0,0)
    const dest=tree.querySelector('[tabindex="0"]')
    if(move)dest.focus({preventScroll:true})
    if(dest.offsetTop<tree.scrollTop+tree.offsetTop)tree.scrollTop=dest.offsetTop-tree.offsetTop
    if(dest.offsetTop+dest.offsetHeight>tree.scrollTop+tree.offsetTop+tree.clientHeight)tree.scrollTop=dest.offsetTop+dest.offsetHeight-tree.offsetTop-tree.clientHeight
  }
  function toggle(i){
    if(!kids(i).length)return
    focus=i
    if(expanded.has(i))expanded.delete(i);else expanded.add(i)
    draw(true);mark(i===1?+expanded.has(i):-1)
    screen((expanded.has(i)?'已展开':'已收起')+'「'+nodes[i][0]+'」')
  }
  function visit(i,move=true){
    current=focus=i
    preview();draw(move);mark(i===2?2:i===3?3:-1)
    screen('已打开「'+nodes[i][0]+'」')
  }
  tree.onclick=e=>{
    const target=e.target.closest('[data-node]')
    if(!target)return
    const i=Number(target.dataset.node)
    if(e.target.closest('.yhArrow')&&kids(i).length)toggle(i);else visit(i)
  }
  tree.onkeydown=e=>{
    const i=visible.indexOf(focus),children=kids(focus)
    let dest=focus
    switch(e.key){
      case 'ArrowDown':dest=visible[i+1]??focus;break
      case 'ArrowUp':dest=visible[i-1]??focus;break
      case 'Home':dest=visible[0];break
      case 'End':dest=visible.at(-1);break
      case 'ArrowRight':if(children.length&&!expanded.has(focus))toggle(focus);else dest=children[0]??focus;break
      case 'ArrowLeft':if(expanded.has(focus))toggle(focus);else dest=parent(focus)??focus;break
      case 'Enter':case ' ':visit(focus);break
      case 'Escape':tree.querySelector('[tabindex="0"]').blur();break
      default:return
    }
    e.preventDefault()
    if(dest!==focus){focus=dest;draw(true)}
  }
  variants.onclick=e=>{
    const b=e.target.closest('[data-sample]')
    if(!b)return
    const n=Number(b.dataset.sample)
    expanded=new Set(n===0?[0]:n===3?[0,1,2]:[0,1])
    visit(presets[n][1],false);mark(n)
  }
  preview();draw();mark(2)
}

// 标签只改示例数组。色点顺序、数量和无色处理与 FinderTags.dotColors 一致。
const finderPalette={red:'#FF453A',orange:'#FF9F0A',yellow:'#FFD60A',green:'#30D158',blue:'#0A84FF',purple:'#BF5AF2',gray:'#98989D'}
function mountTagSample(root,screen,prints){
  const sample=prints?[['精选','green'],['待修','orange'],['海岸',null],['交付','blue']]:[['精选','green'],['海岸',null]]
  const colors=finderPalette
  const mark=color=>'<i class="tagMark" aria-hidden="true"'+(color?' data-color="'+color+'" style="--tag-color:'+colors[color]+'"':'')+'></i>'
  const reset='<button class="ghost" data-tag-reset title="重置标签" aria-label="重置标签">'+ico('restart')+(prints?'重置':'')+'</button>'
  const row='<div class="tagItems" role="group" aria-label="标签"></div>'
  root.innerHTML=prints?'<div class="pane tagPanel"><div class="row">DSC04146.JPG<span class="tagDots" aria-hidden="true"></span><span class="grow"></span>'+reset+'</div>'+
    '<div class="tagInfo"><span>标签</span>'+row+'</div><div class="tagInfo"><span>访达色</span><span class="tagPalette" role="img" aria-label="红、橙、黄、绿、蓝、紫、灰、无色">'+Object.keys(colors).map(mark).join('')+mark(null)+'</span></div></div>':row+reset
  const items=root.querySelector('.tagItems'),restore=root.querySelector('[data-tag-reset]')
  if(prints)prints.insertAdjacentHTML('beforeend','<span class="tagDots" aria-hidden="true"></span>')
  let tags,mode
  function draw(){
    items.innerHTML=tags.map(([name,color],i)=>{
      const label='移除标签“'+name+'”'
      return '<span class="tagCapsule">'+mark(color)+name+
        (mode===1?'':'<button data-tag-remove="'+i+'" aria-label="'+label+'" title="'+label+'" '+(mode===3?'disabled':'')+'>'+ico('x')+'</button>')+'</span>'
    }).join('')||'<small>无标签</small>'
    if(prints){
      const dots=tags.map(tag=>tag[1]).filter(Boolean).slice(-3).reverse().map(mark).join('')
      for(const host of [root,prints])host.querySelector('.tagDots').innerHTML=dots
    }
  }
  // 按下和松开之间保留原焦点，避免上一个胶囊提前收起，令 × 从指针下移开。
  items.onmousedown=e=>{
    if(e.button===0&&e.target.closest('[data-tag-remove]:enabled'))e.preventDefault()
  }
  items.onclick=e=>{
    const button=e.target.closest('[data-tag-remove]:enabled')
    if(!button)return
    const i=Number(button.dataset.tagRemove),[[name]]=tags.splice(i,1)
    draw()
    const remaining=items.querySelectorAll('button')
    ;(remaining[i]||remaining[i-1]||restore).focus({preventScroll:true})
    screen('已移除“'+name+'” · 剩余 '+tags.length+' 个标签')
  }
  function show(i){
    mode=i
    tags=i===2?[['海岸',null]]:sample.slice()
    draw()
    if(prints)screen(['悬停或按 Tab 查看移除按钮','只读 · 保留标签名称和颜色','无色标签只显示名称和空心圆','已停用 · 保留当前标签'][i])
  }
  restore.onclick=()=>{show(mode);screen('标签已重置')}
  return show
}
