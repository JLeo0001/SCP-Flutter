/// 阅读页增强 CSS 与 JS 注入脚本：
/// - 页内搜索高亮与上/下一个跳转（自动展开折叠块）
/// - 一键展开/收起全部折叠块
/// - 正文划线高亮回显、点击编辑批注与定位跳转
/// - 图片在线加载加速（WebP CDN 代理 + 失败/超时自动回退原图）
/// - 图片集合提取并桥接原生全屏灯箱
String buildReaderEnhancementsCss() {
  return '''
  mark._find-hit {
    background: rgba(250, 204, 21, 0.38);
    color: inherit;
    border-radius: 3px;
    padding: 0 1px;
  }
  mark._find-hit._find-cur {
    background: #f97316;
    color: #fff !important;
    box-shadow: 0 0 0 2px rgba(249, 115, 22, 0.35);
  }
  mark._hl-mark {
    color: inherit;
    border-radius: 3px;
    padding: 0 1px;
    cursor: pointer;
    transition: box-shadow .18s ease;
  }
  mark._hl-mark._hl-amber { background: rgba(245, 158, 11, 0.28); }
  mark._hl-mark._hl-mint  { background: rgba(16, 185, 129, 0.25); }
  mark._hl-mark._hl-sky   { background: rgba(59, 130, 246, 0.24); }
  mark._hl-mark._hl-rose  { background: rgba(244, 63, 94, 0.24); }
  mark._hl-mark[data-has-note="1"] {
    text-decoration: underline wavy;
    text-decoration-thickness: 1.4px;
    text-underline-offset: 3px;
  }
  mark._hl-mark._hl-pulse {
    box-shadow: 0 0 0 3px rgba(245, 158, 11, 0.55);
  }
''';
}

