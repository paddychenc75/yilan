/* 1073、1074 共用同一组排序项与侧栏树。所有改动只影响当前画板的样例。 */
function sortDemo(num) {
  const gallery = num === 1073, main = $('main')
  const marks = {
    check:'M4 12l5 5L20 6', recent:'M21 12a9 9 0 1 1-9-9 9 9 0 0 1 9 9M12 7v5l3 2',
    calendar:'M3 8h18M7 3v4M17 3v4M5 5h14q2 0 2 2v12q0 2-2 2H5q-2 0-2-2V7q0-2 2-2M7 12h1m3 0h1m3 0h1m-9 4h1m3 0h1',
    locate:'M12 5a7 7 0 1 0 0 14 7 7 0 1 0 0-14M12 2v7m0 6v7M2 12h7m6 0h7',
    previous:'M15 5L8 12l7 7',
    star:'m12 2 3 6.4 7 1-5 5 1.2 7-6.2-3.3-6.2 3.3L7 14.4l-5-5 7-1Z',
    grid:'M3 3h7v7H3ZM14 3h7v7h-7ZM3 14h7v7H3ZM14 14h7v7h-7Z', keys:'M4 5h16q2 0 2 2v10q0 2-2 2H4q-2 0-2-2V7q0-2 2-2ZM6 9h.5M10 9h.5M14 9h.5M18 9h.5M6 12h.5M10 12h.5M14 12h.5M18 12h.5M8 15h8',
    reload:'M5 8a8 8 0 1 1-.5 7M5 3v6h6', lock:'M7 10V7a5 5 0 0 1 10 0v3M5 10h14v11H5Z',
    height:'M12 3v18M7 8l5-5 5 5M7 16l5 5 5-5'
  }
  const glyph = (key, cls='') => marks[key] ? '<svg aria-hidden="true" viewBox="0 0 24 24" class="'+cls+'"><path d="'+marks[key]+'"/></svg>' : ico(key, cls)
  const arrow = glyph('down','sm'), check = glyph('check'), folder = glyph('folder')
  const iconButton = (id,icon,label) => '<button data-cmd="'+id+'" class="icon" title="'+label+'" aria-label="'+label+'">'+glyph(icon)+'</button>'
  const seg = (name,label,items) => '<div class="segs compact" role="radiogroup" aria-label="'+label+'" data-seg="'+name+'">'+items.map((item,i)=>'<button role="radio" data-value="'+i+'">'+item+'</button>').join('')+'</div>'
  const box = (name,label,content) => '<div class="scroller '+name+'"><div tabindex="0" class="sortViewport" role="region" aria-label="'+label+'">'+content+'</div></div>'
  const dirs = ['最早在前','最新在前']
  const keys = demoSortKeys
  // 分组和排序互不影响。basis 是分组日期：自动、添加、拍摄、创建、修改。样例以 2026-12-31 为今天。
  const today='2026-12-31', ways=['不分组','按远近','按日','按月','按年']
  const bases=[['自动','','照片和视频按拍摄时间，文件夹按添加时间。'],
    ['添加时间','added','没有添加时间的归到“日期未知”，放在最后。'],['拍摄时间','taken','文件夹没有拍摄时间，单独放在最前面。'],
    ['创建时间','created','没有创建时间的归到“日期未知”，放在最后。'],['修改时间','modified','没有修改时间的归到“日期未知”，放在最后。']]
  const kindName={taken:'拍摄',added:'添加',created:'创建',modified:'修改'}
  const defaults = () => ({key:0,dir:0,unit:1,order:1,basis:0})
  const sortPane = () => '<section class="sortPane pane" aria-label="排序与分组">'+
    '<div class="paneTitle"><b>排序与分组</b><div class="grow"></div><button class="ghost close" aria-label="关闭" data-cmd="closeSort">'+glyph('endShow')+'</button></div>'+
    box('sortScroll','排序与分组选项',
      '<div class="sortRow"><b>分组</b></div>'+seg('unit','分组',ways)+
      '<div data-part="order"><div class="sortRow"><b>分组日期</b><button class="sortKey dateKey" data-cmd="dateKey" aria-haspopup="menu" aria-expanded="false"><span></span>'+arrow+'</button></div>'+
      '<div class="dateSource"></div><div class="sortRow"><b>分组顺序</b>'+seg('order','分组顺序',dirs)+'</div></div><div class="line"></div>'+
      '<div class="sortRow"><b class="sortLabel"></b><button class="sortKey" data-cmd="sortKey" aria-haspopup="menu" aria-expanded="false"><span></span>'+arrow+'</button></div>'+
      seg('dir','排序方向',dirs)+'<div class="line"></div>'+
      '<div class="sortRow sortFoot"><button data-cmd="reset">恢复默认排序</button><button data-cmd="jump" aria-expanded="false">前往日期'+arrow+'</button></div>'+
      '<div class="jumpList" hidden></div>')+'</section>'
  const lights = '<div class="lights"><i></i><i></i><i></i><button class="sideButton" data-cmd="sidebar" aria-label="收起侧栏">'+glyph('sidebar')+'</button></div>'
  const sidebar = () => '<aside class="demoSide">'+(gallery?lights:'')+
    '<label class="search find">'+glyph('search')+'<input type="search" aria-label="查找文件夹" placeholder="查找文件夹"></label>'+
    '<button class="librow" data-cmd="open">'+glyph('open')+'打开文件夹<span class="grow"></span><small>⌘O</small></button>'+
    '<button class="librow" data-cmd="recent" aria-expanded="false">'+glyph('recent')+'最近打开<span class="grow"></span>'+arrow+'</button>'+
    '<div class="latest" hidden></div>'+
    '<div class="treeArea">'+box('sideScroll','文件夹列表','<div class="tree"></div>')+
      '<button class="backTo" data-cmd="locate" hidden></button></div>'+
    '<div class="foot sidePair">'+sidebarButtons()+'</div></aside>'
  const toolbar = '<div class="toolbar"><div class="glass single">'+iconButton('back','folders','返回上级')+'</div>'+
    '<button class="album" data-cmd="path" aria-expanded="false"><span class="covers" aria-hidden="true"></span><span class="folderTitle">海岸漫游</span>'+arrow+'</button>'+
    '<div class="glass"><button data-cmd="filter" aria-expanded="false">'+glyph('filter')+'筛选'+arrow+'</button><div class="sep"></div>'+
    '<button data-cmd="sort" aria-expanded="true">'+glyph('arrange')+'<span>排序与分组</span>'+arrow+'</button></div>'+
    '<div class="grow"></div><div class="glass">'+iconButton('info','info','信息')+iconButton('more','more','更多')+'</div>'+
    '<div class="glass"><button data-cmd="play">'+glyph('slideshow')+'放映</button><div class="sep"></div>'+iconButton('options','showOptions','放映选项')+'</div>'+
    '<div class="glass"><button data-cmd="choose">选择</button></div></div>'
  const bottom = '<div class="foot"><button class="ghost" data-cmd="all">'+glyph('grid')+'<span>全选</span></button><i></i><span class="counts" aria-live="polite"></span><span class="grow"></span>'+glyph('grid','sm')+'<input aria-label="缩略图大小" type="range" min="3" max="7" value="5">'+glyph('grid')+'</div>'
  const example = (title,subtitle,content) => '<article><h3>'+title+'</h3><div class="sortPreview">'+content+'</div><p>'+subtitle+'</p></article>'
  main.innerHTML = '<section class="sortDemo '+(gallery?'window':'shelf')+'" tabindex="-1">'+(gallery?
    sidebar()+'<div class="content">'+toolbar+box('gridScroll','文件夹与媒体','<div id="tiles"></div>')+bottom+sortPane()+'</div>':
    example('按添加时间找最近加入的内容','分组日期和排序方式分开选，换排序不改变分组。',sortPane())+
    example('<button data-cmd="height" title="切换窗口高度" aria-expanded="true" aria-controls="heightDemo"><span>按文件名浏览每组内容</span>'+glyph('height')+'</button>',
      '组内和组间可分别排序。点标题切换短窗。','<div id="heightDemo">'+sortPane()+'</div>')+
    example('查找和找回当前目录','查找放在最上面。当前目录滚出视野时浮出「回到」，点一下找回。',sidebar()))+
    '<div class="popupDemo pane" hidden></div><div class="sortNotice" role="status"></div></section>'
  const root = main.firstElementChild
  const q = (s,el=root) => el.querySelector(s), each = (s,fn,el=root) => el.querySelectorAll(s).forEach(fn)
  root.insertAdjacentHTML('afterbegin',`<style>
    .sortDemo{--mist:#b4bfbb;--glass-edge:#ffffff25;outline:none!important;font-variant-numeric:tabular-nums}
    .sortDemo.window{background:radial-gradient(ellipse at 32% 0%,#23302d77,transparent 60%),#161a19}
    .sortDemo.shelf{padding:34px 40px;gap:0;background:radial-gradient(ellipse at 27% -33%,#41625b9e,transparent 71%),linear-gradient(120deg,#1d2624,#141817)}
    .sortDemo.shelf article{height:100%;gap:16px}.sortDemo.shelf h3{font-weight:600;font-size:14px;color:var(--jade)}
    .sortDemo.shelf [data-cmd=height]{border-radius:8px;padding:4px 9px;margin:-4px 0}
    .sortDemo.shelf [data-cmd=height] svg{width:15px;height:15px;color:var(--jade)}
    .sortDemo.shelf [data-cmd=height]:hover{background:var(--chosen)}
    .sortDemo.shelf article p{width:282px;font-size:12.5px;line-height:1.7;text-align:center;color:var(--mist)}
    .sortDemo.shelf .sortPreview{display:flex;align-items:flex-start;justify-content:center;padding-top:4px;width:100%}
    .sortDemo .demoSide{background:linear-gradient(145deg,#39423ef0,#27302ef2 66%,#222927f5);box-shadow:inset 0 1px .65px #ffffff26,0 0 0 .75px #ffffff2b,0 1px 4px #0006,0 14px 38px #0005}
    .sortDemo .sortPane{display:flex;flex-direction:column;padding:14px 16px 12px;border-radius:18px;background:#26292af2;box-shadow:inset 0 0 0 1px #ffffff1c,0 8px 26px #0005}
    .sortDemo .sortPane:before{content:'';position:absolute;top:-5px;left:calc(50% - 7px);width:14px;height:14px;transform:rotate(45deg);border-radius:4px;background:#26292a;box-shadow:-1px -1px var(--line)}
    .sortDemo .paneTitle{height:24px;margin:0 0 12px;flex:none}.sortDemo .paneTitle b{font-size:14px}.sortDemo .sortRow b{font-size:13px;font-weight:600}
    .sortDemo .paneTitle .close:hover{color:var(--paper)}.sortDemo .close svg{width:13px;height:13px}
    .sortDemo .scroller{position:relative;min-height:0;flex:1}
    .sortDemo .sortScroll{flex:0 1 auto}.sortDemo .sortScroll>.sortViewport{height:auto;max-height:var(--menuHeight,360px)}
    .sortDemo .short{--menuHeight:178px}
    .sortDemo .sortPane .line{margin:14px 0 13px}
    .sortDemo .sortRow{display:flex;align-items:center;justify-content:space-between;flex-wrap:wrap;gap:4px 8px}
    .sortDemo .sortKey{min-width:141px;height:30px;padding:0 10px 0 11px;font-weight:550;border-radius:8px;background:var(--rail);justify-content:space-between}
    .sortDemo .sortKey:is(:hover,[aria-expanded=true]){background:var(--hover)}
    .sortDemo .sortKey:active{background:var(--pressed)}
    .sortDemo .sortPane .segs{margin-top:9px;font-size:12px}
    .sortDemo .sortPane .segs:before{background:#ffffff20}
    .sortDemo .sortPane .segs button{padding:0 2px;min-width:0}
    .sortDemo .dateSource{color:var(--textSecondary);font-size:11.5px;line-height:16px;margin:6px 0 9px}
    .sortDemo [data-part=order]{padding-top:12px}
    .sortDemo .sortPane [data-part=order] .segs{margin-top:0;width:168px}
    .sortDemo .groupTitle small{color:var(--textSecondary);font-weight:400}
    .sortDemo .sortFoot button{font-size:12px;min-height:22px;color:var(--jade);gap:3px;border-radius:5px}
    .sortDemo .sortFoot button:enabled:hover{color:var(--paper);background:var(--hover)}
    .sortDemo .sortFoot button:disabled{color:var(--textSecondary)}
    .sortDemo .sortNotice{position:absolute;left:50%;bottom:24px;transform:translateX(-50%);padding:7px 14px;background:var(--surfaceSidebar);border-radius:20px;box-shadow:0 0 0 1px var(--line),0 4px 12px #0003;pointer-events:none;z-index:10}
    .sortDemo .sortNotice:empty{display:none}
    .sortDemo .popupDemo[role=menu]{border-radius:18px;min-width:154px;padding:6px;background:#26292af2}
    .sortDemo .popupDemo[role=menu] button{height:34px;padding:0 10px 0 12px;margin:0;border-radius:10px;gap:8px}
    .sortDemo .popupDemo[role=menu] button+button{margin-top:2px}
    .sortDemo .popupDemo[role=menu] button[aria-checked=true]{color:var(--selectionLabel);font-weight:600}
    .sortDemo .popupDemo[role=menu] button:is(:focus-visible,:hover){outline:none;background:var(--hover)}
    .sortDemo .popupDemo[role=menu] button:focus-visible{box-shadow:inset 0 0 0 1px color-mix(in srgb,var(--focus) 67%,transparent)}
    .sortDemo .popupDemo[role=menu] button .check{color:inherit}
    .sortDemo .popupDemo[role=menu] button .check svg{height:14px;width:14px}
    .sortDemo .find{flex:none;margin:0 0 6px}.sortDemo .treeArea{position:relative;flex:1;min-height:0;display:flex;flex-direction:column}
    .sortDemo .backTo{position:absolute;left:50%;bottom:8px;transform:translateX(-50%);height:29px;max-width:calc(100% - 16px);padding:0 10px;border-radius:999px;background:#000000d1;box-shadow:inset 0 0 0 1px #ffffff3d;color:var(--paper);font-size:12px;white-space:nowrap}
    .sortDemo .backTo.above{top:8px;bottom:auto}.sortDemo .backTo[hidden]{display:none}
    .sortDemo :is(.pick,.menuitem,.librow,.ghost,.groupTitle button,.album):enabled:hover{background:var(--hover)}
    .sortDemo :is(.pick,.menuitem,.librow,.ghost,.groupTitle button,.album):enabled:active{background:var(--pressed);transition:none}
    .sortDemo .sortViewport:focus-visible{outline-offset:-2px;border-radius:8px}
    .sortDemo .sortViewport button:focus-visible{outline-offset:-2px}
    .sortDemo .sortViewport{height:100%;overflow:hidden auto;overscroll-behavior:contain;color-scheme:dark}
    .sortDemo .sideScroll>.sortViewport,.sortDemo .sortScroll>.sortViewport{margin-inline-end:-9px;padding-inline-end:9px}
    .sortDemo [aria-expanded=true]:not(.branch)>svg.sm:last-child{transform:rotate(180deg)}
    .sortDemo .demoSide{background:linear-gradient(133deg,#26302e,#202625 73%);position:relative;z-index:2;box-shadow:none}
    .sortDemo.shelf .demoSide{border:1px solid var(--glass-edge);border-radius:17px;padding-top:10px;height:498px;width:268px;box-shadow:inset 0 1px .5px #ffffff13,0 11px 40px #0004}
    .sortDemo .librow{padding-left:9px;height:32px}.sortDemo .librow svg.sm{visibility:visible;width:12px}
    .sortDemo .search{height:31px;background:var(--hover)}.sortDemo .search input:focus-visible{outline:none}
    .sortDemo .cell{gap:2px;min-width:0;font-size:13.5px;padding-right:8px}.sortDemo .cell .branch svg{width:13px;height:13px}
    .sortDemo .cell .branch{display:grid;place-items:center;flex:0 0 21px;height:32px;border-radius:6px;color:var(--mist)}
    .sortDemo .cell .branch:hover,.sortDemo .cell .retry:hover{color:white}
    .sortDemo .cell .name svg{width:18px;height:18px;color:var(--mist)}.sortDemo .cell .name small{margin-left:auto}
    .sortDemo .cell.on .branch,.sortDemo .cell.on .name small{color:var(--jade)}
    .sortDemo .cell.on .name svg{width:20px;height:20px;margin-inline:-1px;color:var(--jade)}
    .sortDemo .cell:hover{background:var(--hover)}.sortDemo .cell.on:hover{background:var(--selectionHover)}
    .sortDemo .cell:has(button:enabled:active){background:var(--pressed)}
    .sortDemo .tree .cell:has(button:focus-visible){background:var(--highlightFill)}
    .sortDemo .tree .cell:has(button:focus-visible) :is(button,button svg,small){color:var(--highlightText)}
    .sortDemo .tree .cell button:focus-visible{outline-offset:-2px}
    .sortDemo .cell .retry{flex:none;width:22px;height:32px;justify-content:center;border-radius:6px;color:var(--mist)}
    .sortDemo .cell .retry svg{width:16px;height:16px}.sortDemo .cell .lock{height:13px;width:13px;color:var(--mist)}
    .sortDemo .cell .spin{animation-delay:.2s;opacity:0;animation-name:sortLoading}
    @keyframes sortLoading{from{opacity:1;transform:rotate(0)}to{opacity:1;transform:rotate(360deg)}}
    @media(prefers-reduced-motion:reduce){.sortDemo .cell .spin{opacity:1}}
    .sortDemo .section{letter-spacing:.025em}.sortDemo .sideScroll .section{line-height:15px;padding:4px 0 6px 11px}
    .sortDemo .sideScroll .cell+.section{padding-top:33px}.sortDemo .sideScroll{margin-bottom:6px}.sortDemo.shelf .sideScroll{margin-top:4px}
    .sortDemo .toolbar .glass button>svg:not(.sm){height:18px;width:18px}
    .sortDemo .toolbar .single{width:36px;padding:0;justify-content:center;border-radius:50%}
    .sortDemo .toolbar .glass:has([data-cmd=info]){width:80px;justify-content:space-between}
    .sortDemo .toolbar .glass:has([data-cmd=choose]){width:74px}.sortDemo .toolbar [data-cmd=choose]{width:100%}
    .sortDemo .album{height:36px;gap:6px;border-radius:11px;padding-inline:4px}.sortDemo .folderTitle{max-width:148px;text-overflow:ellipsis;overflow:hidden;white-space:nowrap}
    .sortDemo .album[aria-expanded=true]:not(:active){background:var(--selection)}
    .sortDemo .covers{display:grid;place-items:center;width:52px;height:34px}
    .sortDemo .covers img{grid-area:1/1;width:39px;height:26px;pointer-events:none;border-radius:4px;box-shadow:0 3px 4px #0006;outline:.85px solid #fffd;outline-offset:-.85px;transform:translateY(2px);transition:transform .16s ease-out}
    .sortDemo .covers img:not(:last-child){transform:translate(calc(var(--side)*4px),-1px) rotate(calc(var(--side)*9deg))}
    @media(prefers-reduced-motion:no-preference){
      .sortDemo .album[aria-expanded=true] img,.sortDemo .covers:hover img{transform:translateY(-1px) scale(1.04);transition-duration:.2s}
      .sortDemo .album[aria-expanded=true] img:not(:last-child),.sortDemo .covers:hover img:not(:last-child){transform:translate(calc(var(--side)*8px),-1px) rotate(calc(var(--side)*15deg)) scale(.94)}
    }
    @media(prefers-reduced-motion:reduce){.sortDemo .album[aria-expanded=true] .covers,.sortDemo .covers:hover{filter:brightness(1.08)}}
    .sortDemo .album svg{color:var(--mist)}.sortDemo .content .foot>i{height:16px;width:1px;background:var(--line)}
    .sortDemo .content>.foot{font-size:12.5px;margin-inline:16px}.sortDemo .content>.foot .ghost{padding:0 4px}
    .sortDemo .gridScroll{height:588px}
    .sortDemo #tiles{height:auto;overflow:visible;padding:0 16px 12px}.sortDemo .tiles{gap:18px 20px;margin:3px 0 10px}
    .sortDemo .groupTitle{height:44px;font-size:15px;gap:10px}.sortDemo .groupTitle button{padding:5px 7px;border-radius:7px}.sortDemo .groupTitle button:hover{background:#ffffff13;color:white}
    .sortDemo .tile{font-weight:400;gap:7px}.sortDemo .tile .pic>img{display:block}.sortDemo .tile>span svg{color:var(--mist)}
    .sortDemo .tile[aria-pressed=false]:hover .pic{outline:1px solid #ffffffa8;outline-offset:-1px}
    .sortDemo .tile[aria-pressed=false]:active .pic{outline:none;filter:brightness(.86)}
    .sortDemo .pic.stack{width:98%;align-self:center;transform:translateY(3px);box-shadow:0 2px 6px #0004,inset 0 0 0 3px #d6dfd9;background:#b9c8bd}
    .sortDemo .pic.stack::before,.sortDemo .pic.stack .leaf{position:absolute;inset:-4px 6px 10px;border-radius:8px;background:linear-gradient(#8d9e96,#506057);box-shadow:inset 0 .8px .3px #ffffff9c;content:''}
    .sortDemo .pic.stack .leaf{inset:-7px 13px 12px;background:linear-gradient(#56615d,#43534b)}
    .sortDemo .pic.stack img{border:3px solid #dadecf;object-fit:cover}
    .sortDemo .pic .rating,.sortDemo .pic .clip{position:absolute;bottom:6px;left:6px;display:flex;align-items:center;padding:2px 5px;gap:3px;color:#fff;background:#0a110fb8;backdrop-filter:blur(6px);font-size:11px;border-radius:6px}
    .sortDemo .rating svg{width:11px;height:11px;fill:#ffebbc;color:#ffebbc}
    .sortDemo .tile .mark{position:absolute;top:9px;right:9px;width:20px;height:20px;display:grid;place-items:center;background:#0003;box-shadow:0 0 4px #000;border:1px solid white;border-radius:50%}
    .sortDemo .tile[aria-pressed=true] .mark{background:var(--control);color:var(--controlMark);border-color:var(--selectionRing)}
    .sortDemo .tile .mark svg{width:15px;height:15px;stroke-width:2.5}
    .sortDemo .tile:focus-visible .mark{outline:1px solid var(--focus);outline-offset:2px}
    .sortDemo .tile[aria-pressed=true] .pic.stack+span,.sortDemo .tile[aria-pressed=true] .pic.stack+span svg{color:var(--selectionLabel)}
    .sortDemo .popupDemo{position:absolute;max-width:430px;min-width:204px;z-index:12;padding:10px}.sortDemo .popupDemo h3{padding:3px 8px 8px}
    .sortDemo .popupDemo .menuitem{gap:10px;white-space:nowrap;display:flex}.sortDemo .popupDemo .menuitem .check{margin-left:auto;color:var(--jade)}
    .sortDemo .popupDemo img{width:100%;border-radius:9px}.sortDemo .popupDemo p{padding:4px 8px;color:var(--mist)}
    .sortDemo .popupDemo .action{margin:10px 4px 3px;min-height:31px}.sortDemo .empty{height:310px;display:grid;place-content:center;text-align:center;color:var(--mist)}
    .sortDemo .empty .action{margin:16px auto}.sortDemo .restore{margin-top:16px}
    @media(prefers-contrast:more),(prefers-reduced-transparency:reduce){.sortDemo .sortPane,.sortDemo .demoSide{background:#232b28}}
  </style>`)
  const images=window.exhibit
  const albums=['海岸漫游','暮色将至','雪山来信','海风与岛屿','旅途手记','初选','精修','交付']
  const days=['2026-10-18','2026-10-17','2026-09-24','2026-06-15','2025-11-09','2025-02-16','']
  const records=[]
  const sets=[[1,3,5,0],[7,2,9,10],[11,4,6,8],[12,13,21],[14,15,19],[16,17,18],[20]]
  sets.forEach((ids,day)=>{
    if(day<5)records.push({name:['1 初选','2 精修','10 交付','旅行日记','山谷'][day],photo:images[[11,6,18,20,14][day]],dir:true,date:days[day],rating:0})
    ids.forEach(id=>records.push({name:images[id].name,photo:images[id],date:days[day],rating:images[id].rating}))
  })
  // 模拟旧照片和文件夹在同一天加入，保留同一时刻和日期缺失的项目。
  const addedDays=['2026-12-30','2026-12-29','2026-12-14','2026-12-02','2026-11-23','2026-11-22']
  const createdDays=['2025-08-11','2026-01-03','2026-02-01','2026-06-17','2026-09-22','2026-10-18']
  const modifiedDays=['2026-11-13','2026-11-14','2026-11-18','2026-11-19','2026-11-20','2026-11-21']
  records.forEach((m,i)=>{
    const stamp=day=>m.date && day ? day+'T'+(10+i%4)+':00:00' : ''
    m.id=i
    m.added=stamp(addedDays[i%addedDays.length])
    m.created=stamp(m.dir?m.date:createdDays[(i*5+2)%createdDays.length])
    m.modified=stamp(modifiedDays[Math.floor(i/2)%modifiedDays.length])
    m.taken=m.dir?(m.created||m.modified):stamp(m.date)
  })
  let album=gallery?albums[0]:'示例素材', filter=0, columns=5, picking=false, picked=new Set(), groups=[]
  const panelState=new Map(), popup=q('.popupDemo')
  let popupAnchor=null,noticeTimer
  function announceSort(key){
    const message=q('.sortNotice')
    message.textContent='已按'+key.name+'排序'
    clearTimeout(noticeTimer)
    noticeTimer=setTimeout(()=>{message.textContent=''},1400)
  }
  function dismissPopup(restore=false){
    popup.hidden=true
    popupAnchor?.setAttribute('aria-expanded','false')
    if(restore)popupAnchor?.focus({preventScroll:true})
    popupAnchor=null
    popup.removeAttribute('role')
    popup.removeAttribute('aria-label')
  }
  const dateTitle=(date)=>{
    if(!date)return '日期未知'
    const [y,m,d]=date.split('-')
    return y+'年'+(m?+m+'月':'')+(d?+d+'日 周'+'日一二三四五六'[new Date(date+'T12:00:00').getDay()]:'')
  }
  function makeGroups(s){
    const field=keys[s.key].field
    const kind=r=>s.basis?bases[s.basis][1]:r.dir?'added':'taken'
    const stampOf=r=>r[kind(r)]
    const ago=r=>Math.round((Date.parse(today)-Date.parse(stampOf(r).slice(0,10)))/864e5)
    // 同一组的代号相同，字母越大越新。单独放的文件夹和缺日期的另排。
    const code=r=>{
      if(!s.unit)return ''
      if(s.basis===2&&r.dir)return 'folders'
      if(!stampOf(r))return ''
      if(s.unit===1){
        const n=ago(r)
        if(n<=30)return n<0?'~5今天以后':n===0?'~4今天':n===1?'~3昨天':n<=7?'~2过去 7 天':'~1过去 30 天'
      }
      return stampOf(r).slice(0,[0,7,10,7,4][s.unit])
    }
    const heading=(c,items)=>{
      const kinds=['taken','added','created','modified'].filter(k=>items.some(r=>kind(r)===k))
      const missing=c===''||c==='folders'
      return {title:c==='folders'?'文件夹':c[0]==='~'?c.slice(2):dateTitle(c),detail:kinds.map(k=>missing?'没有'+kindName[k]+'时间':kindName[k]).join('、'),items}
    }
    const pool=album===albums[0]?records:album==='图片'?records.filter(i=>i.dir):records.filter(i=>!i.dir&&(i.id+album.length)%3!==0)
    const filtered=pool.filter(r=>[true,r.dir,!r.dir&&!r.photo.video,r.photo.video,r.rating>=4][filter])
    const byName=(a,b)=>a.name.localeCompare(b.name,'zh-CN',{numeric:true})
    const order=(a,b)=>{
      if(!s.unit&&!!a.dir!==!!b.dir)return a.dir?-1:1
      if(field&&!!a[field]!==!!b[field])return a[field]?-1:1
      const value=field?a[field].localeCompare(b[field]):s.key===0?byName(a,b):a.rating-b.rating
      return (s.dir?-value:value)||byName(a,b)
    }
    const map=new Map()
    for(const r of filtered.sort(order)){
      const key=code(r);if(!map.has(key))map.set(key,[]);map.get(key).push(r)
    }
    const place=c=>c==='folders'?0:c?1:2
    return [...map].sort(([a],[b])=>place(a)-place(b)||(s.order?-1:1)*(a<b?-1:1)).map(([c,items])=>heading(c,items))
  }
  function drawGrid(){
    const s=panelState.get(q('.sortPane'))
    groups=makeGroups(s)
    if(!gallery)return
    const active=document.activeElement.closest('#tiles button')?.dataset
    const key=keys[s.key]
    const title=r=>key.field?r.name+' · '+key.name+' '+(r[key.field].replace('T',' ')||'日期未知'):r.name
    const tile=r=>'<button class="tile" data-id="'+r.id+'" aria-pressed="'+picked.has(r.id)+'" title="'+title(r)+'"><div class="pic '+(r.dir?'stack':'')+'">'+
      (r.dir?'<div class="leaf"></div>':'')+'<img alt="" draggable="false" src="'+r.photo.src+'">'+
      (r.rating?'<div class="rating">'+glyph('star')+r.rating+'</div>':r.photo.video?'<div class="clip">▶ 00:10</div>':'')+
      (picking?'<i class="mark">'+(picked.has(r.id)?check:'')+'</i>':'')+'</div><span>'+(r.dir?folder:'')+r.name+'</span></button>'
    q('#tiles').innerHTML=groups.map(({title,detail,items},i)=>
      (s.unit?'<div class="groupTitle">'+title+'<small>· '+detail+' · '+items.length+'</small><span class="grow"></span><button data-group="'+i+'">'+(items.every(r=>picked.has(r.id))?'取消本组':'全选本组')+'</button></div>':'')+
      '<div class="tiles" style="grid-template-columns:repeat('+columns+',minmax(0,1fr))">'+items.map(tile).join('')+'</div>').join('')||
      '<div class="empty">未找到符合条件的项目<button data-cmd="clear" class="action">清除筛选</button></div>'
    q('#tiles').style.paddingTop=s.unit?'0':'16px'
    const shown=groups.flatMap(g=>g.items), files=shown.filter(r=>picked.has(r.id))
    const counts=rows=>[rows.filter(r=>r.dir).length+' 个文件夹',rows.filter(r=>!r.dir&&!r.photo.video).length+' 张照片',rows.filter(r=>r.photo.video).length+' 段视频'].filter(t=>!t.startsWith('0 ')).join(' · ')
    q('.counts').textContent=files.length?'已选 '+files.length+' 项　'+counts(files):counts(shown)||'0 项'
    q('[data-cmd=all] span').textContent=files.length&&files.length===shown.length?'取消全选':'全选'
    q('[data-cmd=all]').disabled=!shown.length
    q('[data-cmd=choose]').textContent=picking?'取消':'选择'
    q('[data-cmd=filter]').classList.toggle('active',!!filter)
    q('.folderTitle').textContent=album
    const covers=q('.covers')
    if(covers.dataset.album!==album){
      covers.dataset.album=album
      covers.innerHTML=album==='图片'?folder:[2,1,0].map(i=>'<img alt="" style="--side:'+(i===1?-1:1)+'" src="'+images[(i+7+Math.max(0,albums.indexOf(album)))%images.length].thumb+'">').join('')
    }
    if(active?.id)q('[data-id="'+active.id+'"]')?.focus({preventScroll:true})
    else if(active?.group)q('[data-group="'+active.group+'"]')?.focus({preventScroll:true})
  }
  function updatePane(pane) {
    const s=panelState.get(pane)
    const key=keys[s.key], independent=!!s.unit
    const label=independent?'组内排序':'排序方式'
    const trigger=q('[data-cmd=sortKey]',pane),dateKey=q('.dateKey',pane),reset=q('[data-cmd=reset]',pane)
    q('.sortLabel',pane).textContent=label
    q('span',trigger).textContent=key.name
    trigger.setAttribute('aria-label',label+'，'+key.name)
    q('span',dateKey).textContent=bases[s.basis][0]
    dateKey.setAttribute('aria-label','分组日期，'+bases[s.basis][0]+'。'+bases[s.basis][2])
    q('.dateSource',pane).textContent=bases[s.basis][2]
    const shouldRefocus=reset===document.activeElement&&!s.key&&!s.dir
    reset.disabled=!s.key&&!s.dir
    if(shouldRefocus)trigger.focus()
    q('[data-part=order]',pane).hidden=!independent
    each('[data-seg]',el=>{
      const part=el.dataset.seg
      each('button',btn=>{
        const index=+btn.dataset.value
        if(part==='dir')btn.textContent=(key.directions||dirs)[index]
        btn.classList.toggle('sel',s[part]===index)
      },el)
    },pane)
    if(gallery){drawGrid();q('.toolbar [data-cmd=sort] span').textContent=s.unit?ways[s.unit]:'排序与分组'}
    const dates=gallery&&s.unit&&groups.length>=6?groups:[]
    q('[data-cmd=jump]',pane).hidden=!dates.length
    q('[data-cmd=jump]',pane).setAttribute('aria-expanded',false)
    q('.jumpList',pane).hidden=true
    q('.jumpList',pane).innerHTML=dates.map(({title},i)=>'<button class="pick" data-date="'+i+'">'+title+'</button>').join('')
  }
  each('.sortPane',(pane,n)=>{
    let s=defaults()
    if(!gallery && n===0){s.basis=1;s.key=2;s.dir=1}
    panelState.set(pane,s)
    updatePane(pane)
  })
  if(gallery){
    q('[data-cmd=sort]').classList.add('active')
    q('input[type=range]').oninput=e=>{columns=10-e.target.value;drawGrid()}
  }
  const expanded=new Set(gallery?['图片',albums[0]]:['相机存储卡','图片','示例素材','喜欢','test'])
  let retry=0, retryTimer
  const favorites=['喜欢','folder',[['test','folder',['山间']]]]
  const treeData=[
    ['个人收藏',[
      ['本机','home',['文稿','影片']],['桌面','desktop',['草稿']],['下载','download',['摄影素材']],
      ['图片','photo',[
        ...(gallery?[[albums[0],'folder',['1 初选','2 精修','10 交付',favorites]]]:[['示例素材','folder',['旅行',favorites]],albums[0]]),
        albums[1],albums[2],
      ]]
    ]],
    ['位置',[
      ['Macintosh HD','drive',['应用程序','用户']],['相机存储卡','drive',['DCIM','PRIVATE']],
      ...(gallery?[]:[['工作室','drive',['项目','归档']],'暂存','旅行 2025','旅行 2024'])
    ]]
  ]
  const pathsByName=new Map()
  function indexBranch(node,path=[]){
    const [name,,children]=typeof node==='string'?[node]:node
    const branch=[...path,name]
    pathsByName.set(name,branch)
    children?.forEach(child=>indexBranch(child,branch))
  }
  treeData.forEach(([,items])=>items.forEach(item=>indexBranch(item)))
  function reveal(name){
    const path=pathsByName.get(name)
    const target=path.slice(0,-1)
    for(const item of target){expanded.delete(item);expanded.add(item)}
    drawTree()
    const row=q('.tree [data-folder="'+name+'"]')
    row?.scrollIntoView({block:'nearest'})
    row?.focus({preventScroll:true})
  }
  // 当前目录在眼前时不提示。滚走后在对应的上边或下边浮出「回到 名称」。
  function trackAlbum(){
    const back=q('.backTo'),view=q('.sideScroll .sortViewport'),row=q('.tree [data-folder="'+album+'"]')
    if(!back||!view)return
    const box=view.getBoundingClientRect(),at=row?.getBoundingClientRect(),middle=at&&(at.top+at.bottom)/2
    const above=!!at&&middle<box.top,below=!!at&&middle>box.bottom
    back.hidden=!pathsByName.has(album)||!!q('input[type=search]').value.trim()||!!at&&!above&&!below
    back.classList.toggle('above',above)
    back.textContent=(above?'↑ ':below?'↓ ':'')+'回到 '+album
  }
  function drawTree(){
    const previous=document.activeElement.closest('.tree button')?.dataset
    const query=q('input[type=search]').value.trim().toLowerCase()
    const row=(item,level=0)=>{
      const [name,icon,children]=typeof item==='string'?[item,'folder']:item
      const blocked=!gallery&&name==='相机存储卡'&&retry!==2,open=expanded.has(name)||!!query&&!blocked
      const inner=children&&open&&!blocked?children.map(node=>row(node,level+1)).join(''):''
      if(query&&!name.toLowerCase().includes(query)&&!inner)return ''
      const reading=open&&blocked&&retry===1
      return '<div class="cell '+(album===name?'on':'')+'" data-depth="'+level+'" style="padding-left:'+14*level+'px">'+
        (children?'<button class="branch '+(open?'expanded':'')+'" data-branch="'+name+'" aria-label="'+(open?'收起':'展开')+name+'" aria-expanded="'+open+'">'+(reading?'<i class="spin" role="status" aria-label="正在读取"></i>':glyph('chev','sm'))+'</button>':'<span class="branch"></span>')+
        '<button class="name" title="'+name+'" data-folder="'+name+'" aria-current="'+(name===album)+'">'+glyph(icon)+'<span>'+name+'</span>'+(name===albums[0]?'<small>22</small>':name==='示例素材'?'<small>1</small>':'')+'</button>'+
        (open&&blocked&&!reading?glyph('lock','lock')+'<button class="retry" aria-label="没有权限，重试" title="没有权限 · 重试" data-cmd="retry">'+glyph('reload')+'</button>':'')+'</div>'+inner
    }
    q('.tree').innerHTML=treeData.map(([title,list])=>{
      const rows=list.map(r=>row(r)).join('');return rows?'<div class="section">'+title+'</div>'+rows:''
    }).join('')||'<div class="section">没有匹配的文件夹</div>'
    if(previous){
      const selector=previous.branch?'[data-branch="'+previous.branch+'"]':'[data-folder="'+(previous.folder||'相机存储卡')+'"]'
      q(selector,q('.tree'))?.focus({preventScroll:true})
    }
    trackAlbum()
  }
  drawTree()
  q('input[type=search]').oninput=drawTree
  q('.latest').innerHTML=albums.slice(0,3).map(a=>'<button data-folder="'+a+'" class="librow">'+folder+a+'</button>').join('')
  function sortOpen(visible, focus=false){
    if(!gallery)return
    const button=q('[data-cmd=sort]'),pane=q('.sortPane')
    dismissPopup()
    pane.hidden=!visible
    button.classList.toggle('active',visible);button.setAttribute('aria-expanded',visible)
    if(visible) {
      const anchor=q('.toolbar')
      const scale=anchor.getBoundingClientRect().width/anchor.offsetWidth
      pane.style.left=Math.max(12,Math.min(anchor.offsetWidth-pane.offsetWidth-12,(button.getBoundingClientRect().left-anchor.getBoundingClientRect().left)/scale+(button.offsetWidth-pane.offsetWidth)/2))+'px'
      pane.style.top='54px'
    }
    if(focus)button.focus({preventScroll:true})
  }
  function openAlbum(name){
    if(name==='相机存储卡'&&!gallery&&retry<2){expanded.add(name);drawTree();return}
    album=name;dismissPopup(true);drawTree()
    if(!gallery)return
    filter=0;picked.clear();picking=false
    // 排序与分组沿用面板当前选择，切换目录仅重置筛选和勾选。
    updatePane(q('.sortPane'));q('.gridScroll .sortViewport').scrollTop=0
  }
  function menu(btn,label,items,selected,attribute){
    const rows=items.map((name,i)=>
      '<button class="menuitem" role="menuitemradio" tabindex="-1" aria-checked="'+(i===selected)+'" data-'+attribute+'="'+i+'">'+name+
      (i===selected?'<span class="check">'+check+'</span>':'')+'</button>')
    pop(btn,rows.join(''),label)
  }
  function pop(btn,body,menuLabel){
    if(popup.contains(btn))btn=popupAnchor
    if(gallery&&!btn.closest('.sortPane'))sortOpen(false)
    if(menuLabel){
      popup.setAttribute('role','menu')
      popup.setAttribute('aria-label',menuLabel)
    }
    popupAnchor=btn
    btn.setAttribute('aria-expanded','true')
    popup.innerHTML=body;popup.hidden=false
    const area=root.getBoundingClientRect(),rect=btn.getBoundingClientRect(),scale=area.width/root.offsetWidth
    const x=(rect.left-area.left)/scale, y=(rect.bottom-area.top)/scale+7
    popup.style.left=Math.max(10,Math.min(root.offsetWidth-popup.offsetWidth-12,x))+'px'
    popup.style.top=Math.max(8,y+popup.offsetHeight>root.offsetHeight-8?y-14-btn.offsetHeight-popup.offsetHeight:y)+'px'
    const first=q('[aria-pressed=true],[aria-checked=true]',popup)||q('button:not(:disabled),a',popup)
    first?.focus({preventScroll:true})
  }
  function openMedia(r){
    if(r.dir){openAlbum(r.name);return}
    pop(q('.content [data-cmd=info]'),'<h3>'+r.name+'</h3><img src="'+r.photo.src+'"><p>'+dateTitle(r.date)+'　'+r.photo.camera+'　'+r.photo.focal+'</p><button class="action" data-cmd="close">关闭</button>')
  }
  function choose(rows){
    picking=true
    let clear=rows.every(r=>picked.has(r.id))
    rows.forEach(r=>clear?picked.delete(r.id):picked.add(r.id))
    drawGrid()
  }
  root.onclick=e=>{
    const btn=e.target.closest('button')
    if(!popup.contains(e.target)){
      const toggled=btn&&btn===popupAnchor
      dismissPopup()
      if(toggled)return
      if(gallery&&!e.target.closest('.sortPane,[data-cmd=sort]'))sortOpen(false)
    }
    if(!btn||btn.disabled)return
    const d=btn.dataset,pane=('key' in d||'basis' in d?popupAnchor:btn).closest('.sortPane')
    if(pane){
      const s=panelState.get(pane)
      if(d.cmd==='closeSort'){
        if(gallery)sortOpen(false,true)
        else{
          pane.hidden=true
          pane.insertAdjacentHTML('afterend','<button class="restore action" data-cmd="restore">'+glyph('arrange')+'排序与分组</button>')
          pane.nextElementSibling.focus({preventScroll:true})
        }
        return
      }
      if(d.cmd==='sortKey'){
        menu(btn,q('.sortLabel',pane).textContent,keys.map(k=>k.name),s.key,'key')
        return
      }
      if(d.cmd==='dateKey'){
        menu(btn,'分组日期',bases.map(b=>b[0]),s.basis,'basis')
        return
      }
      if(d.cmd==='jump'){
        const list=q('.jumpList',pane);list.hidden=!list.hidden
        btn.setAttribute('aria-expanded',!list.hidden)
        if(!list.hidden){
          const scroll=q('.sortViewport',pane),first=list.firstElementChild
          const rect=scroll.getBoundingClientRect(),scale=rect.height/scroll.offsetHeight
          scroll.scrollTop+=Math.max(0,Math.ceil((first.getBoundingClientRect().bottom-rect.bottom)/scale))
          if(e.detail===0)first.focus({preventScroll:true})
        }
        return
      }
      if('date' in d){
        if(gallery){
          const target=q('#tiles').querySelectorAll('.groupTitle')[d.date]
          sortOpen(false,true)
          if(target)q('.gridScroll .sortViewport').scrollTop=target.offsetTop
        }else{
          q('.jumpList',pane).hidden=true
          q('[data-cmd=jump]',pane).setAttribute('aria-expanded',false)
          q('[data-cmd=jump]',pane).focus({preventScroll:true})
        }
        return
      }
      if(d.cmd==='reset'){s.key=0;s.dir=0}
      else if('key' in d){
        dismissPopup(true)
        if(s.key===+d.key)return
        s.key=+d.key
        s.dir=keys[s.key].descending?1:0
        announceSort(keys[s.key])
      }
      else if('basis' in d){dismissPopup(true);s.basis=+d.basis}
      else if('value' in d)s[btn.parentElement.dataset.seg]=+d.value
      updatePane(pane)
      if(gallery)q('.gridScroll .sortViewport').scrollTop=0
      return
    }
    if('branch' in d){
      if(d.branch==='相机存储卡'&&retry===1){clearTimeout(retryTimer);retry=0}
      if(expanded.has(d.branch)){
        for(const branch of expanded)if(pathsByName.get(branch).includes(d.branch))expanded.delete(branch)
      }else expanded.add(d.branch)
      drawTree();q('[data-branch="'+d.branch+'"]')?.focus({preventScroll:true})
    } else if(d.folder)openAlbum(d.folder)
    else if('group' in d)choose(groups[d.group].items)
    else if('filter' in d){
      filter=+d.filter;dismissPopup(true);updatePane(q('.sortPane'));q('.gridScroll .sortViewport').scrollTop=0
    } else if('id' in d) {
      const item=records[d.id];if(picking||e.shiftKey||e.metaKey)choose([item]);else openMedia(item)
    } else switch(d.cmd){
      case 'locate':reveal(album);break
      case 'height':{
        const short=q('#heightDemo').classList.toggle('short')
        btn.setAttribute('aria-expanded',!short)
        q('span',btn).textContent=short?'短窗 · 固定标题':'按文件名浏览每组内容'
        q('p',btn.closest('article')).textContent=short?'向下滚动查看分组，点上方标题切换窗口高度。':'组内和组间可分别排序。点标题切换短窗。'
        break
      }
      case 'sort':
        sortOpen(q('.sortPane').hidden)
        if(!q('.sortPane').hidden&&e.detail===0)q('[data-seg=unit] .sel').focus()
        break
      case 'restore':{
        const restored=q('.sortPane',btn.parentElement)
        restored.hidden=false;btn.remove();q('.close',restored).focus({preventScroll:true})
        break
      }
      case 'retry':
        retry=1;drawTree()
        retryTimer=setTimeout(()=>{if(root.isConnected){retry=2;drawTree();q('[data-folder=DCIM]')?.scrollIntoView({block:'nearest'})}},1150)
        break
      case 'open':case 'path':
        pop(btn,'<h3>打开文件夹</h3>'+['图片',...albums.slice(0,3)].map(n=>'<button class="menuitem" data-folder="'+n+'">'+folder+n+'</button>').join(''));break
      case 'recent':
        q('.latest').hidden=!q('.latest').hidden
        btn.setAttribute('aria-expanded',!q('.latest').hidden);break
      case 'sidebar':
        q('.demoSide').hidden=true
        q('.toolbar').insertAdjacentHTML('afterbegin','<button data-cmd="restoreSide" aria-label="展开侧栏">'+glyph('side')+'</button>')
        q('[data-cmd=restoreSide]').focus({preventScroll:true});break
      case 'restoreSide':q('.demoSide').hidden=false;btn.remove();q('[data-cmd=sidebar]').focus({preventScroll:true});break
      case 'keys':pop(btn,'<h3>快捷键</h3><p>↑ ↓　移动焦点</p><p>← →　收起与展开</p><p>↵　打开目录</p><p>'+keyMarkup(2)+'　关闭弹层</p><a href="#component/21">查看键帽组件 →</a>');break
      case 'settings':pop(btn,'<h3>设置</h3><a class="action" href="#component/0">查看组件文档</a>');break
      case 'filter':
        pop(btn,'<h3>筛选</h3>'+['全部','文件夹','照片','视频','四星及以上'].map((label,i)=>'<button class="menuitem" data-filter="'+i+'" aria-pressed="'+(filter===i)+'">'+label+(filter===i?'<span class="check">'+check+'</span>':'')+'</button>').join(''));break
      case 'back':openAlbum(album==='图片'?albums[0]:'图片');break
      case 'clear':filter=0;updatePane(q('.sortPane'));q('[data-cmd=filter]').focus({preventScroll:true});break
      case 'all':choose(groups.flatMap(g=>g.items));break
      case 'choose':picking=!picking;picked.clear();drawGrid();break
      case 'close':dismissPopup(true);break
      case 'info':
        pop(btn,'<h3>'+album+'</h3><p>'+q('.counts').textContent+'</p><p>'+(basis(panelState.get(q('.sortPane')))||'不分组')+'</p>');break
      case 'more':
        pop(btn,'<button class="menuitem" data-cmd="open">'+glyph('open')+'打开文件夹…</button><button class="menuitem" data-cmd="keys">'+glyph('keys')+'快捷键</button>');break
      case 'play':case 'options':parent.galleryNavigate('#component/1');break
    }
  }
  q('.demoSide').onkeydown=e=>{
    const cell=e.target.closest('.cell');if(!cell)return
    const rows=[...q('.tree').querySelectorAll('.cell')],i=rows.indexOf(cell),branch=q('[data-branch]',cell)
    if(e.key==='ArrowUp'||e.key==='ArrowDown'){
      e.preventDefault();rows[i+(e.key==='ArrowDown'?1:-1)]?.querySelector('.name, .retry')?.focus()
    }else if(e.key==='ArrowRight'||e.key==='ArrowLeft'){
      e.preventDefault()
      const right=e.key==='ArrowRight',depth=+cell.dataset.depth
      if(branch&&right!==(branch.getAttribute('aria-expanded')==='true')){
        branch.click()
        q('.name',q('[data-branch="'+branch.dataset.branch+'"]').parentElement).focus()
      }else if(right){
        const child=rows[i+1]
        if(child&&+child.dataset.depth>depth)q('.name',child).focus()
        else q('.retry',cell)?.focus()
      }else{
        rows.slice(0,i).reverse().find(r=>+r.dataset.depth<depth)?.querySelector('.name').focus()
      }
    }
  }
  root.onkeydown=e=>{
    const pane=e.target.closest('.sortPane')
    if(e.target.matches('[aria-haspopup=menu]')&&['ArrowDown','ArrowUp'].includes(e.key)){
      e.preventDefault();e.target.click();return
    }
    if(e.key==='Tab'&&popup.getAttribute('role')==='menu')dismissPopup(true)
    const list=e.target.closest('.popupDemo,.jumpList')
    if(list&&['ArrowDown','ArrowUp','Home','End'].includes(e.key)){
      const items=[...list.querySelectorAll('button:enabled')]
      const i=items.indexOf(e.target)
      e.preventDefault()
      items[e.key==='Home'?0:e.key==='End'?items.length-1:i+(e.key==='ArrowDown'?1:-1)]?.focus()
      return
    }
    if(e.key!=='Escape')return
    if(!popup.hidden)dismissPopup(true)
    else if(pane&&!q('.jumpList',pane).hidden){
      const jump=q('[data-cmd=jump]',pane)
      jump.click();jump.focus()
    }
    else if(gallery&&!q('.sortPane').hidden)sortOpen(false,true)
    else if(picking){picked.clear();picking=false;drawGrid()}
    else pane?.querySelector('.close').click()
  }
  each('.sortScroll .sortViewport',viewport=>viewport.addEventListener('scroll',()=>{
    if(popupAnchor&&viewport.contains(popupAnchor))dismissPopup(true)
  },{passive:true}))
  if(gallery)sortOpen(true)
  else q('.sideScroll .sortViewport').scrollTop=q('[data-branch=图片]').parentElement.offsetTop-4
  q('.sideScroll .sortViewport').addEventListener('scroll',trackAlbum,{passive:true})
  trackAlbum()
  root.focus({preventScroll:true})
}
