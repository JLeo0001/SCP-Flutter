/// 绿豆 TTS（di404/lvdou-tts）离线语音合成引擎配置与 WebView 运行时脚本
class LvdouVoicePreset {
  final String id;
  final String name;
  final double pitch;
  final double range;
  final double tract;
  final double speed;
  final double cord;
  final double air;
  final double shake;
  final int crowd;

  const LvdouVoicePreset({
    required this.id,
    required this.name,
    this.pitch = 0,
    this.range = 1,
    this.tract = 1,
    this.speed = 1,
    this.cord = 1,
    this.air = 1,
    this.shake = 0,
    this.crowd = 1,
  });
}

/// 与 `di404/lvdou-tts/web/js/engine.js` 对齐的 8 种官方音色预设
const List<LvdouVoicePreset> kLvdouVoices = [
  LvdouVoicePreset(id: 'lvdou', name: '绿豆'),
  LvdouVoicePreset(id: 'robot', name: '机器人', range: 0),
  LvdouVoicePreset(id: 'child', name: '小朋友', pitch: 6.5, tract: 1.2),
  LvdouVoicePreset(id: 'uncle', name: '大叔', pitch: -10, tract: 0.84),
  LvdouVoicePreset(id: 'elf', name: '小精灵', pitch: 12, tract: 1.38, speed: 1.2),
  LvdouVoicePreset(id: 'drama', name: '戏精', pitch: 1, range: 2, speed: 0.95),
  LvdouVoicePreset(
    id: 'cold',
    name: '冻僵了',
    pitch: 2,
    shake: 1.6,
    air: 1.6,
    speed: 0.9,
  ),
  LvdouVoicePreset(id: 'crowd', name: '一群绿豆', crowd: 12),
];

LvdouVoicePreset lvdouVoiceById(String id) {
  for (final v in kLvdouVoices) {
    if (v.id == id) return v;
  }
  return kLvdouVoices.first;
}

/// 离线 TTS 播放状态快照（由 WebView 内运行时通过 Reader 通道上报）
class LvdouTtsState {
  /// idle | loading | synthesizing | playing | paused | error
  final String status;
  final int index;
  final int total;
  final String preview;
  final String? error;

  const LvdouTtsState({
    this.status = 'idle',
    this.index = -1,
    this.total = 0,
    this.preview = '',
    this.error,
  });

  bool get isActive =>
      status == 'loading' ||
      status == 'synthesizing' ||
      status == 'playing' ||
      status == 'paused';

  bool get isPlaying => status == 'playing';
  bool get isPaused => status == 'paused';
  bool get isBusy => status == 'loading' || status == 'synthesizing';

  factory LvdouTtsState.fromMap(Map<dynamic, dynamic> m) {
    return LvdouTtsState(
      status: (m['s'] ?? 'idle').toString(),
      index: (m['i'] as num?)?.toInt() ?? -1,
      total: (m['n'] as num?)?.toInt() ?? 0,
      preview: (m['p'] ?? '').toString(),
      error: m['e']?.toString(),
    );
  }
}