String buildReaderEnhancementsJs() {
  return r'''
(function(){
  if (window.__readerExt) return;

  function postReader(obj) {
    try {
      if (window.Reader && Reader.postMessage) {
        Reader.postMessage(JSON.stringify(obj));
      }
    } catch (_) {}
  }

  function revealAncestors(el) {
    var cur = el;
    var changed = false;
    while (cur && cur !== document.body) {
      if (cur.classList) {
        if (cur.classList.contains('collapsible-block-unfolded')) {
          var cb = cur.closest('.collapsible-block');
          if (cb) {
            var cf = cb.querySelector('.collapsible-block-folded');
            if (cf && cf.style.display !== 'none') {
              cf.style.display = 'none';
              cur.style.display = 'block';
              changed = true;
            }
          }
        }
        if (cur.classList.contains('foldable-block-unfolded')) {
          var fb = cur.closest('.foldable-block');
          if (fb) {
            var ff = fb.querySelector('.foldable-block-folded');
            if (ff && ff.style.display !== 'none') {
              ff.style.display = 'none';
              cur.style.display = 'block';
              changed = true;
            }
          }
        }
      }
      if (cur.tagName === 'DETAILS' && !cur.open) {
        cur.open = true;
        changed = true;
      }
      cur = cur.parentElement;
    }
    if (changed && window.__remeasureToc) {
      setTimeout(window.__remeasureToc, 80);
    }
    return changed;
  }

  function unwrapSelector(sel) {
    var nodes = document.querySelectorAll(sel);
    for (var i = 0; i < nodes.length; i++) {
      var m = nodes[i];
      var p = m.parentNode;
      if (!p) continue;
      while (m.firstChild) p.insertBefore(m.firstChild, m);
      p.removeChild(m);
      p.normalize();
    }
  }

  function isSkippableNode(node) {
    var p = node.parentElement;
    if (!p) return true;
    return !!p.closest('script, style, noscript, #toc, #_fnpop, #_lightbox, #_progress, #_ruler, mark._find-hit');
  }

  // ── 页内搜索 ──
  var findHits = [];
  var findCur = -1;

  function focusFindHit(idx) {
    if (!findHits.length) {
      postReader({ t: 'find', total: 0, current: 0 });
      return;
    }
    if (findCur >= 0 && findCur < findHits.length) {
      findHits[findCur].classList.remove('_find-cur');
    }
    findCur = ((idx % findHits.length) + findHits.length) % findHits.length;
    var el = findHits[findCur];
    el.classList.add('_find-cur');
    var rev = revealAncestors(el);
    var go = function() {
      try { el.scrollIntoView({ behavior: 'smooth', block: 'center' }); } catch (_) {}
    };
    if (rev) requestAnimationFrame(go); else go();
    postReader({ t: 'find', total: findHits.length, current: findCur + 1 });
  }

  function findClear() {
    unwrapSelector('mark._find-hit');
    findHits = [];
    findCur = -1;
    postReader({ t: 'find', total: 0, current: 0 });
  }

  function findInPage(query) {
    unwrapSelector('mark._find-hit');
    findHits = [];
    findCur = -1;
    var q = (query || '').trim();
    if (!q) {
      postReader({ t: 'find', total: 0, current: 0 });
      return;
    }
    var ql = q.toLowerCase();
    var walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT, null, false);
    var textNodes = [];
    var n;
    while ((n = walker.nextNode())) {
      if (!n.nodeValue || !n.nodeValue.trim()) continue;
      if (isSkippableNode(n)) continue;
      if (n.nodeValue.toLowerCase().indexOf(ql) >= 0) textNodes.push(n);
    }
    for (var i = 0; i < textNodes.length; i++) {
      var tn = textNodes[i];
      var val = tn.nodeValue;
      var low = val.toLowerCase();
      var pos = 0;
      var idx;
      var frag = document.createDocumentFragment();
      while ((idx = low.indexOf(ql, pos)) >= 0) {
        if (idx > pos) frag.appendChild(document.createTextNode(val.slice(pos, idx)));
        var mk = document.createElement('mark');
        mk.className = '_find-hit';
        mk.textContent = val.slice(idx, idx + q.length);
        frag.appendChild(mk);
        findHits.push(mk);
        pos = idx + q.length;
      }
      if (pos < val.length) frag.appendChild(document.createTextNode(val.slice(pos)));
      if (tn.parentNode) tn.parentNode.replaceChild(frag, tn);
    }
    if (findHits.length) {
      focusFindHit(0);
    } else {
      postReader({ t: 'find', total: 0, current: 0 });
    }
  }

  // ── 一键展开/收起全部折叠块 ──
  function toggleAllCollapsibles(expand) {
    var count = 0;
    var cbs = document.querySelectorAll('.collapsible-block');
    for (var i = 0; i < cbs.length; i++) {
      var f = cbs[i].querySelector('.collapsible-block-folded');
      var u = cbs[i].querySelector('.collapsible-block-unfolded');
      if (f && u) {
        f.style.display = expand ? 'none' : 'block';
        u.style.display = expand ? 'block' : 'none';
        count++;
      }
    }
    var fbs = document.querySelectorAll('.foldable-block');
    for (var j = 0; j < fbs.length; j++) {
      var ff = fbs[j].querySelector('.foldable-block-folded');
      var fu = fbs[j].querySelector('.foldable-block-unfolded');
      if (ff && fu) {
        ff.style.display = expand ? 'none' : 'block';
        fu.style.display = expand ? 'block' : 'none';
        count++;
      }
    }
    var dets = document.querySelectorAll('details');
    for (var k = 0; k < dets.length; k++) {
      dets[k].open = !!expand;
      count++;
    }
    if (window.__remeasureToc) setTimeout(window.__remeasureToc, 80);
    return count;
  }

  // ── 正文划线高亮回显 ──
  function applyHighlights(list) {
    unwrapSelector('mark._hl-mark');
    if (!Array.isArray(list) || !list.length) return;
    for (var h = 0; h < list.length; h++) {
      var item = list[h];
      if (!item || !item.id || !item.quote) continue;
      var q = String(item.quote).trim();
      if (!q) continue;
      var needles = [q];
      var firstLine = q.split(/\r?\n/)[0].trim();
      if (firstLine && firstLine !== q) needles.push(firstLine);
      if (firstLine.length > 60) needles.push(firstLine.slice(0, 60));

      var applied = false;
      for (var ni = 0; ni < needles.length && !applied; ni++) {
        var needle = needles[ni];
        var walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT, null, false);
        var node;
        while ((node = walker.nextNode())) {
          if (!node.nodeValue) continue;
          var pe = node.parentElement;
          if (!pe || pe.closest('script, style, noscript, #toc, #_fnpop, mark._hl-mark')) continue;
          var idx = node.nodeValue.indexOf(needle);
          if (idx >= 0) {
            var val = node.nodeValue;
            var frag = document.createDocumentFragment();
            if (idx > 0) frag.appendChild(document.createTextNode(val.slice(0, idx)));
            var mk = document.createElement('mark');
            mk.className = '_hl-mark _hl-' + (item.color || 'amber');
            mk.setAttribute('data-hl-id', String(item.id));
            mk.setAttribute('data-has-note', item.hasNote ? '1' : '0');
            mk.textContent = val.slice(idx, idx + needle.length);
            frag.appendChild(mk);
            if (idx + needle.length < val.length) {
              frag.appendChild(document.createTextNode(val.slice(idx + needle.length)));
            }
            if (node.parentNode) node.parentNode.replaceChild(frag, node);
            applied = true;
            break;
          }
        }
      }
    }
  }

  function jumpHighlight(id) {
    var el = document.querySelector('mark._hl-mark[data-hl-id="' + String(id).replace(/"/g, '\\"') + '"]');
    if (!el) return;
    var rev = revealAncestors(el);
    var go = function() {
      try { el.scrollIntoView({ behavior: 'smooth', block: 'center' }); } catch (_) {}
      el.classList.add('_hl-pulse');
      setTimeout(function(){ el.classList.remove('_hl-pulse'); }, 1200);
    };
    if (rev) requestAnimationFrame(go); else go();
  }

  // 点击正文划线 → 通知 Flutter 打开批注编辑器
  document.addEventListener('click', function(e) {
    var mk = e.target && e.target.closest ? e.target.closest('mark._hl-mark') : null;
    if (mk) {
      var id = mk.getAttribute('data-hl-id');
      if (id) {
        e.preventDefault();
        e.stopPropagation();
        postReader({ t: 'hl_click', id: id });
      }
    }
  }, true);

  // ── 文档图片在线加速（WebP 压缩代理 + 失败/超时自动回退原图） ──
  function shouldProxyImage(url) {
    if (!url || url.indexOf('http') !== 0) return false;
    if (url.indexOf('wsrv.nl') >= 0 || url.indexOf('127.0.0.1') >= 0 || url.indexOf('localhost') >= 0) return false;
    if (/\.(gif|svg)(\?.*)?$/i.test(url)) return false;
    return /(wdfiles\.com|wikidot\.com|imgur\.com|wikimedia\.org|scp-wiki)/i.test(url);
  }

  function buildAcceleratedUrl(orig) {
    if (window.__imgProxyBase) {
      return window.__imgProxyBase + '/img?u=' + encodeURIComponent(orig);
    }
    return 'https://wsrv.nl/?url=' + encodeURIComponent(orig) + '&w=1280&q=82&we&output=webp';
  }

  function accelerateImages() {
    var imgs = document.querySelectorAll('img');
    var hasLocalProxy = !!window.__imgProxyBase;
    for (var i = 0; i < imgs.length; i++) {
      (function(im, idx) {
        if (im.getAttribute('data-accel-done') === '1') return;
        im.setAttribute('data-accel-done', '1');
        im.decoding = 'async';
        if (idx < 2) {
          try { im.setAttribute('fetchpriority', 'high'); } catch (_) {}
          im.loading = 'eager';
        } else {
          im.loading = 'lazy';
        }
        var raw = im.getAttribute('data-orig-src') || im.getAttribute('src') || '';
        if (!raw) return;
        var abs = raw;
        if (raw.indexOf('//') === 0) abs = 'https:' + raw;
        else if (raw.indexOf('/') === 0) abs = location.origin + raw;
        if (abs.indexOf('http') !== 0 || abs.indexOf('127.0.0.1') >= 0 || abs.indexOf('localhost') >= 0) return;
        if (!hasLocalProxy && !shouldProxyImage(abs)) return;
        im.setAttribute('data-orig-src', abs);
        var fallback = function() {
          if (im.getAttribute('data-fallback-used') === '1') return;
          im.setAttribute('data-fallback-used', '1');
          im.src = abs;
        };
        im.addEventListener('error', fallback, { once: true });
        im.src = buildAcceleratedUrl(abs);
        // 若代理 8 秒内未完成加载，自动回退原图链接
        setTimeout(function() {
          if (!im.complete || im.naturalWidth === 0) fallback();
        }, 8000);
      })(imgs[i], i);
    }
  }

  // ── SCP 显影模式：一键透视白色隐形字 / 透明字 / 极小字 / visibility:hidden ──
  function parseRgb(str) {
    if (!str) return null;
    var m = str.match(/rgba?\((\d+)\s*,\s*(\d+)\s*,\s*(\d+)(?:\s*,\s*([\d.]+))?\)/i);
    if (!m) return null;
    return [parseInt(m[1], 10), parseInt(m[2], 10), parseInt(m[3], 10), m[4] !== undefined ? parseFloat(m[4]) : 1];
  }

  function colorDist(a, b) {
    if (!a || !b) return 999;
    var dr = a[0] - b[0], dg = a[1] - b[1], db = a[2] - b[2];
    return Math.sqrt(dr * dr + dg * dg + db * db);
  }

  var _revealedEls = [];
  function revealHiddenText(enabled) {
    if (!enabled) {
      for (var i = 0; i < _revealedEls.length; i++) {
        var it = _revealedEls[i];
        it.el.classList.remove('_scp-revealed');
        if (it.origStyle === null) it.el.removeAttribute('style');
        else it.el.setAttribute('style', it.origStyle);
      }
      _revealedEls = [];
      return 0;
    }
    revealHiddenText(false);
    var bodyBg = parseRgb(getComputedStyle(document.body).backgroundColor) || [255, 255, 255, 1];
    var all = document.querySelectorAll('span, p, div, font, a, em, strong, li, td');
    for (var j = 0; j < all.length; j++) {
      var el = all[j];
      if (el.closest('script, style, #toc, #_fnpop, #_lightbox, .page-rate-widget-box, .collapsible-block-folded, .collapsible-block-unfolded')) continue;
      // 只检查直接包含有效文字的节点，避免把大容器整体标亮
      var hasDirectText = false;
      for (var cn = 0; cn < el.childNodes.length; cn++) {
        if (el.childNodes[cn].nodeType === 3 && el.childNodes[cn].nodeValue.trim().length > 0) {
          hasDirectText = true;
          break;
        }
      }
      if (!hasDirectText) continue;
      var cs = getComputedStyle(el);
      if (cs.display === 'none') continue;
      var fg = parseRgb(cs.color);
      var bg = parseRgb(cs.backgroundColor);
      var effBg = (bg && bg[3] > 0.2) ? bg : bodyBg;
      var op = parseFloat(cs.opacity);
      var fs = parseFloat(cs.fontSize);
      var isHidden = false;
      if (cs.visibility === 'hidden') isHidden = true;
      else if (!isNaN(op) && op < 0.15) isHidden = true;
      else if (!isNaN(fs) && fs > 0 && fs < 3) isHidden = true;
      else if (fg && fg[3] < 0.15) isHidden = true;
      else if (fg && colorDist(fg, effBg) < 28) isHidden = true;
      if (isHidden) {
        _revealedEls.push({ el: el, origStyle: el.getAttribute('style') });
        el.classList.add('_scp-revealed');
        el.style.setProperty('color', '#d97706', 'important');
        el.style.setProperty('background', 'rgba(245, 158, 11, 0.18)', 'important');
        el.style.setProperty('opacity', '1', 'important');
        el.style.setProperty('visibility', 'visible', 'important');
        if (!isNaN(fs) && fs < 12) {
          el.style.setProperty('font-size', '14px', 'important');
        }
        el.style.setProperty('border-bottom', '1.5px dashed #d97706', 'important');
        el.style.setProperty('border-radius', '3px', 'important');
        el.style.setProperty('padding', '0 3px', 'important');
      }
    }
    return _revealedEls.length;
  }

  // ── 音量键平滑翻屏 ──
  function pageScrollBy(direction) {
    var delta = Math.round(window.innerHeight * 0.84) * (direction >= 0 ? 1 : -1);
    try {
      window.scrollBy({ top: delta, behavior: 'smooth' });
    } catch (_) {
      window.scrollBy(0, delta);
    }
  }

  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', accelerateImages, { once: true });
  } else {
    accelerateImages();
  }

  // ── 收集页面图片并触发原生灯箱 ──
  function openNativeLightbox(clickedImg) {
    var imgRe = /\.(png|jpe?g|gif|webp|bmp|svg|avif)(\?.*)?$/i;
    var all = document.querySelectorAll('img');
    var items = [];
    var targetIdx = 0;
    for (var i = 0; i < all.length; i++) {
      var im = all[i];
      if (im.closest('#toc, #_fnpop, #_lightbox, .page-rate-widget-box')) continue;
      var orig = im.getAttribute('data-orig-src') || '';
      var src = im.currentSrc || im.src || orig || '';
      var la = im.closest('a');
      var href = la ? (la.href || '') : '';
      var finalSrc = imgRe.test(href) ? href : src;
      var finalOrig = imgRe.test(href) ? href : (orig || src);
      if (!finalSrc && !finalOrig) continue;
      var rect = im.getBoundingClientRect();
      var nw = im.naturalWidth || 0;
      if (im !== clickedImg && nw > 0 && nw < 40 && rect.width > 0 && rect.width < 40) continue;
      var cap = '';
      var blk = im.closest('.scp-image-block');
      if (blk) {
        var cp = blk.querySelector('.scp-image-caption');
        if (cp) cap = (cp.textContent || '').trim();
      }
      if (!cap && im.alt) cap = im.alt.trim();
      if (im === clickedImg) targetIdx = items.length;
      items.push({ src: finalSrc || finalOrig, origSrc: finalOrig || finalSrc, caption: cap });
    }
    if (!items.length) return false;
    postReader({ t: 'lightbox', index: targetIdx, items: items });
    return true;
  }

  window.__readerExt = {
    find: findInPage,
    findNext: function(){ focusFindHit(findCur + 1); },
    findPrev: function(){ focusFindHit(findCur - 1); },
    findClear: findClear,
    toggleAllCollapsibles: toggleAllCollapsibles,
    applyHighlights: applyHighlights,
    jumpHighlight: jumpHighlight,
    accelerateImages: accelerateImages,
    revealHiddenText: revealHiddenText,
    pageScrollBy: pageScrollBy,
    openNativeLightbox: openNativeLightbox
  };
})();
''';
}
