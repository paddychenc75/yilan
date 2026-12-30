// 自己的下拉列表，对应 YilanDropdown 和 YilanOptionList。组件页里的下拉都用它，不弹浏览器菜单。
// options() 返回 [{text, detail, disabled, separated, action}]，selected() 返回当前第几项，choose(n) 只在换了选项时触发。
paths.carets = 'M6 9L12 3L18 9M6 15L12 21L18 15'
function yilanDropdown(button, {label, title, options, selected, choose, minimum=0}) {
  const menu = document.createElement('div')
  const uid = 'dd'+(yilanDropdown.count = (yilanDropdown.count||0)+1)
  let opened = false
  menu.className = 'ylList'
  menu.popover = 'auto'
  menu.tabIndex = -1
  menu.setAttribute('role','menu')
  menu.setAttribute('aria-label',label)
  button.after(menu)
  button.setAttribute('aria-haspopup','menu')
  button.setAttribute('aria-expanded','false')
  button.popoverTargetElement = menu
  const close = (focus=true) => {
    if(menu.matches(':popover-open'))menu.hidePopover()
    if(focus)button.focus({preventScroll:true})
  }
  button.addEventListener('keydown',e=>{
    if(!['ArrowDown','ArrowUp'].includes(e.key) || opened)return
    e.preventDefault()
    button.click()
  })
  menu.onbeforetoggle = e=>{
    opened = e.newState==='open'
    button.setAttribute('aria-expanded',opened)
    if(!opened)return
    const current = selected()
    menu.style.visibility = 'hidden'
    menu.innerHTML = (title?'<strong>'+title+'</strong>':'')+'<div class="ylRows">'+options().map((o,n)=>
      (o.separated?'<hr>':'')+'<button type="button" tabindex="-1" id="'+uid+'-'+n+'" role="'+(o.action?'menuitem':'menuitemradio')+'"'+
      (o.action?'':' aria-checked="'+(n===current)+'"')+(o.disabled?' disabled':'')+(o.detail?' class="ylTwo"':'')+'>'+
      (o.icon?ico(o.icon):'')+'<span>'+o.text+(o.detail?'<small>'+o.detail+'</small>':'')+'</span>'+(o.action?'':ico('check'))+'</button>').join('')+'</div>'
  }
  menu.ontoggle = ()=>{
    if(!menu.matches(':popover-open'))return
    placeList(menu,button,minimum)
    const rows = [...menu.querySelectorAll('button')]
    const list = menu.querySelector('.ylRows')
    let pointer = null, keyboard = null
    const current = ()=>pointer ?? keyboard ?? selected()
    function highlight(reveal) {
      const active = rows[current()]
      rows.forEach(row=>row.classList.toggle('ylActive',row===active))
      menu.classList.toggle('ylKeyboard',pointer===null && keyboard!==null)
      if(!active)return
      menu.setAttribute('aria-activedescendant',active.id)
      if(!reveal)return
      const top = active.offsetTop
      if(top<list.scrollTop)list.scrollTop = top
      else if(top+active.offsetHeight>list.scrollTop+list.clientHeight)list.scrollTop = top+active.offsetHeight-list.clientHeight
    }
    const pick = n=>{
      if(!rows[n] || rows[n].disabled)return
      const changed = options()[n].action || n!==selected()
      close()
      if(changed)choose(n)
    }
    rows.forEach((row,n)=>{
      row.onpointerenter = ()=>{ if(!row.disabled){pointer = n;highlight()} }
      row.onpointerleave = ()=>{ if(pointer===n){pointer = null;highlight()} }
      row.onclick = ()=>pick(n)
    })
    const step = (from,by)=>{
      for(let n=from;rows[n];n+=by)if(!rows[n].disabled)return n
      return null
    }
    menu.onkeydown = e=>{
      if(e.key==='Tab'){close();return}
      const at = current()
      const dest = {ArrowUp:()=>step(at-1,-1), ArrowDown:()=>step(at+1,1), Home:()=>step(0,1), End:()=>step(rows.length-1,-1)}[e.key]
      if(dest) {
        const next = dest()
        if(next!=null){pointer = null;keyboard = next;highlight(true)}
      } else if(e.key==='Enter' || e.key===' ')pick(at)
      else if(e.key==='Escape')close()
      else return
      e.preventDefault()
      e.stopPropagation()
    }
    highlight(true)
    menu.style.visibility = 'visible'
    menu.focus({preventScroll:true})
  }
  watchList(menu,()=>close(false))
  return {close, menu}
}

// 和按钮右边对齐，离按钮 4。下面放不下往上开，上下都放不下就在里面滚动。
function placeList(menu, button, minimum=0, gap=4, centered=false) {
  const anchor = button.getBoundingClientRect()
  const frame = window.frameElement?.getBoundingClientRect()
  const top = frame ? Math.max(0,(parent.document.querySelector('header')?.getBoundingClientRect().bottom || 0)-frame.top) : 0
  const bottom = frame ? Math.min(innerHeight,parent.innerHeight-frame.top) : innerHeight
  const scale = menu.getBoundingClientRect().width/menu.offsetWidth || 1
  menu.style.minWidth = Math.max(minimum,Math.round(button.offsetWidth))+'px'
  const rows = menu.querySelector('.ylRows')
  if(rows)rows.style.maxHeight = ''
  const up = anchor.top-top-gap-8, down = bottom-anchor.bottom-gap-8
  const height = menu.offsetHeight*scale
  const above = down<height && up>down
  if(rows) {
    const room = (above?up:down)/scale-(menu.offsetHeight-rows.offsetHeight)
    if(rows.offsetHeight>room)rows.style.maxHeight = Math.max(34,room)+'px'
  }
  const left = Math.max(4,Math.min(innerWidth-menu.offsetWidth*scale-4,centered ? anchor.left+(anchor.width-menu.offsetWidth*scale)/2 : anchor.right-menu.offsetWidth*scale))
  const y = above ? anchor.top-gap-menu.offsetHeight*scale : anchor.bottom+gap
  menu.style.left = left/scale+'px'
  menu.style.top = Math.max(top+4,y)/scale+'px'
}

// 页面滚动或窗口变化时关掉。示例换掉以后监听跟着失效。
function watchList(menu, dismiss) {
  const run = e=>{
    if(!menu.isConnected){stop.abort();return}
    if(menu.matches(':popover-open') && !(e.target.closest?.('.ylList')))dismiss()
  }
  const stop = new AbortController()
  const opts = {capture:true,signal:stop.signal}
  window.addEventListener('resize',run,opts)
  document.addEventListener('scroll',run,opts)
  if(window.frameElement) {
    parent.addEventListener('scroll',run,opts)
    parent.addEventListener('pointerdown',run,opts)
  }
}
