// 既有编号对应已分享的深链接。扩充组件只在文末追加登记，预览与文档不能分开登记。
const registeredParts = new Map()
function registerComponent(part) {
  const {name,api,icon,group,terms,desc,rules,interaction,dims,timing,code,source,test,input,output,check,variants,render} = part
  if (!name || !api || contracts[api] || !variants?.length || !source || !test || typeof render !== 'function')
    throw new Error('组件登记不完整或重复 · ' + api)
  const index = library.length
  library.push([name,api,icon,desc,rules,interaction,dims,timing,code])
  registeredParts.set(index,part)
  searchTerms[index] = terms || ''
  if (group && registeredParts.get(index-1)?.group !== group) parts[index] = group
  contracts[api] = [source,input,output,check,test]
}

function matchesComponent(index, query) {
  const [name,api] = library[index]
  const haystack = [name,api,searchTerms[index],String(index+1).padStart(2,'0')].join(' ').toLowerCase()
  return query.toLowerCase().trim().split(/\s+/).every(term=>haystack.includes(term))
}

function mountPart(part,dock,notify) {
  const modes = $('.variations')
  modes.classList.add('controlModes','partModes')
  modes.setAttribute('role','group')
  modes.setAttribute('aria-label',part.name+'示例')
  dock.closest('.studio').classList.add('partStudio')
  const buttons = part.variants.map((label,i)=>{
    const button = document.createElement('button')
    button.innerHTML = ico('check')
    button.append(label)
    button.onclick = ()=>show(i)
    modes.append(button)
    return button
  })
  let dispose
  function show(index) {
    dispose?.()
    buttons.forEach((button,k)=>button.setAttribute('aria-pressed',k===index))
    notify('')
    const root = document.createElement('div')
    root.className = 'partPreview'
    dock.replaceChildren(root)
    const cleanup = part.render(root,index,notify,false)
    dispose = typeof cleanup === 'function' ? cleanup : null
    const example = part.examples?.[index] || part.code
    $('.demoCode pre').textContent = example
    $('#copyCode').innerHTML = ico('copy')+'复制'
  }
  show(0)
  return ()=>dispose?.()
}
