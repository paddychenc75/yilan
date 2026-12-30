// 设置示例使用页面内的值，不读写用户偏好、文件或更新服务。
(() => {
  Object.assign(paths, {
    settingRadio: 'M21 12A9 9 0 1 1 3 12A9 9 0 1 1 21 12M15 12A3 3 0 1 1 9 12A3 3 0 1 1 15 12',
    checking: 'M20 10A8.2 8.2 0 1 0 20 15M20 4V10H14',
    notes: 'M5 3H15L20 8V21H5ZM15 3V8H20M9 12H16M9 16H14'
  })
  // SettingsGroup 包住设置行。右侧控件独立接收事件，左侧只承载说明。
  const row = (title, control, note = '', isNew = false) =>
    '<div class="spRow"><div><div class="spTitle">' + title + (isNew ? '<span>新</span>' : '') + '</div>' +
      (note ? '<small>' + note + '</small>' : '') + '</div>' + control + '</div>'
  const group = body => '<div class="spPanel"><div class="spGroup">' + body + '</div></div>'
  const settings = {group:'紧凑设置', source:'Components/YilanChoice', test:'YilanComponentsTests'}

  registerComponent({
    ...settings, name:'紧凑菜单', api:'YilanCompactMenu', icon:'menuPick',
    terms:'小号 弹出菜单 菜单按钮 排序 添加时间 创建时间 SettingsNewTag 新标记 SettingsGroup',
    desc:'在设置行尾展示当前值。展开菜单后可以查看全部选项。',
    dims:'高 24 · 圆角 7 · 字号 12.5', timing:'自己的列表',
    rules:'左右内距分别为 10 和 6 pt，文字与双箭头相隔 8 pt。点开的列表和 YilanDropdown 是同一个。选项不足两项时仍显示标题，但不能展开。',
    interaction:'切换排序依据，观察按钮标题。用 ↑ ↓ 移动，回车选定，Esc 取消。',
    code:'YilanCompactMenu(selection: $sort, options: SortKey.allCases.map { ($0, $0.resource) })',
    input:'当前值绑定和一组值、标题对。标题可本地化，每项按值区分。',
    output:'仅在选项提交后写回绑定。选择的排序方式只作用于示例。',
    check:'默认值有对应的标题。单选项自动禁用，取消不改值，当前项与菜单勾选一致。',
    variants:['按文件名','按拍摄时间','仅一个选项','禁用'],
    render(root, i, notify, compact) {
      const names = (i === 2 ? demoSortKeys.slice(0,1) : demoSortKeys).map(key=>key.name)
      const menu = '<button type="button" class="spMenu menuKey"' + (names.length < 2 || i === 3 ? ' disabled' : '') + '><span></span>' + ico('carets') + '</button>'
      root.innerHTML = compact ? menu : group(row('默认排序方式', menu, '所有文件夹共用上次选择的排序和分组。恢复默认排序时保留分组。', true))
      const button = root.querySelector('.spMenu')
      let value = i === 1 ? 1 : 0
      const show = () => {
        button.firstChild.textContent = names[value]
        button.setAttribute('aria-label', '默认排序方式 · ' + names[value])
      }
      show()
      yilanDropdown(button, {label:'默认排序方式', options:() => names.map(text => ({text})), selected:() => value, choose(n) {
        value = n
        show()
        const key = demoSortKeys[n]
        const direction = (key.directions || ['最早在前','最新在前'])[key.descending ? 1 : 0]
        notify('默认排序 · ' + key.name + ' · ' + direction)
      }})
    }
  })

  registerComponent({
    ...settings, name:'紧凑分段', api:'YilanCompactSegments', icon:'split',
    terms:'设置 分段选择 鼠标滚轮 停止 循环 YilanSegments',
    desc:'把两个简短、互斥的设置放在同一行，用户无需展开菜单。',
    dims:'系统小号 · 内容定宽', timing:'方向键切换',
    rules:'复用 YilanSegments，最小布局高度设为 0，使用系统小号控件的自然高度。两个选项保持等宽。',
    interaction:'用左右键切换滚轮行为，或查看较长的循环选项。示例只演示选择，不接管实际滚轮。',
    code:'YilanCompactSegments(label: "鼠标滚轮", selection: $scrollZooms,\n    options: [(false, "切换图片"), (true, "缩放")])',
    input:'读屏名称、选中值绑定和本地化选项。', output:'单选，写回对应的值。',
    check:'选中项始终可见。整组只占一个 Tab 位置，标签加长时文字和选中底色不截断。',
    variants:['切换图片','缩放','长选项','禁用'],
    render(root, i, notify, compact) {
      const names = i === 2 ? ['停止','循环到第一个'] : ['切换图片','缩放']
      const title = i === 2 ? '到达最后一个时' : '鼠标滚轮'
      const html = '<div class="segs spSegments" role="radiogroup" aria-label="' + title + '">' +
        rbuttons(names, i === 1 ? 1 : 0) + '</div>'
      root.innerHTML = compact ? html : group(row(title, html))
      const control = root.querySelector('.segs')
      if (i === 3) for (const button of control.children) button.disabled = true
      bindSegments(control, j => notify(title + ' · ' + names[j]))
      segment(control)
    }
  })

  registerComponent({
    ...settings, name:'说明单选行', api:'YilanRadioRow', icon:'settingRadio',
    terms:'评星 星级 说明 带说明的单选行 存储 XMP 选项',
    desc:'选择前需要比较差异时，标题下方补充说明。整行可选。',
    dims:'圆点 16 · 内点 6 · 图文间距 10', timing:'整行响应',
    rules:'指示圆对齐标题首行。标题 13 pt，说明 11.5 pt，两行间隔 2 pt。左右内距 14 pt，上下各 10 pt。',
    interaction:'点选存储方式，或按 Tab 后用空格确认。点击说明和圆点触发同一动作。这里只改变示例选中项。',
    code:'YilanRadioRow(title: "写入图片文件内部", note: "只修改附加信息。",\n    selected: storage == .embedded) { storage = .embedded }',
    input:'本地化标题、补充说明、当前选中状态和 action。', output:'每次点击回调一次，由外层更新选中值。',
    check:'说明换行时圆点保持顶端对齐。悬停、按下与键盘焦点不改变已选项。禁用后不触发动作。',
    variants:['旁边的文件','写入图片','长说明','禁用'],
    render(root, i, notify, compact) {
      const options = [
        ['旁边的 .xmp 小文件', '不修改原图，移动时请一并带走。'],
        ['写入图片文件内部', i === 2 ? '只写附加信息，不重新压缩画面。RAW 仍使用旁边的 .xmp 文件。' : '只修改附加信息。']
      ]
      const button = ([title,note]) => '<button class="spRadio"' + (i === 3 ? ' disabled' : '') +
        '><i aria-hidden="true"></i><span>' + title + '<small>' + note + '</small></span></button>'
      root.innerHTML = compact ? button(['写入图片','只写附加信息']) : group(options.map(button).join(''))
      const rows = [...root.querySelectorAll('.spRadio')]
      let selected = i === 1 ? 1 : 0
      const show = () => rows.forEach((b,n) => b.setAttribute('aria-pressed', selected === (compact ? 1 : n)))
      rows.forEach((b,n) => b.onclick = () => {
        selected = compact ? 1 - selected : n
        show()
        notify('星级存储 · ' + options[selected][0])
      })
      show()
    }
  })

  registerComponent({
    ...settings, name:'设置开关', api:'YilanSwitch', icon:'toggle', source:'Components/YilanForm',
    terms:'偏好 隐藏标签 SettingsRow SettingsGroup YilanToggleStyle',
    desc:'设置行已显示标题时，右侧只显示开关。读屏时仍会读出设置名称。',
    dims:'最小 38 × 22 · 行高至少 40', timing:'空格切换',
    rules:'设置行负责标题和说明。开关复用 YilanToggleStyle，隐藏重复标签，保留同名读屏文字。两行之间显示细分隔线。',
    interaction:'点按右侧开关或用空格切换。切换不同示例查看关闭、禁用与双行组合。',
    code:'SettingsRow("切换图片时保持放大") {\n    YilanSwitch(title: "切换图片时保持放大", isOn: $keepZoom)\n}',
    input:'本地化标题和 Bool 绑定。设置行另外提供说明与可选的新功能标记。',
    output:'仅开关改变绑定，外部标题不重复触发。', check:'标题只显示一次。禁用保留值，焦点环仅包围开关。',
    variants:['开启','关闭','设置组','禁用'],
    render(root, i, notify, compact) {
      const title = compact ? '保持放大' : '切换图片时保持放大'
      const control = (label, on) => '<span class="spSwitch"><input type="checkbox" role="switch" switch aria-label="' +
        label + '"' + (on ? ' checked' : '') + (i === 3 ? ' disabled' : '') + '></span>'
      const first = row(title, control(title, i !== 1), compact ? '' : '沿用上一张图片的比例和位置。')
      root.innerHTML = compact ? first : group(first + (i === 2 ? row('自动隐藏控件', control('自动隐藏控件', false)) : ''))
      for (const control of root.querySelectorAll('input')) {
        control.onchange = () => notify(control.getAttribute('aria-label') + (control.checked ? '已开启' : '已关闭'))
      }
    }
  })

  registerComponent({
    ...settings, name:'输入框外观', api:'YilanFieldSurface', icon:'editField', source:'Components/YilanInput',
    terms:'名字 文件夹命名 新建文件夹 FolderNameField FolderNameFieldBox 焦点 描边 校验 输入容器 错误',
    desc:'文字输入交给原生编辑器，外层绘制底色、边框、焦点与错误提示。',
    dims:'焦点外圈 3 · 位置不变', timing:'错误优先于焦点',
    rules:'文件夹命名复用 FolderNameField。设置里高 24、圆角 6，弹窗里高 30、圆角 8。增强对比度时加深描边。',
    interaction:'试着输入斜杠或以点开头的名字，再修正。回车只确认示例，留空不显示错误。不会创建文件夹。',
    code:'YilanTextField("文件夹名称", text: $name)\n    .padding(.horizontal, 9).frame(height: 30)\n    .modifier(YilanFieldSurface(radius: 8, focused: focused, invalid: invalid, backgroundAlpha: 0.35))\n// 新建文件夹弹窗中的完整封装\nFolderNameField(text: $name, invalid: invalid, style: .dialog)',
    input:'圆角、焦点、错误状态与底色透明度。命名示例另接收文本绑定与可选提交动作。',
    output:'外观修饰器只绘制。文本编辑和提交由外层处理。', check:'组字期间不提前报错。无效时保留输入，失焦后仍可见红圈，恢复合法后按焦点状态绘制。',
    variants:['弹窗命名','设置命名','名称无效','空值','禁用'],
    render(root, i, notify, compact) {
      const editor = '<div class="spField"><input type="text" placeholder="文件夹名称" aria-label="文件夹名称" autocomplete="off"' +
        (i === 1 ? ' class="spSmall"' : '') + (i === 4 ? ' disabled' : '') + '><small role="status"></small></div>'
      root.innerHTML = compact ? editor : '<div class="spPanel">' + editor + '</div>'
      const input = root.querySelector('input')
      const hint = root.querySelector('small')
      input.value = ['海岸漫游','精选','摄影/春天','','海岸漫游'][i]
      function validate() {
        const name = input.value.trim()
        const problem = /[/:]/.test(name) ? '名字里不能有“/”或“:”。' :
          name.startsWith('.') ? '开头不能是点。' : new TextEncoder().encode(name).length > 255 ? '名字太长了。' : ''
        input.setAttribute('aria-invalid', String(!!problem))
        hint.textContent = problem
        return !!name && !problem
      }
      input.oninput = e => { if (!e.isComposing) validate() }
      input.oncompositionend = validate
      input.onkeydown = e => {
        if (e.key === 'Enter' && !e.isComposing && validate()) notify('名称已确认 · 仅示例')
      }
      validate()
    }
  })

  const updates = {group:'版本更新', source:'UpdateViews', test:'UpdateCheckerTests'}
  registerComponent({
    ...updates, name:'检查更新提示', api:'UpdateCheckingChip', icon:'checking',
    terms:'更新中 检查更新 进度 忙碌 胶囊 提示条 加载',
    desc:'手动检查更新时，短暂显示正在处理的任务，不遮挡当前浏览。',
    dims:'高 34 · 间距 8 · 字号 12', timing:'不定进度',
    rules:'圆形进度指示器和文字共用玻璃胶囊，左右各 16 pt。固定宽高不随旋转改变。',
    interaction:'用旁边的演示按钮切换检查前后。提示本身只读。减弱动态时示例保留静止的进度图形。',
    code:'if checking {\n    UpdateCheckingChip()\n}',
    input:'无参数。外围视图根据检查状态控制显示和消失。', output:'仅显示忙碌状态。不会发起检查或启动下载。',
    check:'任务结束后移除提示，保留原先的操作焦点。检查中不能意外触发新任务。',
    variants:['检查中','检查前','减弱动态'],
    render(root, i, notify) {
      root.innerHTML = '<div class="spCheck"><div role="status" class="spChip' + (i === 2 ? ' spStill' : '') +
        '"><i aria-hidden="true"></i>正在检查更新…</div><button class="ghost"></button></div>'
      const chip = root.querySelector('.spChip'), button = root.querySelector('button')
      function show(active) {
        chip.hidden = !active
        const label = active ? '结束示例' : '模拟检查更新'
        button.setAttribute('aria-label',label)
        button.title = label
        button.innerHTML = active ? ico('x','sm') : ico('restart') + label
      }
      button.onclick = () => {
        show(chip.hidden)
        notify(chip.hidden ? '检查结束 · 仅模拟' : '检查中 · 未连接网络')
      }
      show(i !== 1)
    }
  })

  registerComponent({
    ...updates, name:'更新说明正文', api:'ReleaseNotesView', icon:'notes',
    terms:'版本说明 Markdown 更新日志 ReleaseNotes 段落 列表',
    desc:'更新弹窗中的正文按照标题、列表与段落排版，支持选择和复制文字。',
    dims:'标题 16 / 14 · 正文 13', timing:'内容自适应',
    rules:'内容块上下间距 8 pt，列表符号对齐首行，长句额外增加 3 pt 行距。滚动容器由外层弹窗提供。',
    interaction:'切换不同的正文示例。可选中文字，也可以打开更新弹窗核对长文滚动与固定按钮。',
    code:'ReleaseNotesView(text: ReleaseNotes.section(of: release.notes, language: language))',
    input:'按界面语言选好的 Markdown 文本。', output:'生成可选文字，原生只允许打开 HTTP 和 HTTPS 链接。',
    check:'分级标题、列表、段落和行内强调按层级区分。图片语法不加载远程内容。示例使用内置文字。',
    variants:['更新摘要','操作步骤','英文示例'],
    render(root, i, notify, compact) {
      const content = [
        '<strong>浏览更顺手</strong><ul><li>快速连按打开视频时保留<strong>适应窗口</strong>。</li><li>快捷键速查更易阅读。</li></ul>',
        '<strong class="spSubhead">试用快捷键</strong><ol><li>在设置中打开「快捷键」。</li><li>点击要修改的键帽，按下新的组合键。</li></ol>',
        '<strong lang="en">What’s new</strong><div lang="en">Videos open at the fitted size. Custom shortcuts are easier to spot.</div>'
      ]
      const snippet = compact ? '<strong>浏览更顺手</strong><div>快捷键速查更易阅读。</div>' : content[i]
      const button = '<button title="查看更新弹窗示例" aria-label="查看更新弹窗示例">' + ico('chev','sm') + '</button>'
      root.innerHTML = '<div class="spNotes"><div>' + snippet + '</div>' + button + '</div>'
      const trigger = root.querySelector('button')
      trigger.onclick = () => showSampleDialog('update',trigger,notify)
      return () => root.ownerDocument.querySelector('dialog.yilanDemoDialog[open]')?.close()
    }
  })
})()
