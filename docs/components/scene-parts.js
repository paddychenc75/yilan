// 以 1280 pt 的舞台展示同一信息面板在两种宿主中的位置。只读示例数据。
registerComponent({
  name:'照片信息面板',api:'InfoPanel',group:'放映与信息',icon:'info',source:'InfoPanel',test:'StageLayoutTests',
  terms:'放映 详情 覆层 抽屉 EXIF 详细信息 侧栏 舞台 StageLayout',
  desc:'查看文件信息和拍摄参数。放映时面板盖在右侧，开关面板不改变画面、底片或播放条的位置。',
  rules:'右边留 16 pt，上边留 64 pt，矮窗为 56 pt。标题固定，信息过长可在面板内滚动。普通铺满模式可为面板留出 332 pt，余宽不足 320 pt 时仍用覆层。',
  interaction:'点 ⓘ 或在预览中按 I 开关面板，用左右键切换样片。下方可比较两种布局，示例按 1280 pt 宽度缩放。',
  dims:'宽 300 · 圆角 18',timing:'切换照片时更新内容',
  input:'item 和 content 来自当前照片。宿主计算可用高度并提供关闭、定位和复制等动作。',
  output:'面板只显示信息并转发操作。StageLayout 依据放映状态和窗口模式决定画面区域。',
  check:'在放映中开关面板，画面中心和底栏中心不移动。切换到下一张，文件名和拍摄信息一起更新。',
  code:'InfoPanel(item: item, content: content, maxHeight: height,\n          onClose: close, onReveal: reveal, onCopy: copy,\n          onCopyCoordinates: copyCoordinates)',
  variants:['放映 · 右侧覆层','普通铺满 · 宽窗让位'],
  render(root,i,notify,compact) {
    const photos=[0,2,5].map(n=>window.exhibit[n])
    if(compact){
      root.innerHTML='<button class="infoMini" aria-expanded="false" aria-label="切换照片信息"><img alt="" src="'+photos[0].thumb+'">'+ico('info')+'<span>照片信息</span></button>'
      const btn=root.firstChild
      btn.onclick=()=>{
        const show=btn.getAttribute('aria-expanded')!=='true'
        btn.setAttribute('aria-expanded',show)
        btn.lastChild.textContent=show?photos[0].focal+' · '+photos[0].aperture:'照片信息'
        notify(show?photos[0].name:'已关闭信息')
      }
      return
    }
    let index=0
    root.classList.add('infoScene')
    root.innerHTML='<div class="infoWindow"><img class="infoBlur" alt=""><img class="infoPhoto" alt="">'+
      '<div class="infoControls"><button aria-label="上一张">'+ico('chev')+'</button><span></span>'+
      '<button aria-expanded="true" aria-label="照片信息" aria-controls="infoDetails" title="照片信息 (I)">'+ico('info')+'</button>'+
      '<button aria-label="下一张">'+ico('chev')+'</button></div></div>'+
      '<section id="infoDetails" aria-label="照片信息"><div class="row"><strong>照片信息</strong><button class="ghost close" aria-label="关闭信息">'+ico('x')+'</button></div>'+
      '<div class="infoData" tabindex="0"><b></b><dl></dl></div></section>'
    const [prev,toggle,next,close]=root.querySelectorAll('button')
    const panel=root.querySelector('#infoDetails')
    function display(show){
      panel.hidden=!show
      root.classList.toggle('infoInset',i===1&&show)
      toggle.setAttribute('aria-expanded',show)
    }
    function switchTo(n){
      index=Math.max(0,Math.min(photos.length-1,n))
      const photo=photos[index]
      for(const img of root.querySelectorAll('img'))img.src=photo.src
      root.querySelector('.infoPhoto').alt=photo.name
      root.querySelector('.infoControls span').textContent='0'+(index+1)+' / 03'
      prev.disabled=index===0
      next.disabled=index===photos.length-1
      root.querySelector('b').textContent=photo.name
      panel.querySelector('dl').innerHTML=[['尺寸',photo.w+' × '+photo.h],['日期',photo.date],['相机',photo.camera],['镜头',photo.lens],['焦距',photo.focal],['光圈',photo.aperture],['快门',photo.speed],['感光度',photo.iso]].map(([label,value])=>'<dt>'+label+'</dt><dd>'+value+'</dd>').join('')
      panel.querySelector('.infoData').scrollTop=0
    }
    toggle.onclick=()=>display(panel.hidden)
    close.onclick=()=>{display(false);toggle.focus({preventScroll:true})}
    prev.onclick=()=>switchTo(index-1)
    next.onclick=()=>switchTo(index+1)
    root.onkeydown=e=>{
      if(e.altKey||e.ctrlKey||e.metaKey||e.isComposing)return
      if(e.key.toLowerCase()==='i'||(e.key==='Escape'&&!panel.hidden))toggle.click()
      else if(e.key==='ArrowLeft')prev.click()
      else if(e.key==='ArrowRight')next.click()
      else return
      if(!root.contains(document.activeElement)||document.activeElement.disabled||panel.contains(document.activeElement)&&panel.hidden)toggle.focus({preventScroll:true})
      e.preventDefault()
      e.stopPropagation()
    }
    switchTo(0)
    display(true)
  }
})
