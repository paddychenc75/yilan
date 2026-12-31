// 离线回归。需要 Chrome 和可由 Node 解析的 playwright-core。
// node scripts/test-design.cjs [设计系统 HTML] [截图目录]
const fs = require('node:fs')
const assert = require('node:assert/strict')
const path = require('node:path')
const { pathToFileURL } = require('node:url')
const { chromium } = require('playwright-core')

// 无头 Chrome 默认不绘制滑块，读取伪元素的热区及扣掉透明边框后的可见尺寸。
async function verifyThinScrollbar(locator) {
  const metrics = await locator.evaluate(el => {
    const bar = getComputedStyle(el, '::-webkit-scrollbar')
    const thumb = getComputedStyle(el, '::-webkit-scrollbar-thumb')
    const w = parseFloat(bar.width), h = parseFloat(bar.height)
    return [w, h, thumb.backgroundClip,
      w - parseFloat(thumb.borderLeftWidth) - parseFloat(thumb.borderRightWidth),
      h - parseFloat(thumb.borderTopWidth) - parseFloat(thumb.borderBottomWidth)]
  })
  assert.deepEqual(metrics, [10, 10, 'padding-box', 3, 3], String(locator))
}

// 真实点击目录，同时核对原生组件目录和每个样例的几何。避免总览可见但详情漏挂载。
async function verifyCatalog(page,frame,base) {
  const root = path.resolve(__dirname, '..')
  const directory = path.join(root, 'app/Yilan/Views/Components')
  const native = fs.readdirSync(directory)
    .filter(file => file.endsWith('.swift') && file !== 'YilanCatalog.swift')
    .flatMap(file => [...fs.readFileSync(path.join(directory,file),'utf8')
      .matchAll(/^struct (\w+).*:\s*(?:View|ViewModifier|ButtonStyle|PrimitiveButtonStyle|ToggleStyle|LabelStyle|NSViewRepresentable)\s*\{/gm)]
      .map(m => m[1]))
  const cards = await frame.locator('.ovCard').evaluateAll(nodes => nodes.map((node,i) => {
    const sample = node.querySelector('.ovSample')
    return {
      name: node.getAttribute('aria-label'), api: library[i][1],
      href: node.querySelector('a').getAttribute('href'),
      visible: [...sample.children].some(c => c.offsetHeight > 0 && c.offsetWidth > 0)
    }
  }))
  const types = new Set(cards.map(c => c.api))
  // 一张卡片可以连带说明只在它里面用的小件
  const covered = new Set(await frame.locator('body').evaluate(() => [...registeredParts.values()].flatMap(p => p.covers || [])))
  assert.deepEqual([...covered].filter(name => !native.includes(name)), [], '文档写了已经没有的组件')
  assert.equal(types.size,cards.length)
  assert.equal(new Set(cards.map(c => c.name)).size,cards.length)
  assert.ok(native.length)
  assert.deepEqual(native.filter(name => !types.has(name) && !covered.has(name)), [], '缺少原生组件的文档或预览')
  for(const [index,c] of cards.entries()) {
    assert.equal(c.href,'#component/'+index)
    assert.ok(c.visible,c.name+' 总览没有可见的示例')
  }
  const reduce = frame.locator('.ovTitle input[type=checkbox]')
  await reduce.check()
  assert.ok(await frame.locator('body').evaluate(el => el.classList.contains('still')))
  await reduce.uncheck()
  const find = frame.locator('.ovFind input')
  await find.fill('快捷键键帽')
  assert.equal(await frame.locator('.ovCard:visible').count(),1)
  await find.press('Enter')
  await frame.locator('.keyEdit').click()
  await frame.locator('.recordKey').click()
  assert.equal(await frame.locator('.keyEdit kbd').innerText(),'⇧⌘C')
  assert.equal(await frame.locator('.keyModes button').count(),8)
  const details = await frame.locator('.lib').evaluate(el => {
    const show = node => node && node.offsetWidth > 0 && node.offsetHeight > 0
    return library.map(([name,api],i) => {
      el.querySelector('.librow[data-index="'+i+'"]').click()
      const text = selector => el.querySelector(selector)?.textContent.trim()
      const errors = []
      if(text('h2')!==name || !text('.demoCode pre') || !text('.libbody > p'))errors.push('正文或代码')
      if([...el.querySelectorAll('#contract dd')].filter(c=>c.textContent.trim()).length!==3)errors.push('替换约定')
      if(![...el.querySelectorAll('.dock > *')].some(show))errors.push('详情空白')
      const variants = [...el.querySelectorAll('.partModes button')]
      if(registeredParts.has(i) && !variants.length)errors.push('未挂载预览')
      for(const btn of variants) {
        btn.click()
        if(btn.getAttribute('aria-pressed')!=='true' || !text('.demoCode pre') ||
          ![...el.querySelectorAll('.partPreview > *')].some(show))errors.push('示例 '+btn.textContent)
      }
      return {api,errors,variants:variants.length,links:[...el.querySelectorAll('#contract a')].map(a=>a.getAttribute('href'))}
    })
  })
  const failures = []
  for(const d of details) {
    for(const link of d.links.filter(h => h.includes('/app/'))) {
      const target = path.resolve(root,link.slice(link.indexOf('/app/')+1).split('#')[0])
      if(!fs.existsSync(target))d.errors.push('无效链接 '+link)
    }
    if(d.errors.length)failures.push([d.api,d.errors])
  }
  assert.deepEqual(failures,[])
  const info = cards.findIndex(c=>c.api==='InfoPanel')
  await page.goto(base+'#component/'+info)
  const button = frame.locator('.infoControls [aria-controls]')
  await button.waitFor()
  assert.equal(await frame.locator('#infoDetails .infoData').evaluate(el => getComputedStyle(el).scrollbarWidth), 'none')
  const measure = () => frame.locator('.infoScene').evaluate(scene =>
    ['.infoPhoto','.infoControls'].map(s => {
      const r = scene.querySelector(s).getBoundingClientRect()
      return [r.x,r.y,r.width,r.height]
    }))
  const before = await measure()
  await button.click()
  assert.ok(await frame.locator('#infoDetails').isHidden())
  assert.deepEqual(await measure(),before)
  await button.press('i')
  assert.ok(await frame.locator('#infoDetails').isVisible())
  assert.deepEqual(await measure(),before)
  await frame.locator('.partModes button').last().click()
  assert.ok((await measure())[1][0] < before[1][0])
  console.log('组件目录 '+cards.length+' 项，原生公共控件 '+native.length+' 项，扩展预览 '+details.reduce((n,d)=>n+d.variants,0)+' 态，文档、源码、测试、键帽和放映覆层通过')
  await page.goto(base+'#components')
  await frame.locator('.ovTitle').waitFor()
}

async function verifyArrangement(page,frame,base) {
  const find = s => frame.locator(s)
  const names = ['文件名','拍摄时间','添加时间','创建时间','修改时间','星级']
  await page.goto(base+'#component/4')
  const choices = find('.dock .sortPane .pick')
  await choices.first().waitFor()
  assert.deepEqual(await choices.allTextContents(),names)
  assert.ok(await find('.dock .sortPane').evaluate(el=>{
    const demo=el.closest('.studio').getBoundingClientRect(), list=el.getBoundingClientRect()
    return demo.top<=list.top && demo.bottom>=list.bottom
  }))
  const compact = await find('.lib').evaluate(()=>library.findIndex(item=>item[1]==='YilanCompactMenu'))
  await page.goto(base+'#component/'+compact)
  // 紧凑菜单点开的是自己的列表。右边和按钮对齐，离按钮 4，键盘能走能取消
  const button = find('.spMenu'), list = find('.ylList:popover-open')
  await button.waitFor()
  await button.click()
  await list.waitFor()
  assert.deepEqual(await list.locator('button').allTextContents(),names)
  const [from,to] = [await button.boundingBox(),await list.boundingBox()]
  assert.ok(Math.abs(from.x+from.width-to.x-to.width)<1,'列表没有和按钮右边对齐')
  assert.ok(Math.abs(to.y-from.y-from.height-4)<1 || Math.abs(from.y-to.y-to.height-4)<1,'列表离按钮不是 4')
  assert.equal((await list.locator('button').first().boundingBox()).height,34)
  await page.keyboard.press('ArrowDown')
  await page.keyboard.press('Escape')
  assert.equal(await list.count(),0)
  assert.equal(await button.textContent(),'文件名')
  assert.ok(await button.evaluate(el=>el===document.activeElement))
  await page.keyboard.press('ArrowDown')
  await list.waitFor()
  await page.keyboard.press('ArrowDown')
  await page.keyboard.press('ArrowDown')
  await page.keyboard.press('Enter')
  assert.equal(await button.textContent(),'添加时间')
  // 缩放：选步长只收小列表，选大小整个收起
  const zoom = await find('.lib').evaluate(()=>library.findIndex(item=>item[1]==='ZoomControl'))
  await page.goto(base+'#component/'+zoom)
  const panel = find('.ylZoom:popover-open')
  await find('.vbValue').click()
  await panel.waitFor()
  await panel.locator('.menuKey').click()
  await panel.locator('.ylList:popover-open').waitFor()
  await panel.locator('.ylList button').nth(2).click()
  assert.equal(await panel.locator('.menuKey').textContent(),'25 个百分点')
  await panel.locator('[data-zoom="100"]').click()
  assert.equal(await panel.count(),0)
  assert.equal(await find('.vbValue').textContent(),'100%')
  assert.equal(await find('select').count(),0)
  await page.goto(base+'#grid')
  const picker = find('[data-cmd=sortKey]'), dates = find('.dateKey'), menu = find('.popupDemo[role=menu]')
  const choose = async i => {
    await picker.click()
    await menu.locator('[data-key="'+i+'"]').click()
  }
  const segment = (s,i) => find('[data-seg='+s+'] button').nth(i).click()
  const groups = () => find('.groupTitle').evaluateAll(nodes => nodes.map(n => n.firstChild.textContent))
  const reset = find('[data-cmd=reset]'), order = find('[data-part=order]')
  assert.ok(await reset.isDisabled())
  await picker.press('Enter')
  assert.deepEqual(await menu.locator('button').allTextContents(),names)
  assert.equal(await menu.locator('[aria-checked=true]').innerText(),'文件名')
  await page.keyboard.press('ArrowDown')
  assert.equal(await menu.locator(':focus').innerText(),'拍摄时间')
  await page.keyboard.press('Escape')
  assert.equal(await find('[data-cmd=sortKey]:focus').innerText(),'文件名')
  // 换排序只改组内先后，每组里有哪些不变
  const members = () => find('.tiles').evaluateAll(rows => rows.map(g => [...g.querySelectorAll('.tile')].map(t => t.dataset.id).sort().join()))
  const pickDate = async i => {
    await dates.click()
    await menu.locator('[data-basis="'+i+'"]').click()
  }
  const toolbar = find('.toolbar [data-cmd=sort]')
  assert.equal(await toolbar.innerText(),'按远近')
  const before = await members()
  for (const [i,label,way] of [[2,'添加时间','最新在前'],[1,'拍摄时间','最早在前'],[3,'创建时间','最早在前'],[4,'修改时间','最早在前'],[5,'星级','从高到低']]) {
    await choose(i)
    assert.equal(await picker.innerText(),label)
    assert.equal(await find('[data-seg=dir] .sel').innerText(),way)
    assert.deepEqual(await members(),before)
  }
  assert.equal(await find('.sortLabel').innerText(),'组内排序')
  // 分组日期单独选，说明和标题跟着换
  await pickDate(1)
  assert.match(await find('.dateSource').innerText(),/没有添加时间/)
  const added = await groups()
  assert.equal(added[0],'昨天')
  assert.equal(added.at(-1),'日期未知')
  assert.match(await find('.groupTitle small').first().innerText(),/^· 添加 · \d+$/)
  assert.match(await find('.groupTitle small').last().innerText(),/没有添加时间/)
  await segment('order',0)
  assert.deepEqual(await groups(),[...added.slice(0,-1).reverse(),'日期未知'])
  await pickDate(2)
  assert.equal((await groups())[0],'文件夹')
  await segment('order',1)
  assert.equal((await groups())[0],'文件夹')
  await segment('unit',2)
  assert.equal(await toolbar.innerText(),'按日')
  await segment('unit',4)
  assert.ok(await find('[data-cmd=jump]').isHidden())
  await reset.click()
  assert.equal(await picker.innerText(),'文件名')
  assert.deepEqual(await groups(),['文件夹','2026年','2025年','日期未知'])
  await segment('unit',0)
  assert.ok(await order.isHidden())
  assert.equal(await toolbar.innerText(),'排序与分组')
  assert.deepEqual(await find('.tile span').allTextContents().then(items=>items.slice(0,3)),['1 初选','2 精修','10 交付'])
  await choose(2)
  await find('.tree [data-folder="雪山来信"]').click()
  await find('[data-cmd=sort]').click()
  assert.equal(await picker.innerText(),'添加时间')
  assert.deepEqual(await groups(),[])

  await page.goto(base+'#sidebar')
  const current = find('.tree [aria-current=true]')
  // 当前目录滚出视野后，才浮出「回到 名称」
  const back = find('[data-cmd=locate]')
  await current.waitFor()
  assert.ok(await back.isHidden())
  await find('.sideScroll .sortViewport').evaluate(el=>{el.scrollTop=el.scrollHeight})
  await back.waitFor()
  assert.match(await back.innerText(),/回到 示例素材$/)
  await back.click()
  await back.waitFor({state:'hidden'})
  assert.equal(await current.getAttribute('data-folder'),'示例素材')
  assert.ok(await current.evaluate(el=>el===document.activeElement))
  await find('[data-cmd=height]').click()
  const viewport = find('#heightDemo .sortViewport')
  assert.ok(await viewport.evaluate(el=>el.scrollHeight>el.clientHeight && el.scrollWidth===el.clientWidth))
  console.log('六项排序、分组和排序互不影响、分组日期、未知日期、跨目录设置、侧栏定位和短窗通过')
}

async function verify(browser) {
  const file = process.argv[2] || path.join(__dirname, '../docs/design-v1.html')
  const base = pathToFileURL(path.resolve(file)).href
  const page = await browser.newPage({
    viewport: {width: 1440, height: 960}, deviceScaleFactor: 2, offline: true
  })
  const errors = []
  page.on('pageerror', e => errors.push(e.message))
  page.on('requestfailed', r => {
    if (r.failure()?.errorText !== 'net::ERR_ABORTED') errors.push(r.url().slice(0, 120))
  })
  page.setDefaultTimeout(5000)
  const frame = page.frameLocator('#gallery')
  const shot = async name => {
    if (process.argv[3]) await page.screenshot({path: path.join(process.argv[3], name + '.png'), fullPage: true})
  }

  // 先测静止态，避免上一个场景遗留的指针命中滑块。
  await page.goto(base + '#component/11')
  await verifyThinScrollbar(frame.locator('.yhRows'))
  await verifyThinScrollbar(frame.locator('#result'))
  await verifyThinScrollbar(frame.locator('.libbody'))
  await page.goto(base + '#grid')
  await verifyThinScrollbar(frame.locator('.gridScroll .sortViewport'))
  // 对照真实尺寸和伪元素。元素即使存在，缺少样式时也可能宽度为 0。
  await page.goto(base + '#components')
  const card = name => frame.locator('.ovCard[aria-label="' + name + '"]')
  const dimensions = loc => loc.evaluate(el => [el.offsetWidth, el.offsetHeight])
  const glyphs = loc => loc.evaluateAll(icons => icons.map(icon => {
    const svg = icon.querySelector('svg')
    return [icon.offsetWidth, icon.offsetHeight, svg.clientWidth, svg.clientHeight, svg.getBBox().height > 0]
  }))
  const icon = [32, 32, 15, 15, true]
  const play = card('图标按钮').locator('.glass')
  await play.waitFor()
  const sampleList = card('滚动区域').locator('.nativeScroll')
  await verifyThinScrollbar(page.locator('html'))
  await verifyThinScrollbar(sampleList)
  for (const mode of [{contrast: 'more'}, {contrast: 'no-preference', forcedColors: 'active'}]) {
    await page.emulateMedia(mode)
    assert.equal(await sampleList.evaluate(el => getComputedStyle(el, '::-webkit-scrollbar').width), 'auto')
  }
  await page.emulateMedia({forcedColors: 'none'})
  await verifyCatalog(page,frame,base)
  console.log('设计语言、组件预览、目录、网格的细滚动条、信息覆层隐藏和高对比度回退通过')
  const inspect = async () => {
    assert.deepEqual(await dimensions(play), [104, 36])
    assert.deepEqual(await glyphs(play.locator('button')), [icon, icon, icon])
    assert.deepEqual(await glyphs(frame.locator('.ovRight button.icon')), [icon, icon, icon])
    for (const name of ['操作按钮', '弹窗', '更新提醒卡', '浮层']) {
      const result = await card(name).locator('.action').first().evaluate(el => {
        const fill = getComputedStyle(el, '::after')
        return [el.offsetHeight, fill.height, fill.backgroundColor]
      })
      assert.deepEqual(result.slice(0, 2), [34, '28px'], name)
      assert.notEqual(result[2], 'rgba(0, 0, 0, 0)', name)
    }
    for (const name of ['搜索框', '文本框', '单选行']) {
      const styles = await card(name).locator('.search,.pick').evaluate(el => {
        const css = getComputedStyle(el)
        return [el.offsetHeight, css.paddingLeft, css.borderRadius]
      })
      assert.deepEqual(styles, name === '单选行' ? [34, '10px', '10px'] : [32, '9px', '9px'], name)
    }
  }
  const jade = 'rgb(144, 217, 196)'
  const ink = 'rgb(18, 32, 29)'
  const porcelain = 'rgb(236, 242, 239)'
  const highlight = 'rgb(32, 92, 80)'
  const paint = loc => loc.evaluate(async el => {
    await Promise.all(el.getAnimations().filter(a => a instanceof CSSTransition).map(a => a.finished))
    const css = getComputedStyle(el)
    return [css.backgroundColor, css.color]
  })
  const inspectPlay = async loc => {
    assert.deepEqual(await paint(loc), [jade, ink])
    await page.emulateMedia({contrast: 'more'})
    assert.deepEqual(await paint(loc), [porcelain, ink])
    await page.emulateMedia({contrast: 'no-preference'})
    assert.deepEqual(await paint(loc), [jade, ink])
  }
  const inspectTheme = async mode => {
    await play.waitFor()
    assert.equal(await page.locator('html').getAttribute('data-mode'), mode)
    assert.equal(await page.locator('[data-theme="' + mode + '"]').getAttribute('aria-pressed'), 'true')
    const state = await frame.locator('html').evaluate(async root => {
      const segment = root.querySelector('.ovCard .segs .sel')
      const controls = ['input[switch]', '.tick input:checked', 'input[type=radio]', 'input[type=range]', 'progress']
        .map(selector => root.querySelector('.ovCard ' + selector))
      await Promise.all([segment, ...controls].flatMap(el => el.getAnimations().map(a => a.finished)))
      const css = getComputedStyle(segment)
      return {
        mode: root.dataset.theme,
        accents: controls.map(el => getComputedStyle(el).accentColor),
        fills: controls.slice(0, 2).map(el => getComputedStyle(el).backgroundColor),
        selection: getComputedStyle(root, '::selection').backgroundColor,
        segment: [css.backgroundColor, css.color],
        focus: getComputedStyle(root).getPropertyValue('--focus').trim()
      }
    })
    assert.equal(state.mode, mode)
    assert.equal(new Set(state.accents).size, 1)
    assert.deepEqual(state.fills, state.accents.slice(0, 2))
    if (mode === 'jade') {
      assert.equal(state.accents[0], jade)
      assert.equal(state.selection, highlight)
      assert.deepEqual(state.segment, [jade, ink])
      assert.equal(state.focus.toUpperCase(), '#90D9C4')
    } else {
      // 系统色取决于测试机设置，不断言是固定蓝色。
      assert.match(state.focus, /^(AccentColor|Highlight)$/i)
      assert.notEqual(state.segment[0], jade)
    }
  }
  await inspectTheme('jade')
  await inspect()
  await page.locator('[data-theme=system]').click()
  await inspectTheme('system')
  await inspect()
  await page.reload()
  await inspectTheme('system')
  await page.locator('[data-theme=jade]').click()
  await inspectTheme('jade')
  await inspectPlay(frame.locator('.ovRight>.glass button.icon').nth(1))
  console.log('默认玉青、系统对照、刷新和恢复后的开关、勾选、单选、分段、焦点、滑块与进度通过')
  const tags = card('标签')
  await tags.locator('[data-tag-remove]').first().focus()
  await page.keyboard.press('Enter')
  assert.equal(await tags.locator('.tagCapsule').count(), 1)
  await tags.locator('[data-tag-reset]').click()
  assert.equal(await tags.locator('.tagCapsule').count(), 2)
  await card('图标按钮').locator('a').click()
  const plates = frame.locator('.variations .glass')
  await plates.first().waitFor()
  assert.deepEqual(await plates.evaluateAll(list => list.map(el => [el.offsetWidth, el.offsetHeight])),
                   Array(5).fill([36, 36]))
  assert.deepEqual(await glyphs(plates.locator('button')), Array(5).fill(icon))
  await shot('1107-图标按钮五态')
  await page.goto(base + '#component/0')
  await frame.locator('[data-button-kind=round]').click()
  await inspectPlay(frame.locator('.dock .roundKey'))
  await page.goto(base + '#component/20')
  await frame.locator('.tagPanel').waitFor()
  await frame.locator('.tagPanel .tagCapsule').first().hover()
  await shot('1108-标签')
  console.log('两种主题下的总览、图标按钮五态及标签恢复通过')

  await page.goto(base + '#component/11')
  const tree = frame.locator('.yhRows')
  await tree.locator('[tabindex="0"]').press('ArrowDown')
  const focused = tree.locator('.yhNode:focus-visible')
  assert.equal((await paint(focused))[0], highlight)
  assert.equal(await focused.getAttribute('aria-selected'), 'false')
  await focused.press('Enter')
  assert.equal((await paint(tree.locator('[aria-selected=true]')))[0], highlight)
  await tree.locator('[aria-selected=true]').press('Escape')
  assert.notEqual((await paint(tree.locator('[aria-selected=true]')))[0], highlight)
  await page.goto(base + '#video')
  const needle = frame.locator('#vp .needle')
  assert.deepEqual(await dimensions(needle), [3, 46])
  assert.equal((await paint(needle))[0], jade)
  await frame.locator('#vpNext:enabled').click()
  assert.equal((await paint(needle))[0], jade)
  console.log('目录焦点与当前目录独立，视频选帧在静止、步进时使用玉青')

  const inspectTile = async loc => {
    const [inset, ring] = await loc.evaluate(el => {
      const css = getComputedStyle(el, '::after')
      return [css.left, css.boxShadow]
    })
    assert.equal(inset, '-2.5px')
    assert(ring.includes(jade) && ring.includes('2.5px'), ring)
  }
  await verifyArrangement(page,frame,base)
  await page.goto(base + '#grid')
  await frame.locator('[data-cmd=all]').click()
  const tile = frame.locator('.tile[aria-pressed=true]').first()
  await inspectTile(tile.locator('.pic'))
  assert.deepEqual(await paint(tile.locator('.mark')), [jade, ink])
  assert.deepEqual(await dimensions(tile.locator('.mark')), [20, 20])
  await page.goto(base + '#effect/Look.tileSelected')
  await inspectTile(page.locator('.ytfx-picked'))
  await page.goto(base + '#effect/Look.thumbSelected')
  const thumb = page.locator('[data-effect=thumbSelected] .ytfx-chosen')
  assert.deepEqual(await dimensions(thumb), [90, 60])
  assert.deepEqual(await thumb.evaluate(el => {
    const css = getComputedStyle(el)
    return [css.outlineColor, css.outlineWidth, css.outlineOffset]
  }), [jade, '2px', '2px'])
  await page.goto(base + '#effect/Look.shadowBar')
  const bar = page.locator('.ytfx-bar')
  const pause = bar.locator('svg').nth(1)
  assert.equal((await dimensions(bar))[1], 51)
  assert.deepEqual(await pause.evaluate(svg => [svg.clientWidth, svg.clientHeight]), [36, 36])
  await inspectPlay(pause)
  console.log('总览、圆形播放和放映条的玉青常态、增强对比瓷白及墨绿符号通过')
  for (const token of ['gridSliderKnobShadow', 'videoBarTint']) {
    await page.goto(base + '#effect/Look.' + token)
    const track = page.locator('[data-effect="' + token + '"] .ytfx-track')
    assert((await track.evaluate(el => getComputedStyle(el).backgroundImage)).includes(jade), token)
  }
  console.log('网格、底片选中框及网格缩放、视频进度轨道通过')

  await page.goto(base + '#motion/Look.pagerFadeIn')
  const stage = page.locator('#pagerPhotos')
  const prev = stage.locator('button').first()
  const next = stage.locator('button').last()
  await next.waitFor()
  const timeline = page.locator('.sampleTime input')
  assert.equal(await timeline.evaluate(el => getComputedStyle(el).accentColor), jade)
  await timeline.focus()
  await page.keyboard.press('End')
  await timeline.blur()
  await stage.locator('img').evaluate(img => img.decode())
  await shot('1106-翻页键')
  await next.focus()
  await page.keyboard.press('Enter')
  assert(await next.isDisabled())
  assert(await prev.evaluate(e => document.activeElement === e))
  await page.keyboard.press('ArrowLeft')
  await prev.click()
  assert(await prev.isDisabled())
  await next.click()
  await page.locator('#pagerExample input').click()
  const box = await stage.boundingBox()
  await page.mouse.click(box.x + box.width - 4, box.y + 30)
  assert(await next.isEnabled())
  assert(await next.evaluate(el => el.classList.contains('near')))
  await next.click()
  assert(await next.isDisabled())
  await page.locator('#pagerExample a').click()
  await frame.locator('.pagerLink').click()
  await next.waitFor()
  assert(await next.isDisabled())
  const position = await page.locator('#pagerExample output').innerText()
  await page.locator('#foundations a[href="#colors"]').click()
  // hashchange 在下一轮事件循环切换示例，等音量面板可见后再发送按键。
  const volume = page.locator('.volume input')
  await volume.waitFor()
  assert.equal(await volume.evaluate(el => getComputedStyle(el).accentColor), jade)
  await volume.press('Home')
  assert.equal(await page.locator('.volume output').innerText(), '0%')
  await page.locator('#reset').click()
  assert.equal(await page.locator('.volume output').innerText(), '60%')
  await page.goto(base + '#motion/Look.pagerFadeIn')
  await next.waitFor()
  assert.equal(await page.locator('#pagerExample output').innerText(), position)
  assert.deepEqual(errors, [])
  console.log('翻页方向、禁用、键盘、边缘响应、详情往返与音量隔离通过')
}

;(async () => {
  const browser = await chromium.launch({channel: 'chrome', headless: true})
  try { await verify(browser) } finally { await browser.close() }
})().catch(e => { console.error(e); process.exitCode = 1 })
