// 1075 · 本机演示。帧率、第一帧的 PTS 和帧数来自示例 river.mp4。
// 对应原生选帧器使用的 AVAssetImageGenerator。真实输入不应假设恒定帧率。
function videoPicker() {
  const main = $('main')
  const source = '../app/Fixtures/sample/river.mp4'
  const frameDuration = 1001/30000, first = 0.033, count = 317, initial = 112
  const pts = n => first + n*frameDuration
  const idx = t => Math.max(0, Math.min(count-1, Math.floor((t-first)/frameDuration + .001)))
  const stamp = n => {
    const s = Math.round(n*100)
    return String(Math.floor(s/6000)).padStart(2,'0')+':'+String(Math.floor(s/100)%60).padStart(2,'0')+'.'+String(s%100).padStart(2,'0')
  }
  const draw = (canvas, media) => canvas.getContext('2d').drawImage(media,0,0,canvas.width,canvas.height)
  const svg = paths => '<svg aria-hidden="true" viewBox="0 0 24 24">'+paths+'</svg>'
  const playIcon = svg('<path d="M6.8 4.1Q6.8 2.9 8 3.6L20 11.1Q21.35 12 20 12.9L8 20.4Q6.8 21.1 6.8 19.9Z" fill="currentColor" stroke="none"/>')
  const stepIcon = svg('<rect x="3.5" y="4.2" width="2.35" height="15.6" rx="1.15" fill="currentColor" stroke="none"/><path d="M19.2 5.6q0-1.3-1.2-.6L8.5 11.2q-1.1.8 0 1.6L18 19q1.2.7 1.2-.6Z" stroke-width="1.85"/>')
  const lockIcon = svg('<path d="M7 10V7a5 5 0 0 1 10 0v3M12 14v2.5"/><rect x="4" y="10" width="16" height="11.5" rx="3.2"/>')
  main.innerHTML = `<style>
  #vp{position:absolute;inset:0;display:grid;place-items:center;isolation:isolate;background:radial-gradient(ellipse at 50% 36%,#58706a,#1d2a27 56%,#111716 95%)}
  #vp #vpBackdrop{position:absolute;inset:0;width:100%;height:100%;filter:blur(20px) saturate(.62);opacity:.3;transform:scale(1.14);z-index:-2}
  #vp:before{position:absolute;content:'';inset:0;z-index:-1;background:radial-gradient(ellipse,#283b3a33,#0a11108f 82%)}
  #vp .picker{width:740px;padding:17px 20px 19px;background:linear-gradient(135deg,#3a4341ef,#262c2bf9 46%,#1f2424fb);backdrop-filter:saturate(70%) blur(42px);box-shadow:inset 0 1px .7px #ffffff35,inset 0 0 0 .8px #ffffff29,0 1px 2px #010404b8,0 18px 65px #03080870;animation:vpOpen .28s cubic-bezier(.18,.72,.29,1)}
  @keyframes vpOpen{from{opacity:0;translate:0 7px;scale:.985}to{opacity:1;translate:0 0;scale:1}}
  #vp .dialoghead{height:23px;gap:8px;margin-bottom:13px}
  #vp .dialoghead>svg{width:19px;height:19px;color:var(--jade)}
  #vp h2{font-size:15px;letter-spacing:.2px;font-weight:600}
  #vp .meta{display:flex;align-items:baseline;gap:10px;font-size:12px;color:var(--muted);font-variant-numeric:tabular-nums}
  #vp .meta .name{font-weight:500;color:#e1e8e5;font-size:13px}
  #vp .meta i{width:3px;height:3px;margin:auto 0;border-radius:100%;background:#d6e3dd55}
  #vp .monitor{position:relative;border-radius:10px;overflow:hidden;isolation:isolate;box-shadow:0 1px 2px #03060642}
  #vp .monitor:after{content:'';position:absolute;inset:0;border-radius:inherit;box-shadow:inset 0 0 0 .8px #ffffff21;pointer-events:none}
  #vp video{object-fit:contain;cursor:pointer;border-radius:0}
  #vp #vpWait{position:absolute;inset:0;display:flex;align-items:center;justify-content:center;gap:10px;background:#14191984}
  #vp #vpWait .spin{width:20px;height:20px}
  #vp .film{position:relative;margin:16px 0 10px;isolation:isolate;--x:0%;height:46px;cursor:ew-resize}
  #vp .strip{background:#111615;margin:0;border-radius:7px;height:40px;position:absolute;inset:3px 0;box-shadow:0 0 0 .7px #ffffff14}
  #vp .strip canvas{height:40px}
  #vp .strip:before{content:'';position:absolute;left:0;right:0;bottom:0;height:4px;background:repeating-linear-gradient(90deg,#f6fbf9aa 0 1px,transparent 1px calc(100% / 60));z-index:1;pointer-events:none}
  #vp .strip:after{content:'';position:absolute;inset:0;border-radius:inherit;pointer-events:none;background:linear-gradient(90deg,#0a19144d 0%,#0a19144d var(--x),#0a0c0b63 var(--x));box-shadow:inset 0 0 0 .75px #ffffff20}
  #vp .film input{opacity:0;cursor:inherit;touch-action:none;position:absolute;inset:-6px 0;z-index:2;width:100%;margin:0}
  #vp .film:focus-within:has(input:focus-visible){outline:2px solid var(--focus);outline-offset:5px;border-radius:8px}
  #vp .needle{background:var(--control);position:absolute;left:clamp(1.5px,var(--x),calc(100% - 1.5px));top:0;bottom:0;width:3px;transform:translateX(-50%);border-radius:4px;pointer-events:none;box-shadow:0 0 0 .5px #000b,0 0 2px #0009;z-index:1}
  #vp #vpLoupe{width:130px;padding:3px;border-radius:9px;background:#181c1bf2;box-shadow:0 7px 24px #000a,0 0 0 .8px #ffffff59;position:absolute;bottom:calc(100% + 13px);left:clamp(65px,var(--hover),100% - 65px);transform:translateX(-50%);text-align:center;pointer-events:none;font:500 11px/20px ui-monospace,Menlo,monospace}
  #vp #vpLoupe canvas{width:124px;height:70px;display:block;border-radius:6px}
  #vp .transport{display:grid;grid-template-columns:1fr auto 1fr;align-items:center;height:38px}
  #vp .transport>div{display:flex;align-items:center;gap:7px;white-space:nowrap;font-variant-numeric:tabular-nums}
  #vp .transport .stepper{gap:6px}
  #vp .transport time{font:500 12px ui-monospace,Menlo,monospace;letter-spacing:-.1px}
  #vp #vpTime{color:var(--jade)}#vp .total{color:var(--muted)}#vp .slash{color:#87959188}
  #vp .transport .frames{justify-content:flex-end;gap:8px;font-size:12px;color:var(--muted)}
  #vp .frames>svg{width:15px;height:15px;stroke-width:1.65}
  #vp .frames output{color:var(--paper)}#vp .frames span:last-child{min-width:22px}
  #vp .stepper button{position:relative;isolation:isolate;flex:none;width:32px;height:32px;border-radius:50%;color:var(--paper)}
  #vp .stepper button:before{content:"";position:absolute;inset:2px;z-index:-1;border-radius:50%;transition:background .12s}
  #vp .stepper button:enabled:hover:before{background:var(--hover)}
  #vp .stepper #vpPlay{height:34px;width:34px}
  #vp .stepper #vpPlay:before{inset:0;background:#ffffff1a}
  #vp .stepper #vpPlay:enabled:hover:before{background:var(--hoverOnFill)}
  #vp .stepper #vpPlay:enabled:active:before,#vp .stepper button:enabled:active:before{background:var(--pressed);transition:none}
  #vp #vpNext svg{transform:rotate(180deg)}
  #vp .submit{gap:8px;margin-top:12px;padding-top:15px;border-top:1px solid var(--line)}
  #vp .submit small{display:flex;align-items:center;gap:6px;font-size:12px;color:#b4c0bc}
  #vp .submit small svg{width:14px;height:14px}
  #vp .action{height:34px}
  #vp .outcome{display:grid;justify-items:center;gap:19px;text-align:center;animation:vpOpen .26s ease-out}
  #vp .outcome canvas{width:780px;aspect-ratio:16/9;border-radius:12px;box-shadow:0 15px 48px #0609076e,0 0 0 .7px #ffffff30}
  #vp .outcome[data-chosen=true] canvas{box-sizing:content-box;border-radius:3px;border:15px solid var(--porcelain);border-bottom-width:32px}
  #vp .outcome .row{gap:16px;color:#e5eeea;font-variant-numeric:tabular-nums}
  #vp .outcome .row>svg{color:var(--jade)}
  @media(prefers-reduced-transparency:reduce),(prefers-contrast:more){#vp .picker{background:#202624;box-shadow:inset 0 0 0 1px #ffffff99}#vp .submit small,#vp .frames,#vp .total{color:var(--paper)}}
  </style>
  <section id="vp">
   <canvas id="vpBackdrop" width="320" height="180" aria-hidden="true"></canvas>
   <section class="picker pane" aria-labelledby="vpTitle">
    <div class="dialoghead">${ico('movieExport')}<h2 id="vpTitle">选取视频帧</h2><span class="grow"></span>
     <div class="meta"><span class="name">river.mp4</span><i></i>1280 × 720<i></i>29.97 fps</div>
    </div>
    <div class="monitor"><video muted preload="auto" playsinline disablepictureinpicture aria-label="溪流视频预览"></video>
      <div id="vpWait"><i class="spin"></i><span>正在读取视频</span></div>
    </div>
    <div class="film">
      <div class="strip"><canvas width="1400" height="88"></canvas></div>
      <i class="needle"></i><input type="range" id="vpSeek" aria-label="选择视频帧" min="0" max="316" step="1" value="${initial}" disabled>
      <div id="vpLoupe" hidden><canvas width="248" height="140"></canvas><time></time></div>
    </div>
    <div class="transport">
      <div><time id="vpTime"></time><span class="slash">/</span><time class="total">00:10.61</time></div>
      <div class="stepper">
        <button id="vpPrev" title="上一帧（←）" aria-label="上一帧" disabled>${stepIcon}</button>
        <button id="vpPlay" aria-label="播放" title="播放（空格）" disabled>${playIcon}</button>
        <button id="vpNext" title="下一帧（→）" aria-label="下一帧" disabled>${stepIcon}</button>
      </div>
      <div class="frames">${ico('frame')}<output id="vpIndex" aria-live="off"></output><span class="slash">/</span><span>317</span></div>
    </div>
    <div class="row submit">
      <small>${lockIcon} 仅为静帧加框，保留原视频</small><span class="grow"></span>
      <button class="action" id="vpCancel">取消</button>
      <button class="action primary" id="vpUse" disabled>使用这一帧</button>
    </div>
   </section>
   <section class="outcome" hidden>
     <canvas width="1280" height="720"></canvas>
     <div class="row" role="status">${ico('frame')}<p></p><button class="action primary" id="vpRetry">重新选帧</button></div>
   </section>
  </section>`
  const root = $('#vp'), el = s => root.querySelector(s)
  const dialog = el('.picker'), monitor = el('video'), film = el('.film'), rail = el('#vpSeek'), loupe = el('#vpLoupe')
  const play = el('#vpPlay'), prev = el('#vpPrev'), next = el('#vpNext'), use = el('#vpUse'), wait = el('#vpWait')
  const out = el('.outcome'), resume = el('#vpRetry'), sampler = document.createElement('video')
  const original = document.createElement('canvas')
  original.width=1280;original.height=720
  const abort = new AbortController()
  const signal = abort.signal
  let frame = initial, enabled = false, dragging = false, ready = false, submitted = false, raf = 0
  const observer = new MutationObserver(()=>{if(!root.isConnected)dispose()})
  observer.observe(main, {childList:true})
  function dispose(){
    if(signal.aborted)return
    observer.disconnect();abort.abort();cancelAnimationFrame(raf)
    for(const v of [monitor,sampler]){v.pause();v.removeAttribute('src');v.load()}
  }
  function listen(target,type,fn){target.addEventListener(type,fn,{signal})}
  function usable(){return !signal.aborted && root.isConnected && !dialog.hidden}
  function setFrame(value){
    frame = Math.max(0,Math.min(count-1,Math.round(value)))
    const current = stamp(pts(frame))
    el('#vpTime').textContent=current
    el('#vpIndex').textContent=String(frame+1).padStart(3,'0')
    film.style.setProperty('--x',frame/(count-1)*100+'%')
    rail.value=frame
    rail.setAttribute('aria-valuetext','第 '+(frame+1)+' 帧，'+current)
    const focused=document.activeElement
    play.disabled=!enabled || dragging
    prev.disabled=play.disabled || frame===0
    next.disabled=play.disabled || frame===count-1
    use.disabled=play.disabled || monitor.seeking
    rail.disabled=!enabled
    if(enabled&&[prev,next,use].includes(focused)&&focused.disabled)rail.focus({preventScroll:true})
  }
  function toggle(){
    if(!enabled||dragging||!usable())return
    if(monitor.paused){
      if(frame===count-1)monitor.currentTime=pts(0)
      monitor.play().catch(e=>{if(e.name!=='AbortError')fail()})
    }else monitor.pause()
  }
  function update(){
    if(!usable())return
    const paused=monitor.paused
    play.innerHTML=paused?playIcon:ico('pauseShow')
    play.setAttribute('aria-label',paused?'播放':'暂停')
    play.title=play.getAttribute('aria-label')+'（空格）'
    cancelAnimationFrame(raf)
    if(!paused)track()
  }
  function track(){
    if(monitor.paused||!usable())return
    setFrame(idx(monitor.currentTime));raf=requestAnimationFrame(track)
  }
  function seek(n){
    monitor.pause()
    setFrame(n)
    // 落在目标帧内，避开浏览器把浮点时间舍入到上一帧的边界。
    monitor.currentTime=pts(frame)+frameDuration*.25
    use.disabled=true
  }
  function step(d){
    const target=frame+d
    if(enabled&&!dragging&&target>=0&&target<count)seek(target)
  }
  function fail(){
    if(!usable())return
    enabled=false
    setFrame(frame)
    wait.hidden=false;wait.innerHTML='<span>未能读取示例视频</span><button class="action" id="vpAgain">重试</button>'
    el('#vpAgain').onclick=videoPicker
  }
  function finish(chosen){
    if(!usable() || (chosen&&use.disabled))return
    monitor.pause();cancelAnimationFrame(raf)
    submitted=chosen
    draw(out.querySelector('canvas'),chosen?monitor:original)
    out.dataset.chosen=String(chosen)
    out.querySelector('p').textContent=chosen?'已选取第 '+(frame+1)+' 帧　·　'+stamp(pts(frame)):'已取消，原视频停在 '+stamp(pts(initial))
    dialog.hidden=true;out.hidden=false
    resume.focus({preventScroll:true})
  }
  listen(resume,'click',()=>{
    if(!enabled){videoPicker();return}
    out.hidden=true;dialog.hidden=false;seek(submitted?frame:initial)
    rail.focus({preventScroll:true})
  })
  listen(el('#vpCancel'),'click',()=>finish(false))
  listen(use,'click',()=>finish(true))
  listen(prev,'click',()=>step(-1));listen(next,'click',()=>step(1))
  listen(play,'click',toggle);listen(monitor,'click',toggle)
  listen(monitor,'play',update);listen(monitor,'pause',update)
  listen(monitor,'ended',()=>{setFrame(count-1);update()})
  listen(monitor,'error',fail)
  listen(monitor,'loadedmetadata',()=>{
    el('.total').textContent=stamp(monitor.duration)
    seek(initial)
  })
  listen(monitor,'seeked',()=>{
    if(!usable()||monitor.seeking)return
    if(!enabled){
      enabled=true;wait.hidden=true
      draw(el('#vpBackdrop'),monitor)
      draw(original,monitor)
      if(ready)root.dataset.ready='true'
    }
    setFrame(frame)
  })
  function point(e){const b=rail.getBoundingClientRect();return Math.max(0,Math.min(1,(e.clientX-b.left)/b.width))}
  function hover(e){
    if(!ready || dragging || !enabled)return
    const x=point(e)
    film.style.setProperty('--hover',x*100+'%')
    sampler.currentTime=pts(Math.round(x*(count-1)))+frameDuration*.25
    loupe.querySelector('time').textContent=stamp(pts(Math.round(x*(count-1))))
    loupe.hidden=false
  }
  listen(sampler,'seeked',()=>{
    if(ready&&!sampler.seeking&&!loupe.hidden)draw(loupe.querySelector('canvas'),sampler)
  })
  function scrub(e){
    const target=Math.round(point(e)*(count-1))
    if(target!==frame)seek(target)
  }
  listen(rail,'pointermove',e=>dragging?scrub(e):hover(e))
  listen(rail,'pointerleave',()=>loupe.hidden=true)
  listen(rail,'pointerdown',e=>{
    if(!enabled||e.button!==0)return
    e.preventDefault()
    rail.setPointerCapture(e.pointerId)
    dragging=true;loupe.hidden=true;seek(point(e)*(count-1))
  })
  listen(rail,'input',()=>seek(Number(rail.value)))
  function release(){if(dragging){dragging=false;setFrame(frame)}}
  listen(rail,'lostpointercapture',release);listen(window,'pointerup',release);listen(window,'pointercancel',release);listen(window,'blur',release)
  listen(window,'keydown',e=>{
    if(!usable()||e.altKey||e.metaKey||e.ctrlKey||e.target.closest?.('header,footer,nav'))return
    let action
    if(e.key==='ArrowLeft')action=()=>step(-1)
    else if(e.key==='ArrowRight')action=()=>step(1)
    else if(e.key==='Escape')action=()=>finish(false)
    else if(e.key===' '&&!e.target.matches('button:focus-visible'))action=toggle
    else if(e.key==='Enter'&&!e.target.matches('button:focus-visible'))action=()=>finish(true)
    if(action){e.preventDefault();if(!e.repeat||e.key.startsWith('Arrow'))action()}
  })
  // 第二个元素仅离线采样。它从不播放，生成整条时间轴后再用于悬停放大。
  const c=el('.strip canvas'),ctx=c.getContext('2d')
  let slot=0
  function sample(){sampler.currentTime=pts(Math.floor((slot+.5)*count/12))}
  listen(sampler,'loadedmetadata',sample)
  listen(sampler,'seeked',()=>{
    if(ready||sampler.seeking)return
    const a=Math.round(slot*c.width/12), b=Math.round((slot+1)*c.width/12)
    const crop=sampler.videoHeight*(b-a)/c.height
    ctx.drawImage(sampler,(sampler.videoWidth-crop)/2,0,crop,sampler.videoHeight,a,0,b-a,c.height)
    if(slot){ctx.fillStyle='#191e1db0';ctx.fillRect(a-1,0,2,c.height)}
    if(++slot<12){sample();return}
    ready=true
    if(enabled)root.dataset.ready='true'
  })
  setFrame(initial)
  for(const v of [monitor,sampler]){
    v.preload='auto';v.muted=true;v.volume=0;v.playsInline=true;v.src=source
  }
}

