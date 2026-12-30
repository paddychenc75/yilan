// 业务视图中可独立复用的浏览、筛选、状态控件。每个示例只持有自己的状态。
;(() => {
  Object.assign(paths,{
    manyTiles:'M3 3h4v4H3zM10 3h4v4h-4zM17 3h4v4h-4zM3 10h4v4H3zM10 10h4v4h-4zM17 10h4v4h-4zM3 17h4v4H3zM10 17h4v4h-4zM17 17h4v4h-4z',
    fewTiles:'M3 3h7v7H3zM14 3h7v7h-7zM3 14h7v7H3zM14 14h7v7h-7z',
    dateBox:'M3 5h18v16H3zM7 3v4m10-4v4M3 10h18M7 14h2m3 0h2M7 17h2',
    filesCount:'M4 8h16M4 16h16M10 3 7 21M17 3l-3 18',
    warningState:'M12 3 2 20h20ZM12 9v5m0 3v.1',
    filterState:'M12 2a10 10 0 1 0 0 20 10 10 0 1 0 0-20M6 9h12m-10 3h8m-6 3h4'
  })
  const group='浏览与筛选'
  registerComponent({
    name:'缩略图尺寸',api:'GridSizeSlider',group,icon:'manyTiles',terms:'网格 大小 缩小 放大 GridBarLayout GridInfoBar',
    source:'GridChrome',test:'GridChromeTests',desc:'切换网格中缩略图的目标边长。缩略图越大，每行容纳的图片越少。',
    dims:'轨道 82 × 3 · 滑块 12',timing:'五档吸附',
    rules:'两侧图标分别缩小和放大。默认 160 pt，另有 104、132、196 和 232 pt 四档。',
    interaction:'点击两端、拖动滑块，或聚焦后用方向键逐档调整。示例只改变左侧照片的相对大小。',
    code:'GridSizeSlider(size: size, onSize: resizeGrid)',
    input:'当前 GridSize 和 onSize。',output:'回传所选档位，列数与偏好由网格管理。',check:'首尾不越界，读屏能知道当前是五档中的第几档。',
    variants:['默认','最小','最大','停用'],
    render(root,i,notify,compact){
      const sizes=[104,132,160,196,232]
      root.innerHTML='<div class="sizeDemo"><button aria-label="缩小缩略图">'+ico('manyTiles')+'</button><input type="range" min="0" max="4" step="1" aria-label="缩略图大小"><button aria-label="放大缩略图">'+ico('fewTiles')+'</button></div>'
      const [smaller,slider,larger]=root.firstChild.children
      slider.value=[2,0,4,2][i]
      const draw=()=>{
        const level=slider.valueAsNumber
        slider.style.setProperty('--fraction',level*25+'%')
        slider.setAttribute('aria-valuetext',(level+1)+' / 5，'+sizes[level]+' 点')
        if(!compact)root.closest('.studio').querySelector('.prints').style.scale=String(.75+level*.125)
        notify('缩略图边长 · '+sizes[level]+' pt')
      }
      smaller.onclick=()=>{slider.stepDown();draw()}
      larger.onclick=()=>{slider.stepUp();draw()}
      slider.oninput=draw
      if(i===3)for(const item of root.firstChild.children)item.disabled=true
      draw()
    }
  })
  registerComponent({
    name:'浏览计数',api:'CounterPill',icon:'filesCount',group,terms:'序号 索引 计数器 总数 网格 GridCounterPill CounterText SortMarkButton PreviewTag',
    source:'TitleBarControls',test:'TopBarLayoutTests',desc:'查看大图时显示当前位置与总数。网格按选择范围改为数量摘要。',
    dims:'高 32 · 等宽数字 12.5',timing:'随选择同步',
    rules:'序号从 1 开始，斜线降低对比度。空间不足时隐藏总数，悬停仍能读出完整进度。',
    interaction:'点击两边的示例翻页键，检查首尾禁用和数字对齐。排序标记与未排序时的计数颜色不同。',
    code:'CounterPill(index: currentIndex, total: items.count, short: narrow)',
    input:'从 0 开始的索引、总数、可选星级、标签和排序标记。',output:'计数本身只读，排序标记有独立的回调。',check:'短格式和完整格式读出相同的位置，不逐个读斜线。',
    variants:['常规','紧凑','自定义排序','末项'],
    render(root,i,notify){
      let number=i===3?124:9
      root.innerHTML='<div class="countExample"><button aria-label="上一张">'+ico('prev')+'</button><output></output><button aria-label="下一张">'+ico('next')+'</button></div>'
      const [back,out,next]=root.firstChild.children
      function draw(){
        back.disabled=number===1;next.disabled=number===124
        out.innerHTML=number+(i===1?'':'<i> / </i>124')
        out.classList.toggle('sorted',i===2)
        out.title=number+' / 124'
        out.setAttribute('aria-label','第 '+number+' 个，共 124 个')
      }
      back.onclick=()=>{number--;draw();notify(out.title)}
      next.onclick=()=>{number++;draw();notify(out.title)}
      draw()
    }
  })
  registerComponent({
    name:'筛选分段',api:'ComparisonSegments',icon:'split',group,terms:'星级 仅此星级 及以上 类型 TypeSegments MediaFilter ComparisonSegment',
    source:'FilterViews',test:'TypeFilterTests',desc:'星级筛选区分「及以上」与「仅此星级」。类型分段显示每类文件的数量。',
    rules:'比较分段内缩 3 pt，外圆角 9 pt，内圆角 6 pt。选到最高级别时两种条件等价，只显示「5 星」。',
    interaction:'点击或用左右方向键切换条件。未评定星级时，选项不显示具体数字。',
    dims:'比较高 26 · 类型内高 27',timing:'单选',
    code:'ComparisonSegments(level: level, selected: comparison, onSelect: choose)',
    examples:[null,null,null,'TypeSegments(selection: type, counts: counts, onSelect: filter, focus: $focus)'],
    input:'评分、比较方式及选中回调。类型分段接收筛选值、计数与焦点绑定。',output:'回传选项，外层更新结果。',check:'最高星不重复显示等价条件，切换类型不修改星级。',
    variants:['三星','未选星级','五星','文件类型'],
    render(root,i,notify){
      if(i===2){root.innerHTML='<span class="filterFive">5 星</span>';return}
      const labels=[['3 星及以上','仅 3 星'],['及以上','仅此星级'],[],['全部 24','图片 18','视频 6']][i]
      root.innerHTML='<div class="segs compareExample" role="radiogroup" aria-label="'+(i===3?'类型':'星级比较方式')+'">'+rbuttons(labels)+'</div>'
      root.firstChild.classList.toggle('mediaType',i===3)
      bindSegments(root.firstChild,k=>notify('当前条件 · '+labels[k]))
    }
  })
  registerComponent({
    name:'拍摄日期行',api:'CaptureListRow',icon:'dateBox',group,terms:'月份 日期 半选 CaptureCheckbox CaptureMoreRow CaptureRowHeader CaptureLoadingRow CaptureFilterGroup',
    source:'CaptureFilterViews',test:'CapturePanelTests',desc:'月份行将全选与展开分开。展开后按日期细选，月份自动汇总勾选状态。',
    rules:'14 pt 方框用勾号和横线区分全选与部分选择，数量靠右。展开箭头只在有下级时显示。',
    interaction:'点月份文字展开或收起。勾选单日检查月份状态，用月份复选框全选或清空。',
    dims:'方框 14 · 圆角 4.5',timing:'父子联动',
    code:'CaptureListRow(check: check, disclosure: expanded, title: "6 月", count: 18,\n    onDisclosure: toggleMonth, action: selectMonth)',
    input:'勾选值、标题、数量及可选的展开状态。',output:'onDisclosure 展开层级，action 提交选择。',check:'收起不清空选择，部分选择可读为混合状态。',
    variants:['部分选择','已全选','未选','收起'],
    render(root,i,notify,compact){
      const selection=[i!==2,i===1]
      const box=name=>'<input type="checkbox" aria-label="'+name+'">'
      root.innerHTML='<div class="dateExample"><div>'+box('勾选六月')+'<button aria-expanded="false">'+ico('chev')+'6 月<span>18</span></button></div><div hidden>'+selection.map((_,j)=>'<label>'+box('6 月 '+(j+1)+' 日')+(j+1)+' 日<span>'+(j?6:12)+'</span></label>').join('')+'</div></div>'
      const [month,...days]=root.querySelectorAll('input')
      const toggle=root.querySelector('button'),branch=root.firstChild.lastChild
      function draw(){
        const n=selection.filter(Boolean).length
        month.indeterminate=n===1;month.checked=n===2
        days.forEach((d,k)=>d.checked=selection[k])
        notify(['未选择日期','已选 1 天','已选整月'][n])
      }
      function expand(v){branch.hidden=!v;toggle.setAttribute('aria-expanded',v)}
      toggle.onclick=()=>expand(branch.hidden)
      month.onchange=()=>{selection.fill(month.checked);draw()}
      days.forEach((d,k)=>d.onchange=()=>{selection[k]=d.checked;draw()})
      expand(!compact&&i!==3);draw()
    }
  })
  registerComponent({
    name:'标签反馈',api:'TagFlashView',icon:'finderLabel',group:'状态与反馈',terms:'访达色 闪现 标签色 新增 移除 TagFlash TagColor',
    source:'TagViews',test:'FinderTagsTests',desc:'标记文件后显示当前颜色，最近操作的色点放大。这里的七色来自访达标签。',
    rules:'色点直径 12 pt，有标签显示实心，无标签保留空心。最近操作放大至 1.35 倍，清空时取消强调。',
    interaction:'点预览依次模拟添加、移除和清空。原生提示本身让鼠标事件穿透，不修改文件。',
    dims:'高 34 · 色点 12',timing:'只读反馈',
    code:'TagFlashView(flash: feedback)',input:'现存颜色、刚操作的颜色与提示文字。',output:'只绘制和朗读当前反馈。',check:'七色顺序稳定，移除后保留空心占位，标签文本仍可读。',
    variants:['添加','移除','清除全部'],
    render(root,i,notify,compact){
      root.innerHTML='<button class="flashExample" title="切换标签反馈"></button>'
      const flash=root.firstChild
      function show(){
        const action=['已添加绿色','已移除绿色','已清空标签'][i]
        flash.setAttribute('aria-label',action+'，切换反馈')
        flash.innerHTML='<span>'+Object.values(finderPalette).map((c,k)=>'<i style="--dot:'+c+'" class="'+(i!==2&&(k===1||(!i&&k===3))?'has ':'')+(i!==2&&k===3?'hot':'')+'"></i>').join('')+'</span>'+(compact?['添加','移除','清空'][i]:action)
      }
      flash.onclick=()=>{i=(i+1)%3;show();notify(flash.textContent)}
      show()
    }
  })
})()
