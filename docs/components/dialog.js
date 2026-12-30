if (!paths.keys) paths.keys = 'M4 5h16q2 0 2 2v10q0 2-2 2H4q-2 0-2-2V7q0-2 2-2ZM6 9h.5M10 9h.5M14 9h.5M18 9h.5M6 12h.5M10 12h.5M14 12h.5M18 12h.5M8 15h8'
// 组件文档专用。每次打开都从固定样例开始，不访问文件、偏好、快捷键或网络。
function mountNotice(dock, screen, narrow = false) {
  // 提醒卡是非模态入口。只有打开更新说明才隔离其余控件。
  dock.innerHTML = `
    <div class="sampleNotice" data-narrow="${narrow}" role="group" aria-label="更新提醒示例">
      <span class="sdDownload">${ico('download')}</span>
      <div class="sdMessage">
        <b>一览 v0.9.0 · 预览</b>
        ${narrow ? '' : '<small>你正在使用 v0.8.2 · 示例</small>'}
      </div>
      <button type="button" class="action primary" data-dialog="update">${narrow ? '更新说明' : '查看更新说明'}</button>
      <button type="button" data-close aria-label="关闭更新提醒">${ico('x')}</button>
    </div>
    <button type="button" class="action" data-reopen hidden>重新显示提醒</button>`
  const card = dock.querySelector('.sampleNotice')
  const open = card.querySelector('[data-dialog]')
  const close = card.querySelector('[data-close]')
  const reopen = dock.querySelector('[data-reopen]')
  open.onclick = () => showSampleDialog('update', open, screen)
  close.onclick = () => {
    card.hidden = true
    reopen.hidden = false
    reopen.focus({preventScroll:true})
    screen('已关闭本次提醒')
  }
  reopen.onclick = () => {
    reopen.hidden = true
    card.hidden = false
    open.focus({preventScroll:true})
    screen('已重新显示示例提醒')
  }
}

