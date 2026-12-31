// 照片与设计值只属于当前示例。色值和构图比例与 FrameComposition.swift 一致。
;(() => {
  const group = '相框与署名'
  const frame = {group,source:'FrameEditor',test:'FrameCompositionTests'}
  const groups = ['展览留白','拍立得','胶片','照片取色','拍摄参数']
  const names = ['无界白','美术馆','双层卡纸','即影','侧记','叠影','齿孔','反转片','接触印样','拾色','渐层','柔焦','画册','器材志','侧栏']
  const photo = window.exhibit[0]
  const sample = photo.palette[1]
  const backgrounds = ['#fbfaf6','#f2ede4','#edeae4','#f9f8ef','#e5d1b0','#fffdf7','#121111','#201e1e',
    '#10100f',sample,sample,sample,'#f7f5ee','#fbfaf8','#ded5c1']
  Object.assign(paths,{
    fpDial:'M12 4V2M5 7L3 5M19 7L21 5M3 14H1M21 14H23M7 20A7 7 0 1 1 17 20A7 7 0 0 1 7 20M12 15L15 11',
    fpShelf:'M5 6H19V18H5ZM3 4H21V20H3Z',
    fpSwatches:'M3 11A5 5 0 1 1 13 11A5 5 0 1 1 3 11M12 7A5 5 0 1 1 15 16M16 16A5 5 0 1 1 7 16'
  })

  const dialCode = signing => signing ?
    'YilanDial(String(localized: "大小"), value: $design.signature.size, in: 40...150)' :
    'YilanDial(String(localized: "边宽"), value: $design.edge, in: 40...200)'
  registerComponent({
    group, name:'旋钮', api:'YilanDial', source:'Components/YilanDial', test:'YilanDialTests', icon:'fpDial',
    terms:'FrameDial 边宽 相框 署名 大小 数值 调节 旋转 刻度 滚轮',
    desc:'用圆形刻度调节百分比。相框边宽和署名大小共用旋钮，各自保留取值范围。',
    rules:'51 根刻线覆盖 250°，每五格一根长线。指针和已过刻度共用控件强调色。读数用等宽数字。',
    interaction:'点刻度定位，顺时针拖动增大，逆时针减小。从中心向右或上拖可细调。也可以滚动或用方向键微调，双击恢复 100%。',
    dims:'盘面 116 × 110 · 圆盘 91', timing:'每次按键 1%',
    code:dialCode(false), examples:[null,dialCode(true),null,null,dialCode(false)+'\n    .disabled(true)'],
    input:'标签、百分比绑定与闭区间。边宽 40–200%，署名大小 40–150%。',
    output:'更新绑定值。转过上下限时停止，反向转动立即生效。',
    check:'轻点底部无刻度区不跳变。越过正下方时按短弧计算。禁用后不接收指针与键盘操作。',
    variants:['边宽','署名大小','最小值','最大值','禁用'],
    render(root,i,notify,compact) {
      const signing = i===1, disabled = i===4
      const min = 40, max = signing ? 150 : 200
      const label = signing ? '大小' : '边宽'
      const ticks = Array.from({length:51},(_,n)=>{
        const half = n%5===0 ? 4 : 2
        return '<path d="M55 '+(1-half)+'v'+(2*half)+'" transform="rotate('+(5*n-125)+' 55 55)"/>'
      }).join('')
      root.innerHTML = '<div class="fpDemo"><div class="fpPaper" aria-hidden="true"><img alt="" src="'+photo.thumb+'">'+
        (signing?'<i>林野 Lin</i>':'')+'</div><div class="fpDialWrap">'+
        '<div class="fpDial" role="slider" aria-label="'+label+'" aria-valuemin="'+min+'" aria-valuemax="'+max+'" '+
        (disabled?'aria-disabled="true"':'tabindex="0"')+'><svg viewBox="0 0 110 110" aria-hidden="true">'+ticks+'</svg>'+
        '<span></span><b></b></div>'+(compact?'':'<small>'+label+'</small>')+'</div></div>'
      const dial = root.querySelector('.fpDial')
      const marks = dial.querySelectorAll('path')
      const face = dial.querySelector('b')
      let value, drag, wheel = 0, lastWheel = 0
      const bound = n=>Math.max(min,Math.min(n,max))
      function update(n) {
        const next = Math.round(bound(n))
        if (next===value) return
        if (value!==undefined) notify(label+' · '+next+'%')
        value = next
        const fraction = (value-min)/(max-min)
        marks.forEach((mark,n)=>mark.classList.toggle('fpLit',n<=Math.floor(fraction*50)))
        dial.style.setProperty('--fpAngle',fraction*250-125+'deg')
        dial.setAttribute('aria-valuenow',value)
        dial.setAttribute('aria-valuetext',value+'%')
        face.textContent = value+'%'
        root.style.setProperty('--fpFactor',value/100)
      }
      update(i===2?min:i===3?max:100)
      if (disabled) return

      function point(e) {
        const r = dial.getBoundingClientRect()
        const x = (e.clientX-r.left)*110/r.width-55
        const y = (e.clientY-r.top)*110/r.height-55
        return {x,y,radius:Math.hypot(x,y),angle:Math.atan2(x,-y)*180/Math.PI}
      }
      dial.onpointerdown = e=>{
        if (!e.isPrimary || e.button!==0) return
        const p = point(e)
        dial.focus({preventScroll:true})
        dial.setPointerCapture(e.pointerId)
        wheel = 0
        const start = p.radius>=38 && Math.abs(p.angle)<=125 ? min+(p.angle+125)*(max-min)/250 : value
        update(start)
        drag = {id:e.pointerId,linear:p.radius<20,previous:p,value:start}
      }
      dial.onpointermove = e=>{
        if (e.pointerId!==drag?.id) return
        const p = point(e), prev = drag.previous
        // 单次只计短弧，跨过六点方向不回绕。夹紧累计值可让反向拖动立即生效。
        const dx = p.x-prev.x, dy = p.y-prev.y
        const cross = prev.x*p.y-prev.y*p.x, dot = prev.x*p.x+prev.y*p.y
        drag.previous = p
        if (!drag.linear && (Math.min(prev.radius,p.radius)<12 || (dot<0 && Math.abs(cross)<12*Math.hypot(dx,dy)))) return
        const delta = drag.linear ? dx-dy : Math.atan2(cross,dot)*180/Math.PI*(max-min)/250
        drag.value = bound(drag.value+delta)
        update(drag.value)
      }
      dial.onlostpointercapture = dial.onpointercancel = ()=>{drag=null}
      dial.ondblclick = ()=>update(100)
      dial.onkeydown = e=>{
        const step = {ArrowRight:1,ArrowUp:1,ArrowLeft:-1,ArrowDown:-1}[e.key]
        if (!step || e.ctrlKey || e.metaKey || e.altKey) return
        e.preventDefault()
        update(value+step)
      }
      // 网页滚轮只有像素、行或页三类 delta，细小的连续输入累计满 6 px 再改一档。
      dial.addEventListener('wheel',e=>{
        if (e.ctrlKey || e.metaKey || !e.deltaY || Math.abs(e.deltaX)>Math.abs(e.deltaY)) {
          wheel=0
          return
        }
        e.preventDefault()
        if (drag) return
        const delta = -e.deltaY
        const discrete = e.deltaMode || Math.abs(delta)>=100
        if (discrete || wheel*delta<0 || e.timeStamp-lastWheel>400) wheel=0
        lastWheel = e.timeStamp
        wheel += discrete ? Math.sign(delta)*6 : delta
        const steps = Math.trunc(wheel/6)
        wheel -= steps*6
        update(value+steps)
      },{passive:false})
    }
  })

  // 小样用同一张 3:2 照片，短边按 1000 计算。外框向外扩，照片不裁剪。
  function proof(k) {
    const edge = [75,82,84,46,50,58,116,85,77,96,94,105,52,63,52][k]
    const top = k===6 ? 43 : edge
    const bottom = top+[0,99,0,140,50,125,0,30,33,0,0,0,100,70,0][k]
    const side = k===4 ? 111 : k===14 ? 172 : 0
    const w = 1500+2*edge+side, h = 1000+top+bottom
    const text = (x,y,s,value)=>'<text x="'+x+'" y="'+y+'" font-size="'+s+'">'+value+'</text>'
    const rect = (x,y,w,h,fill)=>'<rect x="'+x+'" y="'+y+'" width="'+w+'" height="'+h+'" fill="'+fill+'"/>'
    let trim = ''
    if (k===2) trim = '<rect x="63" y="63" width="1542" height="1042" stroke="#151718" stroke-opacity=".42" stroke-width="2"/>'
    if (k===4) trim = rect(edge+1519,top,2,1000,'#231f1a55')
    if (k===5) trim = '<rect x="20" y="20" width="'+(w-40)+'" height="'+(h-40)+'" stroke="#0004" stroke-width="3" transform="rotate(-1.55 '+w/2+' '+h/2+')"/>'
    if (k===6) for(let n=0;n<14;n++) {
      const y = (n+.28)*h/14
      trim += rect(28,y,51,34,'currentColor')+rect(w-79,y,51,34,'currentColor')
    }
    if (k===7) trim = '<rect x="80" y="80" width="1510" height="1010" stroke="#e4b982" stroke-width="4"/>'
    if (k===8) for(let n=0;n<23;n++) trim += rect(edge+(n+.14)*1500/23,h-47,42,19,'currentColor')
    if (k===10) trim = '<defs><linearGradient id="fpShade" x2=".24" y2="0" y1="1"><stop stop-color="#121111" stop-opacity="0"/><stop offset="1" stop-color="#121111" stop-opacity=".62"/></linearGradient></defs>'+rect(0,0,w,h,'url(#fpShade)')
    if (k===11) trim = '<image href="'+photo.thumb+'" width="100%" height="100%" opacity=".5" style="filter:blur(64px)" preserveAspectRatio="xMidYMid slice"/>'
    if (k>=12) {
      const device = photo.camera+'    '+photo.lens
      const settings = [photo.focal,photo.aperture,photo.speed,photo.iso,photo.date].join('    ')
      if (k===12) trim = text(edge,h-80,28,device)+text(edge,h-40,28,settings)
      if (k===13) trim = text(edge,h-56,27,device)+text(w-664,h-56,22,settings)
      if (k===14) trim = '<g transform="translate('+(w-132)+' 1052) rotate(-90)">'+text(0,0,26,device)+text(0,40,26,settings)+'</g>'
    }
    return '<svg class="fpProof" aria-hidden="true" color="#fffaf2" viewBox="0 0 '+w+' '+h+'">'+
      rect(0,0,w,h,backgrounds[k])+trim+'<image x="'+edge+'" y="'+top+'" width="1500" height="1000" href="'+photo.thumb+'"/></svg>'
  }

  registerComponent({
    ...frame, name:'相框样式架', api:'FrameShelf', icon:'fpShelf',
    terms:'FrameDesign FrameComposition 相框款式 选款 抽屉 叠片 '+groups.join(' ')+' '+names.join(' '),
    desc:'用当前照片比较五组相框。每组有三款，只有当前组展开。',
    rules:'五组位置顺序固定。收起时将三张小样叠放，展开后每款独占一个槽位，组名共用底线。选中底和描边随当前款式移动。',
    interaction:'点叠片换组。收起时，最近选过的一款留在最上面，再次展开时仍选中它。总览中可用两侧箭头换组。',
    dims:'5 组 · 15 款', timing:'展开 200 ms · 收起 160 ms',
    code:'FrameShelf(source: source, design: $session.design)',
    input:'由 FrameEditor 提供当前素材和 FrameDesign 绑定，示例使用同一张灯塔照片。',
    output:'仅修改 design.style。组号乘三加组内序号得到样式索引，均从零开始。',
    check:'换组再返回，保留上次选择。减弱动态时直接到达新位置。网页小样只演示排布与选款。',
    variants:groups,
    render(root,i,notify,compact) {
      const recent = groups.map((_,g)=>g*3)
      let current = i*3
      const buttons = names.map((name,n)=>
        '<button class="fpStyle" data-style="'+n+'" style="--step:'+(n%3-1)+'"><span>'+proof(n)+'</span><small>'+name+'</small></button>')
      root.classList.add('fpShelfRoot')
      root.innerHTML = (compact?'<button class="fpPrev" aria-label="上一组">'+ico('prev')+'</button>':'')+
        '<div class="fpShelf">'+groups.map((name,g)=>
          '<div class="fpGroup"><div class="fpSlot">'+buttons.slice(3*g,3*g+3).join('')+'</div><span>'+name+'</span></div>').join('')+
        '</div>'+(compact?'<button class="fpNext" aria-label="下一组">'+ico('next')+'</button>':'')
      const slots = root.querySelectorAll('.fpGroup')
      const styles = root.querySelectorAll('.fpStyle')
      function show(n) {
        current = n
        const chosen = Math.floor(n/3)
        recent[chosen] = n
        slots.forEach((slot,g)=>slot.classList.toggle('fpOpen',g===chosen))
        styles.forEach((b,id)=>{
          const g = Math.floor(id/3)
          const open = g===chosen
          b.dataset.layer = (id-recent[g]+3)%3
          b.tabIndex = open || id===recent[g] ? 0 : -1
          b.setAttribute('aria-pressed',id===current)
          b.setAttribute('aria-hidden',b.tabIndex<0)
          b.setAttribute('aria-label',open?names[id]:'展开'+groups[g])
          b.title = open ? names[id] : groups[g]
        })
      }
      function choose(n) {
        show(n)
        notify(groups[Math.floor(n/3)]+' · '+names[n])
      }
      styles.forEach((b,n)=>b.onclick=()=>choose(n))
      if (compact) {
        root.querySelector('.fpPrev').onclick=()=>choose(recent[(Math.floor(current/3)+4)%5])
        root.querySelector('.fpNext').onclick=()=>choose(recent[(Math.floor(current/3)+1)%5])
      }
      show(current)
    }
  })

  // FrameSwatch.darkCheckmark 比较线性亮度下黑白两种勾的对比度，不能直接按十六进制大小判断。
  function darkCheckmark(hex) {
    const [r,g,b] = hex.slice(1).match(/../g).map(pair=>{
      const x = parseInt(pair,16)/255
      return x<=.04045 ? x/12.92 : ((x+.055)/1.055)**2.4
    })
    const light = .2126*r+.7152*g+.0722*b
    return (light+.05)/.05 >= 1.05/(light+.05)
  }

  registerComponent({
    ...frame, name:'相框色样', api:'FrameSwatch', icon:'fpSwatches',
    terms:'FrameDesign.tints 底色 取色 色盘 跟随样式 颜色勾选 瓷白 暖砂 石灰 墨黑',
    desc:'从样式默认色与四个固定色中选择相框底色。勾选符自动切换深浅。',
    rules:'色点直径 18 pt，外留 2 pt，选中外圈用选择描边色。FrameSwatch 根据底色亮度选择黑勾或白勾。',
    interaction:'点选色样并对照照片边框。换组示例会恢复「跟随样式」。只有照片取色组的默认色来自照片。',
    dims:'5 色 · 间隔 2', timing:'立即换色',
    code:'let rgb = design.tint == 0 ? design.styleColor(sample: sample) : FrameDesign.colors[design.tint]\nlet check: Color = FrameSwatch.darkCheckmark(rgb) ? .black : .white',
    input:'色样由 FrameEditor 绘制，FrameSwatch.darkCheckmark 接收 24 位 RGB 整数。',
    output:'选色按钮回写 design.tint，0 表示跟随样式。工具方法返回是否使用黑勾。',
    check:'浅底用黑勾，深底用白勾。选中同时有描边、勾和名称，键盘焦点单独可辨。',
    variants:groups.map((_,g)=>names[g*3]),
    render(root,i,notify,compact) {
      const labels = ['跟随样式','瓷白','暖砂','石灰','墨黑']
      const colors = [backgrounds[i*3],'#fcfaf5','#e5d9c5','#787975','#1a1918']
      root.innerHTML = '<div class="fpDemo">'+(compact?'':'<div class="fpPrint">'+proof(i*3)+'</div>')+
        '<div class="fpColorSet"><div role="group" aria-label="相框底色">'+labels.map((label,n)=>
          '<button aria-label="'+label+'" title="'+label+' · '+colors[n].toUpperCase()+'" style="--swatch:'+colors[n]+';color:'+
            (darkCheckmark(colors[n])?'black':'white')+'">'+ico('check')+'</button>').join('')+'</div><small></small></div></div>'
      const buttons = root.querySelectorAll('button')
      const paper = root.querySelector('.fpProof > rect')
      function choose(n) {
        buttons.forEach((button,id)=>button.setAttribute('aria-pressed',id===n))
        root.querySelector('small').textContent = labels[n]
        if (paper) {
          paper.setAttribute('fill',colors[n])
          // 相纸上的胶片孔和参数采用 FrameComposition.draw 的明暗阈值。
          const [r,g,b] = colors[n].slice(1).match(/../g).map(hex=>parseInt(hex,16))
          paper.ownerSVGElement.setAttribute('color',.28*r+.62*g+.1*b<137?'#fffaf2':'#221f1b')
        }
      }
      buttons.forEach((button,n)=>button.onclick=()=>{
        choose(n)
        notify(labels[n]+' · '+colors[n].toUpperCase())
      })
      choose(0)
    }
  })
})()
