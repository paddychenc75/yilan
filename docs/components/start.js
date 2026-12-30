// 保留标准按钮的回车和空格。分段组只占一个 Tab 位置。
function segment(el){
 const buttons=[...el.querySelectorAll(':scope>button')]
 const selected=buttons.find(b=>b.classList.contains('sel'))
 if(!selected)return
 for(const b of buttons){
   if(b.getAttribute('role')==='radio')b.setAttribute('aria-checked',b===selected)
   else b.setAttribute('aria-pressed',b===selected)
   b.tabIndex=b===selected?0:-1
 }
}
const refreshSegments=()=>document.querySelectorAll('.segs').forEach(segment)
new MutationObserver(ms=>{if(ms.some(m=>m.target.matches?.('.segs button')||[...m.addedNodes].some(n=>n.matches?.('.segs')||n.querySelector?.('.segs'))))refreshSegments()}).observe($('main'),{subtree:true,childList:true,attributes:true,attributeFilter:['class']})
document.addEventListener('keydown',e=>{
 if(!e.target.matches('.segs button')||!['ArrowLeft','ArrowRight','Home','End'].includes(e.key))return
 const buttons=[...e.target.parentElement.querySelectorAll('button:enabled')]
 const j=buttons.indexOf(e.target)
 const dest=buttons[e.key==='Home'?0:e.key==='End'?buttons.length-1:j+(e.key==='ArrowLeft'?-1:1)]
 e.preventDefault()
 if(dest){dest.focus();dest.click()}
})

document.addEventListener('click',e=>{
 const a=e.target.closest('a[href]')
 if(!a)return
 const url=a.getAttribute('href')
 if(url.startsWith('#')){
   e.preventDefault()
   if(url==='#blocks') parent.document.querySelector('#blockCards a').focus()
   else parent.galleryNavigate(url)
 }
})
function startGallery(board,index){
 if(board===1094)overview()
 else if(board===1076)catalog(index)
 else if(board===1075)videoPicker()
 else sortDemo(board)
 refreshSegments()
}
window.componentNames = library.map(item => item[0])