function showSampleDialog(kind, trigger, onResult) {
  const existing = document.querySelector('dialog.yilanDemoDialog[open]')
  if (existing) return existing

  const dialog = document.createElement('dialog')
  dialog.className = 'yilanDemoDialog'
  dialog.dataset.kind = kind
  dialog.setAttribute('aria-labelledby', 'sampleDialogTitle')
  dialog.setAttribute('aria-describedby', 'sampleDialogHint')
  const appIcon = '<img class="sdIcon" alt="" src="../app/Yilan/AppIcon.icon/Assets/Clear.png">'
  const button = (action, title, style = '') =>
    `<button type="button" class="action ${style}" data-action="${action}">${title}</button>`
  const pair = (title, style = 'primary', leading = '') =>
    `<div class="sdButtons">${leading}${button('cancel','取消')}${button('confirm',title,style)}</div>`
  const hint = text => `<small id="sampleDialogHint">${text}</small>`
  let result
  switch (kind) {
    case 'update':
      // UpdateSheet 的标题和操作始终留在视口内，仅说明正文可滚动。
      dialog.innerHTML = `
        <div class="sdRelease">
          ${appIcon}
          <div><h2 id="sampleDialogTitle">一览更新说明</h2>
            <div class="sdVersions"><span>v0.8.2</span> → <span>v0.9.0</span>${hint('试用版示例 · 不会下载')}</div>
          </div>
        </div>
        <div class="sdViewport">
          <article data-notes tabindex="0" aria-label="示例版本更新内容">
            <h3>从整理照片到放映</h3>
            <p>这一版把文件夹、照片和视频放在同一个浏览流程里。选好素材后，可以直接从当前画面开始放映。</p>
            <h4>更快找到一组照片</h4>
            <ul>
              <li>点侧栏箭头展开子文件夹，点名称进入。只展开目录时，正在看的画面会留在原位。</li>
              <li>在「排序与分组」里选择按远近、日、月或年分组。文件夹和照片可以出现在同一个日期组里。</li>
              <li>把指针停在标题旁的叠片封面上，可以预览文件夹里的照片。</li>
            </ul>
            <h4>放映与视频</h4>
            <ul>
              <li>在特效菜单里试试环幕、悬影、相机和放映机，选「无特效」即可恢复原画面。</li>
              <li>放映时点「缩略图」或按 T 展开底片，控制条留在原位。</li>
              <li>想保留视频中的某个瞬间，可以从播放条拷贝当前画面。</li>
            </ul>
            <h4>更清晰的操作反馈</h4>
            <p>主操作使用玉青色。键盘焦点和当前选择分别显示，便于连续浏览。开启减弱动态后，叠片封面会减少位移。</p>
          </article>
        </div>
        <div class="sdButtons">
          <button type="button" data-action="skip">跳过这个版本</button>
          ${button('cancel','稍后')}${button('confirm','前往下载','primary')}
        </div>`
      result = {skip:'已模拟跳过示例版本', cancel:'已选择稍后提醒', confirm:'已模拟前往下载，未打开网页'}
      break
    case 'delete':
      dialog.innerHTML = `
        <div class="sdHead">
          <img class="sdThumbnail" alt="" width="84" height="56">
          <div><h2 id="sampleDialogTitle">将“DSC04137.JPG”移到废纸篓？</h2>
            <p id="sampleDialogMessage">可以在废纸篓里恢复，也可以在删除后按 ⌘Z 撤销。</p>${hint('仅模拟，不会删除照片或保存偏好')}</div>
        </div>
        ${pair('移到废纸篓','warn','<label class="opt tick"><input type="checkbox">不再询问</label>')}`
      dialog.querySelector('.sdThumbnail').src = window.exhibit[0].thumb
      result = {cancel:'已取消移到废纸篓', confirm:'已模拟移到废纸篓，原照片保留'}
      break
    case 'folder':
      dialog.innerHTML = `
        <div class="sdHead"><span class="sdMark">${ico('folder')}</span><div><h2 id="sampleDialogTitle">新建文件夹</h2></div></div>
        <input type="text" aria-label="名字" aria-describedby="sampleNameError sampleFolderPlace"
          autocomplete="off" spellcheck="false" value="未命名文件夹">
        <p id="sampleNameError" aria-live="polite"></p>
        <div id="sampleFolderPlace">${ico('folder')}建在“海岸漫游”里</div>
        ${hint('仅模拟，不会创建文件夹')}${pair('建立')}`
      result = {cancel:'已取消新建文件夹', confirm:'已模拟新建文件夹，未写入磁盘'}
      break
    case 'shortcut':
      dialog.innerHTML = `
        <div class="sdHead"><span class="sdMark">${ico('keys')}</span>
          <div><h2 id="sampleDialogTitle"><kbd>R</kbd> 已经是“向右旋转”的键</h2>
            <p id="sampleDialogMessage">改给“向左旋转”后，“向右旋转”就没有键了。</p>${hint('仅模拟，不会更改快捷键')}</div>
        </div>
        ${pair('改用这个键')}`
      result = {cancel:'已取消更改快捷键', confirm:'已模拟改用 R，原快捷键保留'}
      break
    default: throw new RangeError('不支持的弹窗示例')
  }

  if (dialog.querySelector('#sampleDialogMessage')) {
    dialog.setAttribute('aria-describedby','sampleDialogMessage sampleDialogHint')
  }
  const confirm = dialog.querySelector('[data-action=confirm]')
  const field = dialog.querySelector('input[type=text]')
  if (field) {
    const error = dialog.querySelector('#sampleNameError')
    // 与 FolderName.problem 保持一致。只检查示例目录内的重名项。
    const problem = name => {
      if (name.includes('/') || name.includes(':')) return '名字里不能有“/”或“:”。'
      if (name.startsWith('.')) return '以“.”开头的文件夹会被隐藏，换一个名字。'
      if (new TextEncoder().encode(name).length > 255) return '名字太长了。'
      if (['1 初选','2 精修','10 交付'].includes(name)) return '这里已经有同名文件夹了。'
      if (name.toLowerCase() === 'dsc04137.jpg') return '这里已经有同名文件了。'
      return ''
    }
    field.oninput = e => {
      if (e.isComposing) return
      const name = field.value.trim()
      const message = problem(name)
      error.textContent = message
      field.setAttribute('aria-invalid', !!message)
      confirm.disabled = !name || !!message
    }
    field.oncompositionend = field.oninput
  }

  // showModal 隔离页面。正文先接受焦点，方便用方向键、Page Down 和 End 阅读。
  const first = field || dialog.querySelector('[data-notes]') || confirm
  first.autofocus = true
  dialog.onclick = e => {
    const action = e.target.closest('button:enabled')?.dataset.action
    if (action) dialog.close(action)
  }
  dialog.onkeydown = e => {
    e.stopPropagation()
    if (e.isComposing || e.keyCode === 229) return
    if (e.key === 'Enter' && !e.target.closest('button')) {
      e.preventDefault()
      // 更新说明的普通回车不触发下载。只有明确激活按钮才执行。
      if (kind !== 'update' && !e.repeat) confirm.click()
    } else if (e.key === 'Tab') {
      const items = [...dialog.querySelectorAll('input:enabled, button:enabled, [tabindex="0"]')]
      const at = items.indexOf(document.activeElement)
      if (at === (e.shiftKey ? 0 : items.length - 1)) {
        e.preventDefault()
        items[e.shiftKey ? items.length - 1 : 0].focus()
      }
    }
  }
  dialog.onclose = () => {
    dialog.remove()
    if (trigger?.isConnected) trigger.focus({preventScroll:true})
    onResult?.(result[dialog.returnValue] || result.cancel)
  }
  document.body.append(dialog)
  dialog.showModal()
  field?.select()
  return dialog
}
