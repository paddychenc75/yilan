// 只改变示例进度与当前卡片，文件、筛选和系统面板均由页面内样本模拟。
;(()=>{
  Object.assign(paths,{
    fbBatch:'M4 5H20M4 9H15M5 14H19A3 3 0 0 1 19 20H5A3 3 0 0 1 5 14ZM6 17H13',
    fbFilter:'M22 12A10 10 0 1 1 2 12A10 10 0 1 1 22 12M6.5 9H17.5M8.5 12H15.5M10.5 15H13.5',
    fbError:'M11 4Q12 2.2 13 4L22 19Q22.6 20.5 21 20.5H3Q1.4 20.5 2 19ZM12 9V14M12 17V17.2'
  })
  const button=(label,action,style='')=>'<button type="button" data-fb="'+action+'" class="'+style+'">'+label+'</button>'
  const spinner='<i class="fbSpinner" aria-hidden="true"></i>'
  const batchCode='BatchProgressBar(progress: progress, counter: model.batchCounter) {\n    model.stopBatch()\n}'
  registerComponent({
    name:'批量进度条',api:'BatchProgressBar',icon:'fbBatch',group:'进度与状态',
    source:'BatchViews',test:'BatchTrashTests',
    terms:'批处理 批量复制 移动 删除 废纸篓 中止 停止 等待 加载 解码 RAW 高清 核对 配对 BatchCounter BatchProgress PairCheckBanner PairCheckProgress RawDecodingChip',
    desc:'批量复制、移动或移到废纸篓时，显示已处理的项数。配对核对与 RAW 解码在同一位置显示各自的等待提示。',
    rules:'批量操作超过 1 秒显示进度条，核对超过 0.5 秒显示计数。RAW 已显示预览、仍在解码高清图时只显示转圈。',
    interaction:'点「停止」后按钮立即禁用，处理完当前项再结束。下方按钮用于推进示例，核对和解码没有停止按钮。',
    dims:'胶囊高 34 · 轨道 110 × 4 pt',timing:'进度过渡 150 ms',
    code:batchCode,
    input:'BatchProgress 提供 kind、total、stopping。BatchCounter.done 单独更新，调用方决定何时显示。',
    output:'onStop 发出停止请求。PairCheckBanner 读取 PairCheckProgress，RawDecodingChip 无参数，两者由上层收起。',
    check:'停止不撤销已完成的操作。计数为零时不除零，填充宽度不超过轨道，核对失败不能当成完成。',
    variants:['正在复制','正在移动','移到废纸篓','停止中','配对核对','RAW 解码'],
    examples:[null,null,null,null,'PairCheckBanner(progress: check)','RawDecodingChip()'],
    render(root,i,notify,compact){
      const pair=i===4,raw=i===5,batch=i<4
      const title=['正在复制','正在移动','正在移到废纸篓','正在复制','正在核对…','RAW · 正在解码高清版本'][i]
      const total=pair?800:30,initial=pair?120:12
      let done=initial,stopping=i===3,timer
      const sample=document.createElement('div')
      sample.className='fbWork'
      root.append(sample)
      function reset(){
        done=initial
        stopping=false
        paint()
        notify('已重置示例')
        sample.querySelector('button')?.focus({preventScroll:true})
      }
      function finish(stopped){
        const label=stopped?'已停止':raw?'高清图已就绪':pair?'核对完成':'处理完成'
        const count=raw?'':done+' / '+total
        sample.innerHTML='<div class="fbCapsule fbResult" role="status">'+ico('check')+label+' '+count+
          button('重播','reset')+'</div>'
        sample.querySelector('button').onclick=reset
        notify(stopped?'已处理 '+done+' 项，剩余 '+(total-done)+' 项未处理':label)
        if(!stopped)sample.querySelector('button').focus({preventScroll:true})
      }
      function paint(){
        sample.innerHTML='<div class="fbCapsule '+(raw?'fbRaw':pair?'fbCheck':'fbBatch')+'">'+spinner+
          '<span>'+title+'</span>'+(batch?'<span class="fbTrack" role="progressbar" aria-label="'+title+'" aria-valuemin="0" aria-valuemax="'+total+'"><i></i></span>':'')+
          (raw?'':'<span class="fbCount" aria-live="polite"></span>')+(batch?button('停止','stop'):'')+'</div>'+
          (compact?'':'<div class="fbTools" role="group" aria-label="演示控制">'+
            (stopping?button('继续演示','finish'):(raw?'':button('推进一项','step'))+button(raw?'完成解码':pair?'完成核对':'完成演示','finish'))+'</div>')
        update()
      }
      function update(){
        if(raw)return
        sample.querySelector('.fbCount').textContent=done+' / '+total
        if(!batch)return
        const track=sample.querySelector('.fbTrack')
        track.setAttribute('aria-valuenow',done)
        track.firstChild.style.width=(100*done/total)+'%'
        sample.querySelector('[data-fb=stop]').disabled=stopping
      }
      sample.onclick=e=>{
        const action=e.target.closest('button')?.dataset.fb
        if(action==='step'){
          done++
          if(done===total)finish(false)
          else update()
        }else if(action==='finish'){
          done=stopping?done+1:total
          finish(stopping)
        }else if(action==='stop'&&!stopping){
          stopping=true
          update()
          sample.querySelectorAll('.fbTools button').forEach(control=>control.disabled=true)
          notify('正在处理当前项，完成后停止')
          timer=setTimeout(()=>{done++;finish(true)},550)
        }
      }
      paint()
      return ()=>clearTimeout(timer)
    }
  })

  const errorCode=video=>'ErrorCard(name: item.name, failure: failure, isVideo: '+video+',\n          hasNext: '+!video+', onReveal: model.revealCurrentInFinder, onNext: model.next)'
  const emptyCode=other=>'EmptyFolderCard(parentName: '+(other?'nil':'"旅行摄影"')+', hasOtherFiles: '+other+', size: size,\n                onBack: model.returnFromEmptyFolder, onOpen: model.showOpenPanel)'
  registerComponent({
    name:'空状态与错误',api:'StateCardStack',icon:'fbFilter',group:'进度与状态',
    source:'StateCards',test:'ErrorCardTitleTests',
    terms:'状态卡片 筛选为空 无结果 空文件夹 空目录 不支持 无法打开 无法播放 损坏 解码失败 ErrorCard EmptyFolderCard EmptyFilterResultCard StateCardTitle StateCardMessage VacantBackdrop DockedCardLayout',
    desc:'说明当前为什么没有画面，并给出可继续的操作。筛选无结果、文件打不开和目录为空使用不同的提示。',
    rules:'筛选与打开错误共用 StateCardStack。空目录是 EmptyFolderCard，多一张文件夹插图，按钮最宽 250，名字太长时省略中间。有子目录时显示文件夹网格。',
    interaction:'清除筛选后恢复全部文件。打开失败时可以定位文件，有下一项才显示「下一个」。预览用样本演示，访达和目录选择器不会实际打开。',
    dims:'图标区 44 · 标题 20 · 正文 13 pt',timing:'随内容切换',
    code:'EmptyFilterResultCard(condition: filterConditionText, onClear: model.clearFilterWithToast)',
    input:'StateCardStack 接受 top 和 buttons 两个视图构建器。筛选卡接收条件，错误卡接收文件名、原因、类型及是否有下一项。',
    output:'onClear 清除筛选，onReveal 定位文件，onNext 切换到下一项。空目录通过 onBack 和 onOpen 返回上级或打开其他目录。',
    check:'保留具体错误原因。末项隐藏下一项，根目录隐藏返回。空目录和仅含不支持文件的目录使用不同文案。',
    variants:['筛选无结果','图片打开失败','视频播放失败','空目录','无可预览文件'],
    examples:[null,errorCode(false),errorCode(true),emptyCode(false),emptyCode(true)],
    render(root,i,notify,compact){
      const empty=i>=3
      const title=['没有符合条件的文件','无法打开这张图片','无法播放这个视频','此文件夹为空','没有可显示的照片或视频'][i]
      const message=['当前筛选：视频 · ≥ 5 星<br>放宽条件，或清除筛选后查看全部文件。','文件可能已损坏或格式不受支持。','这个视频无法播放。','','这里的文件暂不支持预览。'][i]
      const actions=[
        button('清除筛选','clear','action primary'),
        button('在访达中显示','reveal','action')+button('下一个','next','action'),
        button('在访达中显示','reveal','action'),
        button('返回“旅行摄影”','parent','action')+button('打开其他文件夹','open','action'),
        button('打开其他文件夹','open','action')
      ]
      const card=document.createElement('div')
      card.className='fbState'
      root.append(card)
      function paint(){
        const icon=empty?'<img alt="" src="../app/Yilan/Assets.xcassets/VacantFolder.imageset/VacantFolder.svg">':ico(i===0?'fbFilter':'fbError')
        card.innerHTML='<div class="fbStateTitle">'+icon+'<strong>'+title+'</strong></div>'+
          (!compact&&message?'<div class="fbMessage">'+message+'</div>':'')+
          '<div class="fbActions'+(empty?' fbFolders':'')+'">'+actions[i]+'</div>'
      }
      card.onclick=e=>{
        const action=e.target.closest('button')?.dataset.fb
        if(!action)return
        if(action==='reset'){
          paint()
          notify('已还原示例')
        }else{
          const label={clear:'已清除筛选',reveal:i===2?'已定位 · 海浪.mp4':'已定位 · 海岸.jpg',next:'下一张 · 灯塔',parent:'上一级 · 旅行摄影',open:'已打开 · 海岸漫游'}[action]
          const photos=action==='reveal'?ico('folder'):(action==='next'?[0]:[1,0,2]).map(n=>'<img alt="" src="'+window.exhibit[n].thumb+'">').join('')
          card.innerHTML='<div class="fbResolved" role="status">'+photos+'<span>'+label+'</span></div>'+
            button(action==='clear'?'恢复筛选':'还原示例','reset','action')
          notify(action==='reveal'?'模拟在访达中显示':label)
        }
        card.querySelector('button').focus({preventScroll:true})
      }
      paint()
    }
  })
})()