/// 生成注入阅读页 WebView 的绿豆 TTS + 芝麻 G2P 离线引擎脚本
String buildLvdouTtsRuntimeJs() {
  return r'''
(function(){
  if (window.__lvdou) return;

  var SR = 24000, HOP = 256, FPS = SR / HOP;
  var GAP = Math.round(SR * 0.16);
  var INI_MIN = 8, INI_MAX = 28, FIN_MIN = 29, ER_ID = 35;
  var LO = Math.log(55 / 220), HI = Math.log(1000 / 220), SEMI = Math.LN2 / 12;

  var VOICES = {
    lvdou: { pitch: 0, range: 1, tract: 1, speed: 1, cord: 1, air: 1, shake: 0, crowd: 1 },
    robot: { pitch: 0, range: 0, tract: 1, speed: 1, cord: 1, air: 1, shake: 0, crowd: 1 },
    child: { pitch: 6.5, range: 1, tract: 1.2, speed: 1, cord: 1, air: 1, shake: 0, crowd: 1 },
    uncle: { pitch: -10, range: 1, tract: 0.84, speed: 1, cord: 1, air: 1, shake: 0, crowd: 1 },
    elf:   { pitch: 12, range: 1, tract: 1.38, speed: 1.2, cord: 1, air: 1, shake: 0, crowd: 1 },
    drama: { pitch: 1, range: 2, tract: 1, speed: 0.95, cord: 1, air: 1, shake: 0, crowd: 1 },
    cold:  { pitch: 2, range: 1, tract: 1, speed: 0.9, cord: 1, air: 1.6, shake: 1.6, crowd: 1 },
    crowd: { pitch: 0, range: 1, tract: 1, speed: 1, cord: 1, air: 1, shake: 0, crowd: 12 }
  };

  function clamp(x, a, b) {
    if (a === undefined) a = 0;
    if (b === undefined) b = 1;
    return Math.min(b, Math.max(a, x));
  }
  function tick() { return new Promise(function(r){ setTimeout(r, 0); }); }
  function postState(s, i, n, p, e) {
    try {
      if (window.Reader && Reader.postMessage) {
        Reader.postMessage(JSON.stringify({
          t: 'tts',
          s: s,
          i: i === undefined ? -1 : i,
          n: n === undefined ? 0 : n,
          p: p || '',
          e: e || ''
        }));
      }
    } catch (_) {}
  }

  var baseUrl = '';
  var enc = new TextEncoder(), dec = new TextDecoder();
  var engines = {};
  var ctx = null;
  var activeSource = null;
  var activeEl = null;
  var blocks = [];
  var curIdx = 0;
  var runId = 0;
  var status = 'idle';
  var cfg = { voice: 'lvdou', speed: 1.0, pitchOffset: 0.0, lexicon: [], lexVer: 0, nativeAudio: false };
  var uttSeq = 0;
  var activeNativeId = 0;
  var activeNativeRun = 0;
  var prefetch = { key: '', promise: null };

  function ensureAudioCtx() {
    if (!ctx) {
      var AC = window.AudioContext || window.webkitAudioContext;
      if (!AC) throw new Error('当前 WebView 不支持 Web Audio API');
      ctx = new AC();
    }
    if (ctx.state === 'suspended') {
      ctx.resume().catch(function(){});
    }
    return ctx;
  }

  function loadEngine(name, wasmFile, modelFile, loaderFn) {
    if (engines[name]) return engines[name];
    var p = Promise.all([
      fetch(baseUrl + '/' + wasmFile).then(function(r){
        if (!r.ok) throw new Error('加载 ' + wasmFile + ' 失败: HTTP ' + r.status);
        return r.arrayBuffer();
      }),
      fetch(baseUrl + '/' + modelFile).then(function(r){
        if (!r.ok) throw new Error('加载 ' + modelFile + ' 失败: HTTP ' + r.status);
        return r.arrayBuffer();
      })
    ]).then(function(pair){
      return WebAssembly.instantiate(new Uint8Array(pair[0]), {}).then(function(res){
        var ex = res.instance.exports;
        var bytes = new Uint8Array(pair[1]);
        ex.wasm_reset_all();
        var ptr = ex.wasm_alloc(bytes.length);
        new Uint8Array(ex.memory.buffer, ptr, bytes.length).set(bytes);
        if (!ex[loaderFn](ptr, bytes.length)) {
          throw new Error('模型初始化失败: ' + modelFile);
        }
        return ex;
      });
    });
    p.catch(function(){ delete engines[name]; });
    engines[name] = p;
    return p;
  }

  function ensureModels() {
    return Promise.all([
      loadEngine('tts', 'lvdou.wasm', 'lvdou.lvd', 'tts_load'),
      loadEngine('g2p', 'g2p.wasm', 'g2p.zg2u', 'g2p_load')
    ]);
  }

  function passText(ex, text) {
    ex.wasm_reset();
    var u8 = enc.encode(text);
    var ptr = ex.wasm_alloc(u8.length + 1);
    var mem = new Uint8Array(ex.memory.buffer);
    mem.set(u8, ptr);
    mem[ptr + u8.length] = 0;
    return ptr;
  }

  function escapeRegExp(s) {
    return String(s).replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
  }

  function applyLexiconReplace(text) {
    var list = cfg.lexicon || [];
    for (var i = 0; i < list.length; i++) {
      var item = list[i];
      if (!item || item.m !== 'replace' || !item.s) continue;
      var s = item.s, t = item.t || '';
      var isAsciiWord = /^[A-Za-z0-9_]+$/.test(s);
      var hasLatin = /[A-Za-z]/.test(s);
      var re = new RegExp(isAsciiWord ? '\\b' + escapeRegExp(s) + '\\b' : escapeRegExp(s), hasLatin ? 'gi' : 'g');
      text = text.replace(re, function(){ return t; });
    }
    return text;
  }

  function convertSegmentWithPinyinLexicon(ex, seg, pyList) {
    if (!seg) return '';
    for (var i = 0; i < pyList.length; i++) {
      var item = pyList[i];
      if (!item || !item.s) continue;
      var idx = seg.indexOf(item.s);
      if (idx >= 0) {
        var left = convertSegmentWithPinyinLexicon(ex, seg.slice(0, idx), pyList);
        var right = convertSegmentWithPinyinLexicon(ex, seg.slice(idx + item.s.length), pyList);
        return [left, item.t, right].filter(Boolean).join(' ').trim();
      }
    }
    var trimmed = seg.trim();
    if (!trimmed) return '';
    var len = ex.g2p_convert(passText(ex, trimmed));
    if (len <= 0) return '';
    return dec.decode(new Uint8Array(ex.memory.buffer, ex.g2p_out_ptr(), len)).trim();
  }

  function preprocessScpText(raw) {
    if (!raw) return '';
    var text = String(raw)
      .replace(/\u2588+/g, ' 涂黑 ')
      .replace(/\[数据删除\]/g, ' 数据删除 ')
      .replace(/\[已编辑\]/g, ' 已编辑 ')
      .replace(/\[已删节\]/g, ' 已删节 ')
      .replace(/\[\s*访问\s*\]/g, '')
      .replace(/[\r\t]+/g, ' ')
      .replace(/\s{2,}/g, ' ');
    text = applyLexiconReplace(text);
    return text
      .replace(/([A-Za-z0-9])-([A-Za-z0-9])/g, '$1 $2')
      .replace(/\s{2,}/g, ' ')
      .trim();
  }

  function splitSentences(text) {
    var m = text.match(/[^\n。！？!?；;]+[。！？!?；;]*/g) || (text.trim() ? [text.trim()] : []);
    var out = [];
    for (var i = 0; i < m.length; i++) {
      var s = m[i].trim();
      if (!s) continue;
      if (s.length <= 80) {
        out.push(s);
      } else {
        var subs = s.match(/[^，,、]+[，,、]*/g) || [s];
        var buf = '';
        for (var j = 0; j < subs.length; j++) {
          if (buf.length + subs[j].length > 80 && buf) {
            out.push(buf.trim());
            buf = subs[j];
          } else {
            buf += subs[j];
          }
        }
        if (buf.trim()) out.push(buf.trim());
      }
    }
    return out;
  }

  function toReading(ex, text) {
    var parts = splitSentences(text);
    var pyList = (cfg.lexicon || []).filter(function(it){ return it && it.m === 'pinyin' && it.s && it.t; });
    var out = [];
    for (var i = 0; i < parts.length; i++) {
      var s = parts[i].trim();
      if (!s) continue;
      var py = pyList.length
        ? convertSegmentWithPinyinLexicon(ex, s, pyList)
        : (function(){
            var len = ex.g2p_convert(passText(ex, s));
            return len > 0 ? dec.decode(new Uint8Array(ex.memory.buffer, ex.g2p_out_ptr(), len)).trim() : '';
          })();
      if (/[a-z]/i.test(py)) out.push(py);
    }
    return out.join('\n');
  }

  function mixdown(h, n, cord, air) {
    var y = new Float32Array(h.length);
    var quiet = 0.6 + 0.4 * Math.min(1, cord);
    var max = 0, lv = [];
    for (var i = 0; i < y.length; i++) y[i] = h[i] * cord + n[i] * air;
    for (var j = 0; j + HOP <= y.length; j += HOP) {
      var sum = 0;
      for (var k = j; k < j + HOP; k++) sum += y[k] * y[k];
      var avg = sum / HOP;
      lv.push(avg);
      if (avg > max) max = avg;
    }
    var thr = max * 0.01, onSum = 0, onCnt = 0;
    for (var t = 0; t < lv.length; t++) {
      if (lv[t] > thr) { onSum += lv[t]; onCnt++; }
    }
    var rms = Math.sqrt(onSum / Math.max(1, onCnt));
    var g = rms > 1e-5 ? 0.17 * quiet / rms : 0;
    for (var m = 0; m < y.length; m++) y[m] = Math.tanh(y[m] * g);
    return y;
  }

  function runOne(ex, py, v, extraPitch, tractMul, seed) {
    var speed = clamp(v.speed * cfg.speed, 0.45, 2.2);
    var L = ex.tts_plan(passText(ex, py), speed);
    if (!L) return null;
    var T = ex.tts_pitch();
    if (!T) return null;
    var lf0 = new Float32Array(ex.memory.buffer, ex.tts_ptr(3), T);
    var tract = new Float32Array(ex.memory.buffer, ex.tts_ptr(5), T);
    var mean = 0;
    for (var t = 0; t < T; t++) mean += lf0[t] / T;
    var pitchTotal = (v.pitch || 0) + (cfg.pitchOffset || 0) + (extraPitch || 0);
    for (var u = 0; u < T; u++) {
      var wob = (v.shake || 0) * (Math.sin(u / FPS * 2 * Math.PI * 8.5) + 0.4 * Math.sin(u / FPS * 2 * Math.PI * 13.1));
      lf0[u] = clamp(mean + (lf0[u] - mean) * v.range + (pitchTotal + wob) * SEMI, LO, HI);
      tract[u] = v.tract * (tractMul || 1);
    }
    var n = ex.tts_render(seed || 1);
    if (!n) return null;
    var h = new Float32Array(ex.memory.buffer, ex.tts_ptr(7), n).slice();
    var noise = new Float32Array(ex.memory.buffer, ex.tts_ptr(8), n).slice();
    return mixdown(h, noise, v.cord, v.air);
  }

  function hash(i) {
    var x = Math.sin(i * 127.1 + 11.7) * 43758.5453;
    return x - Math.floor(x);
  }

  async function synthSentence(ex, py, v, alive) {
    var first = runOne(ex, py, v, 0, 1, 1);
    if (!first) return null;
    var N = Math.round(v.crowd || 1);
    if (N < 2) return first;
    var out = new Float32Array(first.length + Math.round(SR * 0.25));
    for (var i = 0; i < first.length; i++) out[i] += first[i];
    for (var k = 1; k < N; k++) {
      await tick();
      if (!alive()) return null;
      var up = hash(k) * 2 - 1;
      var subV = Object.assign({}, v, { speed: v.speed * (1 + (hash(k + 40) - 0.5) * 0.04) });
      var r = runOne(ex, py, subV, up * 7, Math.pow(1.2, up), k * 7919 + 1);
      if (!r) continue;
      var at = Math.floor(hash(k + 80) * 0.07 * SR);
      for (var j = 0; j < r.length && at + j < out.length; j++) out[at + j] += r[j] * 0.75;
    }
    var g = 1.5 / Math.sqrt(N);
    for (var m = 0; m < out.length; m++) out[m] = Math.tanh(out[m] * g);
    return out;
  }

  async function synthBlock(text, alive) {
    var pair = await ensureModels();
    var ttsEx = pair[0], g2pEx = pair[1];
    var clean = preprocessScpText(text);
    if (!clean) return null;
    var reading = toReading(g2pEx, clean);
    if (!reading) return null;
    var v = VOICES[cfg.voice] || VOICES.lvdou;
    var lines = reading.split('\n');
    var parts = [];
    var totalLen = 0;
    var lastYield = performance.now();
    for (var i = 0; i < lines.length; i++) {
      var line = lines[i].trim();
      if (!line) continue;
      var pcm = await synthSentence(ttsEx, line, v, alive);
      if (!alive()) return null;
      if (pcm && pcm.length > 0) {
        parts.push({ at: totalLen, pcm: pcm });
        totalLen += pcm.length + GAP;
      }
      if (performance.now() - lastYield > 35) {
        await tick();
        if (!alive()) return null;
        lastYield = performance.now();
      }
    }
    if (!parts.length) return null;
    var merged = new Float32Array(Math.max(1, totalLen - GAP));
    for (var p = 0; p < parts.length; p++) merged.set(parts[p].pcm, parts[p].at);
    return merged;
  }

  function collectBlocks() {
    var out = [];
    var nodes = document.querySelectorAll('h1, h2, h3, h4, p, blockquote, li');
    for (var i = 0; i < nodes.length; i++) {
      var el = nodes[i];
      if (el.closest('#toc, #u-credit-view, #u-credit-otherwise, .page-rate-widget-box, .page-tags, .footer-wikiwalk-nav, ._credit-close, #_fnpop, #_lightbox, .creditRate, .rate-box-with-credit-button, script, style')) continue;
      if (el.tagName === 'BLOCKQUOTE' && el.querySelector('p')) continue;
      if (el.tagName === 'LI' && el.querySelector('p')) continue;
      if (el.closest('li') && el.tagName === 'P' && el.parentElement.querySelectorAll('p').length === 0) continue;
      if (el.getClientRects().length === 0) continue;
      var txt = (el.innerText || el.textContent || '').replace(/\s+/g, ' ').trim();
      if (!txt || txt.length < 2) continue;
      if (!/[\u3400-\u9fffA-Za-z0-9]/.test(txt)) continue;
      out.push({ el: el, text: txt });
    }
    return out;
  }

  function clearHighlight() {
    if (activeEl) {
      activeEl.classList.remove('_tts-active');
      activeEl = null;
    }
  }

  function setHighlight(el) {
    clearHighlight();
    if (!el) return;
    activeEl = el;
    el.classList.add('_tts-active');
    try {
      el.scrollIntoView({ behavior: 'smooth', block: 'center' });
    } catch (_) {}
  }

  function stopSource() {
    activeNativeId = 0;
    activeNativeRun = 0;
    if (activeSource) {
      try {
        activeSource.onended = null;
        activeSource.stop();
        activeSource.disconnect();
      } catch (_) {}
      activeSource = null;
    }
  }

  function float32ToPcm16Base64(pcm) {
    var len = pcm.length;
    var bytes = new Uint8Array(len * 2);
    for (var i = 0; i < len; i++) {
      var s = Math.max(-1, Math.min(1, pcm[i]));
      var v = s < 0 ? Math.round(s * 32768) : Math.round(s * 32767);
      bytes[i * 2] = v & 0xff;
      bytes[i * 2 + 1] = (v >> 8) & 0xff;
    }
    var chunks = [];
    var step = 0x8000;
    for (var o = 0; o < bytes.length; o += step) {
      chunks.push(String.fromCharCode.apply(null, bytes.subarray(o, Math.min(o + step, bytes.length))));
    }
    return btoa(chunks.join(''));
  }

  function cacheKey(idx) {
    return idx + '|' + cfg.voice + '|' + cfg.speed.toFixed(2) + '|' + cfg.pitchOffset.toFixed(1) + '|' + cfg.lexVer;
  }

  function previewOf(text) {
    return text.length > 64 ? text.substring(0, 64) + '…' : text;
  }

  function schedulePrefetch(nextIdx, myRun) {
    if (nextIdx < 0 || nextIdx >= blocks.length) return;
    var key = cacheKey(nextIdx);
    if (prefetch.key === key && prefetch.promise) return;
    prefetch.key = key;
    prefetch.promise = synthBlock(blocks[nextIdx].text, function(){ return myRun === runId; })
      .catch(function(){ return null; });
  }

  async function playFrom(idx) {
    var myRun = ++runId;
    stopSource();
    if (!blocks.length) blocks = collectBlocks();
    if (!blocks.length) {
      status = 'error';
      postState('error', -1, 0, '', '当前页面没有可朗读的正文段落');
      return;
    }
    if (idx < 0) idx = 0;
    if (idx >= blocks.length) {
      clearHighlight();
      status = 'idle';
      curIdx = 0;
      postState('done', -1, blocks.length, '');
      return;
    }

    curIdx = idx;
    var block = blocks[curIdx];
    setHighlight(block.el);

    var ac = null;
    if (!cfg.nativeAudio) {
      try {
        ac = ensureAudioCtx();
      } catch (err) {
        status = 'error';
        postState('error', curIdx, blocks.length, previewOf(block.text), err.message);
        return;
      }
    }

    var needLoad = !engines.tts || !engines.g2p;
    status = needLoad ? 'loading' : 'synthesizing';
    postState(status, curIdx, blocks.length, previewOf(block.text));

    try {
      var pcm = null;
      var key = cacheKey(curIdx);
      if (prefetch.key === key && prefetch.promise) {
        pcm = await prefetch.promise;
        prefetch = { key: '', promise: null };
      } else {
        prefetch = { key: '', promise: null };
        pcm = await synthBlock(block.text, function(){ return myRun === runId; });
      }
      if (myRun !== runId) return;

      if (!pcm || !pcm.length) {
        // 跳过无法合成的纯符号段落
        playFrom(curIdx + 1);
        return;
      }

      if (cfg.nativeAudio && window.Reader && Reader.postMessage) {
        var uid = ++uttSeq;
        activeNativeId = uid;
        activeNativeRun = myRun;
        status = 'playing';
        postState('playing', curIdx, blocks.length, previewOf(block.text));
        Reader.postMessage(JSON.stringify({
          t: 'tts_pcm',
          id: uid,
          sr: SR,
          p: previewOf(block.text),
          b64: float32ToPcm16Base64(pcm)
        }));
        schedulePrefetch(curIdx + 1, myRun);
        return;
      }

      if (!ac) ac = ensureAudioCtx();
      var buf = ac.createBuffer(1, pcm.length, SR);
      buf.getChannelData(0).set(pcm);
      var src = ac.createBufferSource();
      src.buffer = buf;
      src.connect(ac.destination);
      activeSource = src;
      status = 'playing';
      postState('playing', curIdx, blocks.length, previewOf(block.text));

      src.onended = function(){
        if (myRun !== runId) return;
        activeSource = null;
        playFrom(curIdx + 1);
      };
      if (ac.state === 'suspended') {
        await ac.resume().catch(function(){});
      }
      src.start(0);
      schedulePrefetch(curIdx + 1, myRun);
    } catch (err) {
      if (myRun !== runId) return;
      status = 'error';
      postState('error', curIdx, blocks.length, previewOf(block.text), (err && err.message) || String(err));
    }
  }

  window.__lvdou = {
    configure: function(url, options) {
      if (url) baseUrl = url.replace(/\/+$/, '');
      if (options) {
        if (options.voice) cfg.voice = options.voice;
        if (typeof options.speed === 'number') cfg.speed = options.speed;
        if (typeof options.pitchOffset === 'number') cfg.pitchOffset = options.pitchOffset;
        if (typeof options.nativeAudio === 'boolean') {
          cfg.nativeAudio = options.nativeAudio;
        }
        if (Array.isArray(options.lexicon)) {
          cfg.lexicon = options.lexicon;
          cfg.lexVer++;
        }
      }
      prefetch = { key: '', promise: null };
    },
    onNativeComplete: function(id) {
      if (!activeNativeId || id !== activeNativeId || activeNativeRun !== runId) return;
      activeNativeId = 0;
      playFrom(curIdx + 1);
    },
    startFromText: function(url, options, snippet) {
      this.configure(url, options);
      blocks = collectBlocks();
      var needle = (snippet || '').replace(/\s+/g, ' ').trim();
      var startIdx = 0;
      if (needle) {
        var shortNeedle = needle.length > 24 ? needle.substring(0, 24) : needle;
        for (var i = 0; i < blocks.length; i++) {
          if (blocks[i].text.indexOf(shortNeedle) >= 0) {
            startIdx = i;
            break;
          }
        }
      }
      playFrom(startIdx);
    },
    start: function(url, options) {
      this.configure(url, options);
      blocks = collectBlocks();
      var startIdx = 0;
      // 优先从当前视口附近开始朗读
      var topEdge = Math.max(0, window.innerHeight * 0.12);
      for (var i = 0; i < blocks.length; i++) {
        var r = blocks[i].el.getBoundingClientRect();
        if (r.bottom >= topEdge) { startIdx = i; break; }
      }
      playFrom(startIdx);
    },
    pause: function() {
      if (status !== 'playing') return;
      if (ctx && ctx.state === 'running') {
        ctx.suspend().catch(function(){});
      }
      status = 'paused';
      postState('paused', curIdx, blocks.length, blocks[curIdx] ? previewOf(blocks[curIdx].text) : '');
    },
    resume: function() {
      if (status !== 'paused') return;
      if (ctx && ctx.state === 'suspended') {
        ctx.resume().catch(function(){});
      }
      status = 'playing';
      postState('playing', curIdx, blocks.length, blocks[curIdx] ? previewOf(blocks[curIdx].text) : '');
    },
    stop: function() {
      runId++;
      prefetch = { key: '', promise: null };
      stopSource();
      clearHighlight();
      if (ctx && ctx.state === 'suspended') {
        ctx.resume().catch(function(){});
      }
      status = 'idle';
      postState('idle', -1, blocks.length, '');
    },
    prev: function() {
      if (!blocks.length) blocks = collectBlocks();
      playFrom(Math.max(0, curIdx - 1));
    },
    next: function() {
      if (!blocks.length) blocks = collectBlocks();
      playFrom(Math.min(blocks.length - 1, curIdx + 1));
    },
    updateConfig: function(options) {
      this.configure(null, options);
      if (status === 'playing' || status === 'paused' || status === 'synthesizing') {
        playFrom(curIdx);
      }
    }
  };
})();
''';
}
