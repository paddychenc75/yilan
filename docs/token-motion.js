// 只复现控件的可见变化。播放、暂停和减弱动态效果由文档页统一管理。
(() => {
  'use strict';

  // 从 Swift 生成的数据里取时长和曲线。弹簧按零初速度采样，时间轴取 Look 注释中的收敛时间。
  function timing(t) {
    const numbers = t.raw.match(/\d+(?:\.\d+)?/g).map(Number);
    if (t.raw.includes('spring(')) {
      return { duration: 420, response: numbers[0], damping: numbers[1] };
    }
    const duration = Math.round(numbers.pop() * 1000);
    const easing = t.raw.includes('timingCurve(') ? 'cubic-bezier(' + numbers.join(',') + ')' : 'ease-out';
    return { duration, easing };
  }

  function spring({ response, damping, duration }) {
    const b = Math.sqrt(1 - damping * damping);
    const steps = Math.ceil(duration / 10);
    return Array.from({ length: steps + 1 }, (_, index) => {
      const t = 2 * Math.PI / response * duration / 1000 * index / steps;
      const distance = Math.exp(-damping * t) * (Math.cos(b * t) + damping / b * Math.sin(b * t));
      return { transform: 'translateX(' + (index === steps ? 100 : (1 - distance) * 100) + '%)' };
    });
  }

  const photo = name => '<div class="ym-photo ym-' + name + '"></div>';
  const icon = path => '<svg viewBox="0 0 24 24" aria-hidden="true">' + path + '</svg>';
  const toolbar = '<div class="ym-bar"><div class="ym-item">' +
    icon('<rect x="2.5" y="4" width="19" height="16" rx="3"/><circle cx="8" cy="9" r="1.25"/><path d="m4 18 5-5 3 3 4-5 5 6"/>') +
    '加相框</div><div>' +
    icon('<rect x="2" y="4.5" width="20" height="15" rx="3.5"/><path d="M10 9v6l5-3Z" fill="currentColor"/>') +
    '放映</div></div>';
  const filters = '<div class="ym-filter"><div class="ym-track"><div class="ym-thumb"></div></div>' +
    '<div class="ym-all">全部<span>24</span></div><div class="ym-images">图片<span>21</span></div>' +
    '<div>视频<span>3</span></div></div>';
  // 整组动画共享 0…duration 毫秒的时间轴，短动画结束后保持最后一帧。
  window.tokenMotion = function tokenMotion(t, stage) {
    const root = document.createElement('div');
    root.className = 'ym-demo';
    root.setAttribute('aria-hidden', 'true');
    stage.replaceChildren(root);
    const animations = [];
    const time = timing(t);
    const related = name => timing(window.YILAN_TOKENS.find(item => item.name === name));
    const find = selector => root.querySelector(selector);
    function animate(element, frames, { duration = time.duration, easing = time.easing, delay = 0 } = {}) {
      const node = typeof element === 'string' ? find(element) : element;
      const animation = node.animate(frames, { duration, delay, easing, fill: 'both' });
      animation.pause();
      animation.currentTime = 0;
      animations.push(animation);
    }
    const sample = (title, description, duration = time.duration) => ({ title, description, duration, animations });

    switch (t.name) {
      case 'YilanMetrics.feedbackDuration':
        root.innerHTML = toolbar;
        animate('.ym-item', { backgroundColor: ['rgb(255 255 255 / 0)', 'rgb(255 255 255 / .08)'] });
        return sample('工具栏悬停', '指针移入「加相框」，仅该按钮的底色渐亮。');

      case 'YilanMetrics.coverExpandDuration':
      case 'YilanMetrics.coverCollapseDuration': {
        const expand = t.name === 'YilanMetrics.coverExpandDuration';
        root.innerHTML = '<div class="ym-stack">' + photo('sky') + photo('hill') + photo('lake') + '</div>';
        // YilanAlbumCover.Pose，按从后到前的绘制顺序。
        for (const [index, side] of [1, -1, 0].entries()) {
          const transform = [false, true].map(open => {
            const x = side * (open ? 8 : 4);
            const y = !side && !open ? 2 : -1;
            const angle = side * (open ? 15 : 9);
            const scale = open ? (side ? .94 : 1.04) : 1;
            return 'translate(' + x + 'px,' + y + 'px) rotate(' + angle + 'deg) scale(' + scale + ')';
          });
          animate(find('.ym-stack').children[index], { transform: expand ? transform : transform.reverse() });
        }
        return expand ? sample('叠片展开', '悬停时两侧照片向外展开，前片微微抬起。此处放大 3 倍。') :
          sample('叠片收起', '指针离开时两侧照片收拢，前片落回原位。此处放大 3 倍。');
      }

      case 'Look.segmentText':
        root.innerHTML = filters;
        animate('.ym-images', { opacity: [.74, .95] });
        return sample('分段文字悬停', '指针经过「图片」，文字提亮，选中项仍为「全部」。');

      case 'Look.segmentSpring':
      case 'Look.segmentReduced': {
        root.innerHTML = filters;
        const reduced = t.name === 'Look.segmentReduced';
        const label = reduced ? time : related('Look.segmentText');
        animate('.ym-all', { opacity: [1, .74] }, label);
        animate('.ym-images', { opacity: [.74, 1] }, label);
        if (reduced) {
          const next = find('.ym-thumb').cloneNode();
          next.style.transform = 'translateX(100%)';
          find('.ym-track').append(next);
          animate('.ym-thumb', { opacity: [1, 0] });
          animate(next, { opacity: [0, 1] });
          return sample('分段切换 · 减弱动态', '原位淡出「全部」的选中底色，同时淡入「图片」的底色。');
        }
        animate('.ym-thumb', spring(time), { easing: 'linear' });
        return sample('分段切换', '选中底色滑向「图片」并轻微回弹。按原生弹簧参数近似，约 420 毫秒落定。');
      }

      case 'Look.pagerFadeIn':
      case 'Look.pagerFadeOutDelay':
      case 'Look.pagerFadeOut':
      case 'Look.pagerPressCurve': {
        const release = t.name === 'Look.pagerPressCurve';
        root.innerHTML = photo('lake') + pagerPreview.face('next',release ? 'release' : 'rest');
        find('.pagerFace').classList.add('ym-pager');
        if (release) {
          animate('.ym-pager', { transform: ['scale(' + pagerPreview.pressScale + ')', 'scale(1)'] });
          animate('.pagerHighlight', { opacity: [1, 0] });
          return sample('翻页键回弹', '松开按键，从原尺寸的 92% 回到悬停状态。');
        }
        if (t.name === 'Look.pagerFadeIn') {
          animate('.ym-pager', { opacity: [0, 1] });
          return sample('翻页键出现', '指针进入画面右侧 80 点范围，下一张按钮淡入。');
        }
        const delay = t.name === 'Look.pagerFadeOutDelay' ? time.duration : 0;
        const fade = delay ? related('Look.pagerFadeOut') : time;
        animate('.ym-pager', { opacity: [1, 0] }, { duration: fade.duration, easing: 'ease-in-out', delay });
        return delay ? sample('翻页键延迟隐藏', '指针离开后等待 ' + delay + ' 毫秒，再用 ' + fade.duration + ' 毫秒淡出。', delay + fade.duration) :
          sample('翻页键淡出', '仅演示等待结束后的淡出过程。');
      }

      case 'Look.ambientFade':
      case 'Look.ambientFadeReduced':
        root.innerHTML = '<div class="ym-ambient">' + photo('sky') + photo('lake') + '</div>' + photo('lake');
        animate('.ym-ambient .ym-lake', { opacity: [0, 1] }, { easing: 'ease-in-out' });
        return sample(t.name === 'Look.ambientFade' ? '环境光换片' : '环境光换片 · 减弱动态',
          '主图切换后，背景从上一张的晴空渐变为湖畔暮色。浏览器近似呈现原生模糊。');
    }
  };
})();
