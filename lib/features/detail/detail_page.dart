import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../core/constants.dart';
import '../../core/ai/ai_models.dart';
import '../../core/ai/article_text.dart';
import '../../core/models/favorite_model.dart';
import '../ai/ai_chat_page.dart';
import '../../core/backend/backend_service.dart';
import '../../core/backend/backend_types.dart';
import '../../core/services/database_helper.dart';
import '../../core/services/local_font_server.dart';
import '../../core/services/local_tts_server.dart';
import '../../core/services/lvdou_tts_engine.dart';
import '../../core/services/tts_lexicon_store.dart';
import '../../core/services/preference_service.dart';
import '../../core/services/wikidot_client.dart';
import '../../core/utils/chinese_converter.dart';
import '../../core/utils/route_observer.dart';
import '../../core/utils/system_flags.dart';
import '../search/search_page.dart';
import '../user/favorite_list_page.dart';
import 'reading_settings.dart';
import 'selection_menu.dart';
import 'toc_sheet.dart';
import 'tts_lexicon_page.dart';
import '../../core/models/reading_highlight.dart';
import '../../core/models/scp_item_model.dart';
import '../../core/services/native_reader_bridge.dart';
import '../user/reading_lists_page.dart';
import 'footnote_popup.dart';
import '../../core/services/epub_export_service.dart';
import '../../core/services/image_cache_service.dart';
import '../../core/services/tts_queue_store.dart';
import 'discussion_sheet.dart';

import 'highlight_sheets.dart';
import 'image_lightbox_page.dart';
import 'quote_card_sheet.dart';
import 'reader_enhancements_js.dart';
import 'tts_sheet.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as lg;
import '../../core/theme/app_theme.dart';
import '../../core/theme/hig_layout.dart';
import '../../core/theme/liquid_glass.dart';

/// 详情页 — WebView 渲染 + 完整阅读功能
class DetailPage extends StatefulWidget {
  final String link;
  final String title;
  final int? scpType;
  final int? index;
  final bool autoStartTts;

  const DetailPage({
    super.key,
    required this.link,
    required this.title,
    this.scpType,
    this.index,
    this.autoStartTts = false,
  });

  @override
  State<DetailPage> createState() => _DetailPageState();
}

class _DetailPageState extends State<DetailPage> with WidgetsBindingObserver, RouteAware {
  final _backend = BackendService.instance;
  WebViewController? _webController;
  String? _detailHtml;
  bool _loading = true;
  bool _isLiked = false;
  bool _isRead = false;
  bool _isInLater = false;
  bool _laterChecked = false;
  bool _autoScrolling = false; // 自动滚动状态（实际滚动由 WebView 内 rAF 驱动）
  Timer? _positionTimer;
  bool _positionRestored = false;
  double? _pendingScrollY; // 页面加载完成后要恢复的滚动位置
  int _readingPct = -1; // 阅读进度百分比（Reader 通道上报，-1=未上报/页面不可滚动）
  List<TocItem> _toc = []; // 文档目录（h1-h3），由页面 JS 上报
  final ValueNotifier<int> _tocActive = ValueNotifier<int>(-1);
  final ValueNotifier<LvdouTtsState> _ttsState =
      ValueNotifier<LvdouTtsState>(const LvdouTtsState());
  final ValueNotifier<String?> _ttsSleepLabel = ValueNotifier<String?>(null);
  int _ttsSleepMinutes = 0; // 0=关, -1=播完本篇, >0=分钟数
  DateTime? _ttsSleepEndAt;
  Timer? _ttsSleepTicker;
  bool _findOpen = false;
  final TextEditingController _findCtrl = TextEditingController();
  int _findCurrent = 0;
  int _findTotal = 0;
  bool _allExpanded = false;
  bool _revealHidden = false;
  List<int> _offsets = [];
  int _currentOffset = 0;
  String _baseOffsetPath = '';
  String? _discussionThreadUrl;
  bool _autoTtsTriggered = false;
  List<ReadingHighlight> _highlights = [];
  ScpItemModel? _prevScp;
  ScpItemModel? _nextScp;
  int _wordCount = 0;
  Timer? _statTimer;
  bool _appResumed = true;
  bool _statArticleCounted = false;
  bool _tocSidebarOpen = false; // 当前章节索引
  static const MethodChannel _selectionGate =
      MethodChannel('scp_app/selection_gate'); // 原生层吞掉系统选择菜单
  SelectionReport? get _sel => _selection.value; // 当前 WebView 选区(null=无菜单)
  final ValueNotifier<SelectionReport?> _selection =
      ValueNotifier(null); // 用 notifier 而非 setState:滚动跟随时不整页重建
  final ValueNotifier<FootnoteReport?> _footnote = ValueNotifier(null);
  bool _routeSubscribed = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _setSelectionGate(true);
    _bindNativeTts();
    _startReadingStatTimer();
    ImageCacheService.instance.ensureStarted();
    _syncVolumeKeyPaging();
    NativeReaderBridge.updateHomeWidgetLastRead(
      title: widget.title.isNotEmpty ? widget.title : widget.link,
      link: widget.link,
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _loadData();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _appResumed = state == AppLifecycleState.resumed;
  }

  void _bindNativeTts() {
    if (!NativeReaderBridge.supportsNativeTtsAudio) return;
    NativeReaderBridge.bindTtsCallbacks(
      onControl: (action) {
        if (!mounted) return;
        switch (action) {
          case 'prev':
            _ttsPrev();
            break;
          case 'toggle':
            _ttsTogglePlay();
            break;
          case 'next':
            _ttsNext();
            break;
          case 'stop':
            _ttsStop();
            break;
        }
      },
      onComplete: (id) {
        if (!mounted) return;
        try {
          _webController?.runJavaScript(
            'window.__lvdou && window.__lvdou.onNativeComplete($id)',
          );
        } catch (_) {}
      },
    );
  }

  void _startReadingStatTimer() {
    _statTimer?.cancel();
    _statTimer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (!mounted || !_appResumed || _loading) return;
      final addArt = _statArticleCounted ? 0 : 1;
      _statArticleCounted = true;
      DatabaseHelper.recordReadingTime(addSeconds: 15, addArticles: addArt);
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_routeSubscribed) {
      final route = ModalRoute.of(context);
      if (route is PageRoute) {
        RouteObservers.observer.subscribe(this, route);
        _routeSubscribed = true;
      }
    }
  }

  // 框选菜单拦截只在本页可见时开启;上层路由(AI 对话页的输入框等)期间必须关闭
  @override
  void didPush() => _setSelectionGate(true);

  @override
  void didPopNext() => _setSelectionGate(true);

  @override
  void didPushNext() => _setSelectionGate(false);

  @override
  void didPop() => _setSelectionGate(false);

  void _setSelectionGate(bool on) {
    _selectionGate.invokeMethod('setSuppress', {'value': on}).catchError((_) {});
    if (!on && mounted) _selection.value = null;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (_routeSubscribed) RouteObservers.observer.unsubscribe(this);
    _setSelectionGate(false);
    _stopAutoScroll();
    _stopPositionTimer(saveFinal: true);
    _statTimer?.cancel();
    _ttsSleepTicker?.cancel();
    NativeReaderBridge.unbindTtsCallbacks();
    NativeReaderBridge.setVolumeKeyPaging(enabled: false);
    _ttsStop(silent: true);
    _ttsState.dispose();
    _ttsSleepLabel.dispose();
    _findCtrl.dispose();
    _tocActive.dispose();
    _selection.dispose();
    _footnote.dispose();
    // 离开阅读页时清除常亮窗口标志
    SystemFlags.setKeepScreenOn(false);
    if (PreferenceService.getFullScreen()) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
    super.dispose();
  }

  String get _cleanLink => widget.link.replaceFirst(RegExp(r'^/+'), '');

  /// 检测文本是否已经是繁体中文
  bool _isTraditionalText(String text) {
    // 检查一些常见的繁体独有字
    final tradChars = ['爲','們','個','動','對','從','體','來','說','書',
        '時','間','門','開','關','學','習','見','長','風','飛',
        '馬','魚','鳥','龍','點','話','語','認','讀','寫','畫',
        '聲','質','數','據','記','錄','級','經','過','進','還',
        '這','麼','嗎','讓','給','處','後','戰','爭','勝','敗',
        '節','驗','報','資','輸','轉','導','軟','權','專','價',
        '幣','廠','醫','藥','樂','歡','愛','驚','張','緊','險',
        '護','幫','請','師','兒','親','訪','談','論','議','決',
        '義','願','離','圖','電','視','標','單','雙','舊','當',
        '極','類','種','樣','態','戲','詞','詩','優','壞','壓',
        '強','熱','凍','燒','頭','飯','湯','鮮','膽','腸','腦',
        '膚','發','復','鬥','曆','鍾','裏','匯','萬','葉','蘇',
        '傘','臺','鬆','穀','範','鬱'];
    int count = 0;
    for (final ch in tradChars) {
      if (text.contains(ch)) count++;
      if (count >= 3) return true; // 出现3个以上繁体字即判定为繁体
    }
    return false;
  }

  /// HTML安全的简繁转换 — 只转换标签外文本，不破坏HTML结构
  /// [toTraditional]: true=简→繁, false=繁→简
  String _htmlSafeConvert(String html, {required bool toTraditional}) {
    final converter = toTraditional
        ? ChineseConverter.toTraditional
        : ChineseConverter.toSimplified;
    final buf = StringBuffer();
    int i = 0;
    while (i < html.length) {
      if (html[i] == '<') {
        // 标签内容不动
        int j = html.indexOf('>', i);
        if (j == -1) { buf.write(html.substring(i)); break; }
        buf.write(html.substring(i, j + 1));
        i = j + 1;
      } else {
        // 文本内容转换
        int j = html.indexOf('<', i);
        if (j == -1) j = html.length;
        buf.write(converter(html.substring(i, j)));
        i = j;
      }
    }
    return buf.toString();
  }

  // ═══ 加载 ═══

  Future<void> _loadData() async {
    try {
      final page = await _backend.getPage(_cleanLink);
      if (page.content.isNotEmpty && mounted) {
        _detailHtml = page.content;
        _positionRestored = false;
        await _initWebView();
        _restorePosition();
        setState(() => _loading = false);
      } else if (mounted) {
        setState(() => _loading = false);
      }
    } catch (e) {
      if (mounted) setState(() => _loading = false);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e is OfflinePageNotAvailableException
              ? '该页面不在离线数据库中'
              : '加载失败: $e')),
        );
      }
    }
    _isLiked = await DatabaseHelper.isLiked(_cleanLink);
    _isRead = await DatabaseHelper.hasRead(_cleanLink);
    // 仅记录到历史，不自动标记已读
    if (_detailHtml != null && _detailHtml!.isNotEmpty && mounted) {
      await DatabaseHelper.addRecord(_cleanLink, widget.title, SCPConstants.historyType);
    }
    _checkLaterStatus();
    if (mounted) setState(() {});
  }

  Future<void> _initWebView() async {
    _readingPct = 0;
    _toc = [];
    _tocActive.value = -1;
    _ttsState.value = const LvdouTtsState();
    final ctrl = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..addJavaScriptChannel('Reader', onMessageReceived: _onReaderMessage)
      ..addJavaScriptChannel('Selection', onMessageReceived: _onSelectionMessage);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    if (ctrl.platform is AndroidWebViewController) {
      final androidCtrl = ctrl.platform as AndroidWebViewController;
      await androidCtrl.setMediaPlaybackRequiresUserGesture(false);
      await androidCtrl.setMixedContentMode(MixedContentMode.alwaysAllow);
    }
    if (!mounted) return;
    final ts = double.tryParse(PreferenceService.getDetailTextSize().replaceAll('px', '')) ?? 16;
    final showImg = PreferenceService.getShowImages();
    final autoSpeed = PreferenceService.getAutoScrollSpeed();

    String content = _detailHtml!;

    // 移除 Wikidot 的原生 onclick 处理（WebView 中用不到）
    content = content.replaceAll(
        RegExp(r'onclick="WIKIDOT\.[^"]*"'),
        '');

    // 简繁切换：仅转换标签外文本，避免破坏HTML
    await ChineseConverter.ensureLoaded();
    final hanzType = PreferenceService.getHanzType();
    if (hanzType == 1) {
      // 用户选择繁体 → 简→繁转换（若已是繁体则是空操作）
      content = _htmlSafeConvert(content, toTraditional: true);
    } else {
      // 用户选择简体，但文档本身是繁体 → 繁→简转换
      if (_isTraditionalText(content)) {
        content = _htmlSafeConvert(content, toTraditional: false);
      }
    }

    String imgCss = showImg ? '' : 'img, video, iframe, canvas { display: none !important; }';
    // 图片宽度: 0=全宽 1=适中 2=紧凑（此前设置只存储未接入 CSS，导致无效）
    final iw = PreferenceService.getImageWidth().clamp(0, 2);
    final imgMaxPct = const [100, 72, 50][iw];
    final scpImgMax = const [300, 220, 160][iw];
    final imgCenterCss = iw == 0 ? '' : 'img{display:block;margin-left:auto;margin-right:auto;}';
    // 字体选择
    String fontFamilyCss;
    String customFontFaces = '';
    final ff = PreferenceService.getFontFamily();
    final customNames = PreferenceService.customFontNameList;
    final customPaths = PreferenceService.customFontPathList;
    if (ff == 0) {
      fontFamilyCss = '-apple-system,"Noto Sans SC","PingFang SC",sans-serif';
    } else if (ff >= 1 && (ff - 1) < customNames.length && (ff - 1) < customPaths.length) {
      final fontName = customNames[ff - 1];
      final fontPath = customPaths[ff - 1];
      final safeFontName =
          fontName.replaceAll('\\', '\\\\').replaceAll('"', '\\"');
      fontFamilyCss = '"$safeFontName",-apple-system,"Noto Sans SC","PingFang SC",sans-serif';
      try {
        final ext = fontPath.toLowerCase().endsWith('.otf') ? 'opentype' : 'truetype';
        final fontUrl = await LocalFontServer.instance.registerFont(fontPath);
        if (fontUrl != null) {
          customFontFaces =
              '<style>@font-face{font-family:"$safeFontName";src:url("$fontUrl") format("$ext");font-display:swap;}</style>';
        } else {
          // 回退：仅对小于 1MB 的轻量字体使用 Base64 内联，防止超出 WebView 负载限制导致白屏
          final file = File(fontPath);
          if (await file.exists() && await file.length() < 1024 * 1024) {
            final bytes = await file.readAsBytes();
            final b64 = base64Encode(bytes);
            customFontFaces =
                '<style>@font-face{font-family:"$safeFontName";src:url(data:font/$ext;base64,$b64) format("$ext");font-display:swap;}</style>';
          }
        }
      } catch (_) {}
    } else {
      fontFamilyCss = '-apple-system,"Noto Sans SC","PingFang SC",sans-serif';
    }
    // 字重映射 + 仿粗兜底：Android WebView 的系统 CJK 字体常忽略 font-weight
    // （尤其老设备只提供单一字重），用 -webkit-text-stroke 模拟加粗保证可见效果。
    final fwIndex = PreferenceService.getFontWeight().clamp(0, 3);
    final fw = [400, 500, 600, 700][fwIndex];
    final fwStroke = fw > 400 ? '${(0.02 + (fw - 500) / 100 * 0.015).toStringAsFixed(3)}em' : '0';

    final int rt = PreferenceService.getReadingTheme();
    // 颜色方案: 0=auto 1=light 2=sepia 3=dark 4=pure_dark
    // WebView 内容与 Flutter 外壳（Scaffold/AppBar/底栏/进度浮窗）共用一套调色板，
    // 保证 sepia/纯黑等阅读主题下页面四周不留系统主题的色差
    final pal = _ReadingPalette.of(rt, isDark ? Brightness.dark : Brightness.light);
    final bgColor = pal.bgHex;
    final textColor = pal.textHex;
    final linkColor = pal.linkHex;
    final blockBg = pal.blockBgHex;
    final blockBorder = pal.blockBorderHex;
    final secColor = pal.secHex;
    final headingColor = pal.headingHex;
    final inlineCodeBg = pal.codeBgHex;
    final colorSchemeMeta = pal.isDarkTheme ? '<meta name="color-scheme" content="dark">' : '';
    try {
      await ctrl.setBackgroundColor(pal.bgColor); // 加载期间避免白闪
    } catch (_) {}
    // 深色反转补丁：只要"实际生效"的阅读主题是深色就注入（此前只看系统 isDark，
    // 系统浅色 + 手动选深色主题时，作者内联的浅色卡片会变成浅色字压浅色背景）
    String darkFixJs = pal.isDarkTheme ? '''
(function(){
  function apply(){
    var nodes=[].slice.call(document.querySelectorAll('*'));
    // ── 第一遍（父先子后）：作者硬编码的浅色背景一律压成主题 blockBg ──
    // 判据只看"元素自己是否画了背景"（计算值，不区分 class / 内联 style 写法），
    // 因此对所有文档里的浅灰卡片、浅色表格、提示块通用
    nodes.forEach(function(el){
      var t=el.tagName;
      if(t==='HTML'||t==='BODY'||t==='SCRIPT'||t==='STYLE'||t==='META'||t==='LINK'||t==='IMG')return;
      // 阅读器自身的浮层（进度条/标尺/灯箱/脚注卡）用的是主题强调色，不能被压成 blockBg
      if(el.id&&el.id.indexOf('_')===0)return;
      var cs=getComputedStyle(el);
      var bg=cs.backgroundColor;
      if(!bg||bg==='rgba(0, 0, 0, 0)'||bg==='transparent')return;
      var m=bg.match(/(\\d+)[^\\d]+(\\d+)[^\\d]+(\\d+)/);
      if(!m)return;
      var R=+m[1],G=+m[2],B=+m[3];
      if(0.2126*R+0.7152*G+0.0722*B<128)return;
      el.style.setProperty('background-color','$blockBg','important');
      var bd=cs.borderTopColor;
      if(parseFloat(cs.borderTopWidth)>0&&bd&&bd!=='rgba(0, 0, 0, 0)'){
        el.style.setProperty('border-color','$blockBorder','important');
      }
    });
    // ── 第二遍（子先父后）：作者为浅底准备的深色文字 → 提亮 ──
    // 只处理"元素自己显式设过 color"的（getOwnPropertyDescriptor 可区分作者写的与继承的），
    // 普通正文继承 body 的浅色字，无需干预
    nodes.slice().reverse().forEach(function(el){
      var t=el.tagName;
      if(t==='HTML'||t==='BODY'||t==='SCRIPT'||t==='STYLE'||t==='A'||t==='IMG')return;
      if(el.closest('pre')||el.closest('code'))return;
      var d=Object.getOwnPropertyDescriptor(el.style,'color');
      if(!d||!d.value||!d.value.trim())return;
      var cl=getComputedStyle(el).color;
      var m=cl.match(/(\\d+)[^\\d]+(\\d+)[^\\d]+(\\d+)/);
      if(!m)return;
      var R=+m[1],G=+m[2],B=+m[3];
      var mx=Math.max(R,G,B),mn=Math.min(R,G,B);
      var sat=mx===0?0:(mx-mn)/mx;
      // 保留作者强调色（红/蓝等饱和色常被当语义用），只反转低饱和的灰黑字；
      // 阈值放宽到 160：作者写 #999 这类"弱化灰"是给浅底用的，压暗后会看不清
      if(0.2126*R+0.7152*G+0.0722*B<160&&sat<=0.30){
        el.style.setProperty('color','$textColor','important');
      }
    });
    // ── 链接：按"脚下背景"决定深浅（Wikidot 的 a 常带 !important 内联色）──
    [].slice.call(document.querySelectorAll('a')).forEach(function(a){
      if(a.closest('pre')||a.closest('code'))return;
      var e=a,bg=null;
      while(e&&e.nodeType===1){
        var c=getComputedStyle(e).backgroundColor;
        if(c&&c!=='rgba(0, 0, 0, 0)'&&c!=='transparent'){var mm=c.match(/(\\d+)[^\\d]+(\\d+)[^\\d]+(\\d+)/);if(mm){bg=mm;break;}}
        e=e.parentElement;
      }
      var light=bg?(0.2126*(+bg[1])+0.7152*(+bg[2])+0.0722*(+bg[3]))>=128:false;
      a.style.setProperty('color',light?'#1565c0':'$linkColor','important');
    });
  }
  function run(){ try{apply();}catch(e){} }
  if(document.readyState==='loading'){document.addEventListener('DOMContentLoaded',run);}else{run();}
  // 图片延迟加载会撑开布局，稍后再收敛一次
  setTimeout(run,400);
})();
''' : '';

    final html = '''
<!DOCTYPE html><html><head>
$colorSchemeMeta
<meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=3,user-scalable=yes">
<link rel="dns-prefetch" href="https://wsrv.nl">
<link rel="preconnect" href="https://wsrv.nl" crossorigin>
<link rel="dns-prefetch" href="https://scp-wiki-cn.wdfiles.com">
<link rel="dns-prefetch" href="https://scp-wiki.wdfiles.com">
$customFontFaces
<style>
  * { -webkit-tap-highlight-color: transparent; box-sizing: border-box; }
  html { scroll-behavior: auto; }
  body {
    font-family: $fontFamilyCss;
    font-size: ${ts}px; line-height: ${PreferenceService.getLineHeight()};
    font-weight: $fw;
    -webkit-text-stroke: $fwStroke;
    font-synthesis: weight;
    color: $textColor; background: $bgColor;
    max-width: 740px;
    margin: 0 auto;
    padding: ${mounted && context.liquidGlass.enabled && !PreferenceService.getFullScreen() ? (MediaQuery.paddingOf(context).top + kToolbarHeight + 16).round() : 18}px ${PreferenceService.getPagePadding() == 0 ? '12px' : PreferenceService.getPagePadding() == 2 ? '26px' : '20px'} ${mounted && context.liquidGlass.enabled && !PreferenceService.getFullScreen() ? (MediaQuery.paddingOf(context).bottom + 96).round() : 64}px;
    word-wrap: break-word; overflow-wrap: break-word;
    text-align: ${PreferenceService.getTextAlign() == 0 ? 'left' : 'justify'};
    -webkit-font-smoothing: antialiased;
    text-rendering: optimizeLegibility;
    font-kerning: normal;
    letter-spacing: 0.015em;
  }
  p { margin: ${(14 * PreferenceService.getParagraphSpacing()).round()}px 0; word-break: break-word; ${PreferenceService.getFirstLineIndent() ? 'text-indent: 2em;' : ''} }
  p:first-child { margin-top: 0; ${PreferenceService.getFirstLineIndent() ? 'text-indent: 0;' : ''} }
  ul, ol { margin: 12px 0; padding-left: 1.45em; }
  li { margin: 6px 0; }
  strong, b { color: $headingColor; font-weight: 600; }
  a {
    color: $linkColor; text-decoration: none;
    border-bottom: 1px solid transparent;
    transition: border-color 0.2s ease, opacity 0.18s ease;
  }
  a:active { opacity: 0.65; }
  img {
    max-width: $imgMaxPct%; height: auto;
    border-radius: 12px; margin: 14px 0;
    box-shadow: 0 2px 10px rgba(0,0,0,0.10);
  }
  /* 用户头像:[[user]] 渲染为 span.printuser>a>img,固定 16px 内联小图标,
     不参与图片缩放/居中/阴影;JS 侧另修 avatar.php 双重转义的 size 参数 */
  .printuser img {
    display: inline-block !important;
    width: 16px !important;
    height: 16px !important;
    max-width: none !important;
    margin: 0 3px !important;
    border-radius: 4px;
    box-shadow: none;
    vertical-align: -3px;
  }
  $imgCenterCss
  $imgCss
  /* ── Apple HIG 标题层级：依靠字号、字重与充足留白建立层次，去除多余下划线 ── */
  h1,h2,h3,h4,h5,h6 {
    margin: 26px 0 10px; color: $headingColor;
    line-height: 1.32; font-weight: 700;
    letter-spacing: -0.01em;
  }
  h1 { font-size: ${(1.42 * PreferenceService.getHeadingScale()).toStringAsFixed(2)}em; margin-top: 30px; }
  h2 { font-size: ${(1.24 * PreferenceService.getHeadingScale()).toStringAsFixed(2)}em; margin-top: 28px; }
  h3 { font-size: ${(1.12 * PreferenceService.getHeadingScale()).toStringAsFixed(2)}em; font-weight: 600; margin-top: 22px; }
  h4, h5, h6 { font-size: ${(1.02 * PreferenceService.getHeadingScale()).toStringAsFixed(2)}em; font-weight: 600; margin-top: 18px; }
  blockquote {
    padding: 14px 18px; margin: 16px 0;
    color: $secColor;
    ${PreferenceService.getBlockquoteStyle() == 0 ? 'border-left: 3px solid $linkColor; background: $blockBg; border-radius: 0 12px 12px 0;' : ''}
    ${PreferenceService.getBlockquoteStyle() == 1 ? 'border-left: 2px solid $blockBorder; background: transparent; border-radius: 0;' : ''}
    ${PreferenceService.getBlockquoteStyle() == 2 ? 'border-left: none; background: linear-gradient(135deg, $blockBg, transparent); border-radius: 14px; box-shadow: 0 2px 8px rgba(0,0,0,0.06);' : ''}
  }
  blockquote > p:first-child { margin-top: 0; }
  blockquote > p:last-child { margin-bottom: 0; }
  /* ── Wikidot 内嵌目录 #toc：升级为 Apple HIG 圆角内嵌卡片 ── */
  #toc {
    display: block !important;
    width: 100% !important;
    max-width: 100% !important;
    float: none !important;
    margin: 12px 0 22px !important;
    padding: 14px 16px !important;
    background: $blockBg !important;
    border: 1px solid $blockBorder !important;
    border-radius: 14px !important;
  }
  #toc #toc-action-bar {
    display: flex;
    justify-content: flex-end;
    margin-bottom: 4px;
    font-size: 0.8em;
  }
  #toc #toc-action-bar a {
    display: inline-block;
    padding: 3px 10px;
    border-radius: 999px;
    background: rgba(128,128,128,0.12);
    color: $secColor !important;
    font-weight: 500;
  }
  #toc .title {
    font-size: 0.95em;
    font-weight: 700;
    color: $headingColor;
    padding-bottom: 8px;
    margin-bottom: 8px;
    border-bottom: 1px solid $blockBorder;
    letter-spacing: 0.01em;
  }
  #toc #toc-list {
    margin: 0 !important;
    padding: 0 !important;
  }
  #toc #toc-list > div {
    margin-top: 2px;
    margin-bottom: 2px;
    line-height: 1.45;
  }
  #toc #toc-list a {
    display: inline-block;
    padding: 4px 6px;
    border-radius: 8px;
    font-size: 0.92em;
  }
  /* ── 离线朗读（绿豆 TTS）当前段落高亮 ── */
  ._tts-active {
    background: ${isDark ? 'rgba(90, 165, 255, 0.16)' : 'rgba(0, 122, 255, 0.10)'} !important;
    box-shadow: 0 0 0 6px ${isDark ? 'rgba(90, 165, 255, 0.16)' : 'rgba(0, 122, 255, 0.10)'};
    border-radius: 8px;
    transition: background 0.22s ease, box-shadow 0.22s ease;
  }
  /* ── 防超宽:行内固定宽度元素一律压回可视宽度,页面永不横向溢出 ── */
  html, body { overflow-x: hidden; }
  [style*="width"] { max-width: 100% !important; }
  iframe, embed, object, video { max-width: 100%; border-radius: 10px; }
  ._tablewrap {
    overflow-x: auto;
    margin: 16px 0;
    border-radius: 12px;
    border: 1px solid $blockBorder;
    -webkit-overflow-scrolling: touch;
  }
  /* width:100% 且不设 min-width:窄表正好铺满,宽表由内容自然撑宽后由包裹层横滚 */
  ._tablewrap table { width: 100%; border-collapse: collapse; margin: 0; font-size: 0.93em; }
  td, th {
    border-bottom: 1px solid $blockBorder;
    border-right: 1px solid $blockBorder;
    padding: 10px 14px;
    text-align: left; vertical-align: top;
  }
  tr:last-child td { border-bottom: none; }
  td:last-child, th:last-child { border-right: none; }
  th { background: $blockBg; font-weight: 600; color: $headingColor; }
  tbody tr:nth-child(even) { background: rgba(128,128,128,0.035); }
  pre {
    background: $blockBg; padding: 14px 16px;
    overflow-x: auto; border-radius: 12px;
    margin: 16px 0;
    font-size: ${(0.88 * PreferenceService.getCodeFontScale()).toStringAsFixed(2)}em;
    line-height: 1.55;
    border: 1px solid $blockBorder;
    position: relative;
  }
  code {
    background: $inlineCodeBg;
    padding: 2px 6px; border-radius: 6px;
    font-size: ${(0.9 * PreferenceService.getCodeFontScale()).toStringAsFixed(2)}em;
    font-family: "JetBrains Mono","Cascadia Code","SF Mono",monospace;
  }
  pre code { background: none; padding: 0; border-radius: 0; }
  hr {
    border: none; height: 1px;
    background: linear-gradient(90deg, transparent, $blockBorder 14%, $blockBorder 86%, transparent);
    margin: 26px 0;
  }
  /* ── Apple HIG 折叠披露卡片（44pt 触控高度）── */
  .collapsible-block {
    margin: 14px 0; border: 1px solid $blockBorder;
    border-radius: 14px; overflow: hidden;
    background: $blockBg;
  }
  .collapsible-block-folded,
  .collapsible-block-unfolded-link {
    min-height: 44px;
    display: flex; align-items: center;
    padding: 10px 16px;
    cursor: pointer; font-weight: 600;
  }
  .collapsible-block-unfolded-link {
    border-bottom: 1px solid $blockBorder;
    background: rgba(128,128,128,0.04);
  }
  .collapsible-block-unfolded { padding: 0; display: none; }
  .collapsible-block-content { padding: 14px 16px; }
  .collapsible-block-content > p:first-child { margin-top: 0; }
  .collapsible-block-content > p:last-child { margin-bottom: 0; }
  .collapsible-block-link {
    color: $linkColor; text-decoration: none;
    font-size: 0.92em; display: inline-flex; align-items: center; gap: 6px;
  }
  .scp-image-block {
    float: right; margin: 4px 0 16px 20px; max-width: ${scpImgMax}px;
    border-radius: 14px; overflow: hidden;
    border: 1px solid $blockBorder; background: $blockBg;
  }
  .scp-image-block img { max-width: 100%; margin: 0; border-radius: 0; box-shadow: none; display: block; }
  .scp-image-caption {
    display: block; font-size: 0.83em; line-height: 1.5; color: $secColor;
    text-align: center; padding: 8px 12px;
  }
  @media (max-width: 520px) {
    .scp-image-block {
      float: none !important;
      width: 100% !important;
      max-width: 100% !important;
      margin: 16px auto !important;
    }
    .scp-image-block img { width: 100%; }
  }
  .page-tags { padding: 14px 0; margin-top: 24px; border-top: 1px solid $blockBorder; font-size: 0.85em; }
  .page-tags a {
    display: inline-block; padding: 3px 10px; margin: 3px 6px 3px 0;
    border-radius: 999px; background: $blockBg; border: 1px solid $blockBorder;
    color: $linkColor;
  }
  .heading {
    font-size: 1.15em; font-weight: 700;
    margin: 24px 0 10px; color: $headingColor;
  }
  .licensebox {
    margin: 18px 0; padding: 12px 16px;
    border: 1px solid $blockBorder; background: $blockBg;
    font-size: 0.86em; color: $secColor; border-radius: 14px;
  }
  .content-separator {
    display: block; height: 1px;
    background: linear-gradient(90deg, transparent, $blockBorder 14%, $blockBorder 86%, transparent);
    margin: 24px 0;
  }
  .footer-wikiwalk-nav {
    text-align: center; padding: 14px 16px; margin-top: 24px;
    background: $blockBg; border: 1px solid $blockBorder;
    border-radius: 14px; font-size: 0.86em;
  }
  .scpnet-interwiki-wrapper { padding: 12px 14px; margin: 14px 0; background: $blockBg; border-radius: 14px; font-size: 0.9em; }
  .list-pages-box { margin: 12px 0; }
  .list-pages-item { padding: 10px 0; border-bottom: 1px solid $blockBorder; }
  sup { font-size: 0.72em; vertical-align: super; color: $linkColor; }
  sub { font-size: 0.72em; vertical-align: sub; }
  /* ═══ Wikidot class compatibility ═══ */
  .wiki-content-table td, .wiki-content-table th,
  .content-panel, .info-container, .notice-block,
  .rating span, .odialog-shader, .yui-navset,
  [style*="background:#f0eeee"], [style*="background: #f0eeee"],
  [style*="background-color:#f0eeee"], [style*="background-color: #f0eeee"] {
    color: $textColor !important;
    background-color: $blockBg !important;
  }
  .yui-navset {
    border-radius: 14px !important;
    border: 1px solid $blockBorder !important;
    overflow: hidden;
    margin: 16px 0 !important;
  }
  .yui-navset .yui-nav {
    display: flex; flex-wrap: wrap; gap: 6px;
    list-style: none !important;
    margin: 0 !important; padding: 8px 10px !important;
    border-bottom: 1px solid $blockBorder !important;
  }
  .yui-navset .yui-nav li { margin: 0 !important; }
  .yui-navset .yui-nav li a {
    display: inline-block; padding: 6px 12px;
    border-radius: 999px; font-size: 0.88em; font-weight: 500;
    color: $secColor !important;
    cursor: pointer; user-select: none; -webkit-user-select: none;
  }
  .yui-navset .yui-nav li a em { font-style: normal; }
  .yui-navset .yui-nav li.selected a {
    background: rgba(128,128,128,0.18);
    color: $linkColor !important; font-weight: 600;
  }
  .yui-navset > .yui-content { background: transparent !important; padding: 14px 16px !important; }
  .yui-navset > .yui-content > div { display: none; }
  .yui-navset > .yui-content > div._tab-active { display: block; }

  /* ── Wikidot 著作信息模块（credit:start / #u-credit-view）：默认收起为弹窗，隐藏跨框关闭 iframe ── */
  .creditRate { display: flex; justify-content: flex-end; margin: 8px 0; }
  .rate-box-with-credit-button { display: inline-flex; align-items: center; gap: 6px; }
  .rate-box-with-credit-button .page-rate-widget-box { margin: 0; }
  .creditButton, .creditButton p { margin: 0 !important; padding: 0 !important; line-height: 1; }
  .creditButton a {
    display: inline-flex; align-items: center; justify-content: center;
    width: 28px; height: 28px; border-radius: 999px;
    background: $blockBg; border: 1px solid $blockBorder;
    color: $secColor !important; font-size: 13px; font-weight: 700;
    font-style: italic; font-family: Georgia, serif;
    cursor: pointer;
  }
  .creditButton a::before { content: "i"; }
  #u-credit-view, #u-credit-otherwise { display: none !important; }
  #u-credit-view._credit-open, #u-credit-otherwise._credit-open {
    display: flex !important;
    position: fixed; inset: 0; z-index: 99990;
    align-items: center; justify-content: center;
    padding: 20px;
    background: rgba(0, 0, 0, 0.48);
    -webkit-backdrop-filter: blur(8px);
    backdrop-filter: blur(8px);
  }
  #u-credit-view .fader, #u-credit-otherwise .fader,
  #u-credit-view iframe.close-credits, #u-credit-otherwise iframe.close-credits,
  #u-credit-view .credit-back, #u-credit-otherwise .credit-back,
  iframe[src*="credit%3Abackmodule"], iframe[src*="credit:backmodule"] {
    display: none !important;
  }
  #u-credit-view .modalcontainer, #u-credit-otherwise .modalcontainer {
    width: 100%; max-width: 440px; max-height: 78vh;
  }
  #u-credit-view .modalbox, #u-credit-otherwise .modalbox {
    position: relative;
    background: $bgColor; color: $textColor;
    border: 1px solid $blockBorder; border-radius: 18px;
    padding: 18px 20px 16px;
    max-height: 78vh; overflow-y: auto;
    box-shadow: 0 18px 48px rgba(0, 0, 0, 0.32);
  }
  #u-credit-view .modalbox h2, #u-credit-otherwise .modalbox h2 {
    margin: 0 28px 8px 0; font-size: 1.12em; text-align: left;
  }
  ._credit-close {
    position: absolute; top: 14px; right: 14px;
    width: 28px; height: 28px; border-radius: 999px; border: none;
    background: rgba(128, 128, 128, 0.16); color: $secColor;
    font-size: 15px; line-height: 28px; text-align: center; cursor: pointer;
  }

  /* rating widget — Apple HIG 胶囊样式，只读展示不隐藏 */
  .page-rate-widget-box {
    display: inline-flex; align-items: center; gap: 6px;
    margin: 10px 0; padding: 5px 12px;
    background: $blockBg; border-radius: 999px;
    border: 1px solid $blockBorder;
    font-size: 13px;
    font-variant-numeric: tabular-nums;
  }
  .rate-box-with-text .rate-box-text { color: $secColor; }
  .page-rate-widget-box .cancel { display: none; }
  .page-rate-widget-box .rate-box-label { color: $secColor; font-size: 11px; }

  /* page info footer */
  #page-info, .page-info {
    margin: 18px 0; padding: 10px 14px;
    background: $blockBg; border-radius: 12px;
    font-size: 12px; color: $secColor;
    border: 1px solid $blockBorder;
  }

  /* hide admin/edit buttons in WebView */
  #action-area, #page-options, .edit-button, .edit-buttons,
  .printonly, .print-footer, .options-bar,
  #page-options-bottom, #page-options-area,
  .buttons, .button-bar, .action-buttons { display: none !important; }

  /* AJAX loading indicator */
  .wait-block, .ajax-loader, .loading-indicator { display: none !important; }

  /* foldable blocks */
  .foldable-block { margin: 14px 0; border: 1px solid $blockBorder; border-radius: 14px; overflow: hidden; background: $blockBg; }
  .foldable-block-folded { min-height: 44px; display: flex; align-items: center; padding: 10px 16px; cursor: pointer; font-weight: 600; }
  .foldable-block-unfolded { padding: 14px 16px; display: none; }

  /* featured content */
  .featured, .featured-box {
    margin: 16px 0; padding: 14px 18px;
    background: $blockBg; border-radius: 14px;
    border-left: 3px solid $linkColor;
  }

  /* hover / action panels */
  .hover-box, .action-box {
    margin: 14px 0; padding: 12px 16px;
    background: $blockBg; border-radius: 14px;
    border: 1px solid $blockBorder;
  }

  /* inline rating spans */
  span.rating { color: $linkColor; font-weight: 600; }

  /* citation / bibliography */
  .cite, .citation {
    margin: 10px 0; padding: 8px 12px;
    font-size: 0.88em; color: $secColor;
    border-left: 2px solid $blockBorder;
  }

  /* level / header anchors */
  a[name], a[id] { scroll-margin-top: 14px; }

  /* image container */
  .image-container { max-width: 100%; margin: 14px 0; }
  .image-container img { border-radius: 12px; }

  /* blockquote variants */
  .blockquote, .blockquote-style {
    margin: 16px 0; padding: 14px 18px;
    background: $blockBg; border-radius: 12px;
    border-left: 3px solid $linkColor;
    color: $secColor;
  }

  /* math / formulas */
  .math-equation, .formula { overflow-x: auto; margin: 8px 0; }

  /* address / author credit */
  .credit, .license-area, .license {
    font-size: 0.85em; color: $secColor;
    margin: 12px 0; padding: 6px 0;
    border-top: 1px solid $blockBorder;
  }
  ._copybtn {
    position: absolute; top: 6px; right: 6px;
    padding: 3px 10px; font-size: 11px;
    background: rgba(128,128,128,0.15);
    color: $secColor; border: none; border-radius: 4px;
    cursor: pointer; opacity: 0; transition: opacity 0.2s;
  }
  pre:hover ._copybtn { opacity: 1; }
  ._fnpop {
    position: absolute; z-index: 99999;
    padding: 10px 14px 12px; border-radius: 10px;
    font-size: 13px; line-height: 1.6;
    max-width: 88vw; pointer-events: auto;
    box-shadow: 0 4px 24px rgba(0,0,0,0.3);
    opacity: 0; transform: translateY(4px);
    transition: opacity 0.18s ease, transform 0.18s ease;
  }
  ._fnpop.show { opacity: 1; transform: translateY(0); }
  ${buildReaderEnhancementsCss()}
  #_progress {
    position: fixed; top: 0; left: 0; height: 2px;
    background: $linkColor; width: 0%;
    z-index: 99998; transition: width 0.3s ease;
  }
  #_ruler {
    position: fixed; left: 0; right: 0; height: 2px;
    background: $linkColor; opacity: 0; pointer-events: none;
    z-index: 99997; transition: opacity 0.3s ease;
  }
  #_ruler.show { opacity: 0.5; }
  /* 图片点击放大遮罩 */
  #_lightbox {
    position: fixed; top: 0; left: 0; right: 0; bottom: 0; z-index: 100000; display: none;
    background: rgba(0,0,0,0.9);
    align-items: center; justify-content: center; flex-direction: column;
  }
  #_lightbox img { max-width: 96vw; max-height: 84vh; box-shadow: none; margin: 0; border-radius: 0; }
  #_lightbox .cap { color: #ddd; font-size: 13px; margin-top: 12px; padding: 0 16px; text-align: center; max-width: 92vw; }
  @media (min-width: 820px) {
    body { padding-left: 32px; padding-right: 32px; }
  }
  @media (prefers-reduced-motion: reduce) {
    *, *::before, *::after { transition-duration: 0.01ms !important; }
  }
</style>
<script>
// ── 初始化（DOM 就绪后执行）──
// 脚本位于 <head>，解析时 <body> 尚未生成，直接 getElementById 会拿到 null；
// 必须等 DOMContentLoaded 之后才能操作 _progress / _ruler。
function _initReader(){
  var prog = document.getElementById('_progress');
  var ruler = document.getElementById('_ruler');
  var rulerOn = ${PreferenceService.getReadingRuler() ? 'true' : 'false'};

  // reading progress bar
  var ticking = false, lastPct = -2;
  function updateProgress(){
    if(!prog)return;
    var h = document.documentElement.scrollHeight - window.innerHeight;
    if(h<=0){ if(lastPct!==-1){ lastPct=-1; _post({t:'progress',p:-1}); } return; }
    var p = Math.min(100, (window.scrollY/h)*100);
    prog.style.width = p+'%';
    var pct = Math.round(p);
    if(pct!==lastPct){ lastPct=pct; _post({t:'progress',p:pct}); }
  }
  window.addEventListener('scroll',function(){
    if(!ticking){ requestAnimationFrame(function(){ updateProgress(); updateTocActive(); ticking=false; }); ticking=true; }
  },{passive:true});
  updateProgress();

  // reading ruler
  function updateRuler(){
    if(!ruler)return;
    if(rulerOn){
      ruler.className='show';
      // #_ruler 为 position:fixed，top 必须用视口坐标；
      // 之前误加 scrollY，滚动后标尺被推到视口之外不可见
      ruler.style.top=(window.innerHeight*0.48)+'px';
    }else{ruler.className='';}
  }
  window.addEventListener('scroll',updateRuler,{passive:true});
  window.addEventListener('resize',updateRuler);
  updateRuler();

  // ── 目录 (TOC)：采集 h1-h3 标题，赋唯一 id 并保存元素引用，供跳转与当前章节高亮 ──
  var _tocHeads = [];
  var _tocMap = {};
  window.__tocMap = _tocMap;
  function measureToc(){
    for(var i=0;i<_tocHeads.length;i++){
      var el=_tocHeads[i].el || document.getElementById(_tocHeads[i].id);
      if(el && el.getClientRects().length>0){
        var r=el.getBoundingClientRect();
        _tocHeads[i].top=r.top+window.scrollY;
        _tocHeads[i].visible=true;
      }else{
        _tocHeads[i].visible=false;
      }
    }
  }
  function buildToc(){
    var hs = document.querySelectorAll('h1,h2,h3');
    if(!hs||!hs.length)return;
    _tocHeads = [];
    _tocMap = {};
    window.__tocMap = _tocMap;
    var items=[];
    for(var i=0;i<hs.length;i++){
      var h=hs[i], txt=(h.textContent||'').trim();
      if(h.closest('#u-credit-view,#u-credit-otherwise')) continue;
      if(!txt || txt.length>120) continue;
      var id = h.id;
      if(!id || _tocMap[id] || document.getElementById(id)!==h){
        id = '_toc_'+i;
        if(!h.id) h.id = id;
      }
      _tocMap[id] = h;
      _tocHeads.push({id:id, el:h, top:0, visible:false});
      items.push({lvl:parseInt(h.tagName.substring(1)), text:txt, id:id});
    }
    if(items.length){ _post({t:'toc', items:items}); }
    measureToc();
    window.addEventListener('resize',function(){ setTimeout(measureToc,200); });
  }
  var tocActive = -1;
  function updateTocActive(){
    if(!_tocHeads.length)return;
    var padTop = parseFloat(getComputedStyle(document.body).paddingTop) || 12;
    var y = window.scrollY + Math.max(window.innerHeight*0.28, padTop+24), idx = -1;
    for(var i=0;i<_tocHeads.length;i++){
      if(!_tocHeads[i].visible) continue;
      if(_tocHeads[i].top<=y) idx=i;
    }
    if(idx!==tocActive){ tocActive=idx; _post({t:'tocActive', idx:idx}); }
  }
  window.__remeasureToc = function(){ measureToc(); updateTocActive(); };
  // ── Wikidot TabView (.yui-navset) 初始化（兼容嵌套标签页，不依赖外部 YUI 脚本）──
  [].slice.call(document.querySelectorAll('.yui-navset')).forEach(function(box){
    var nav=null, content=null;
    for(var i=0;i<box.children.length;i++){
      var c=box.children[i];
      if(!nav && c.classList && c.classList.contains('yui-nav')) nav=c;
      if(!content && c.classList && c.classList.contains('yui-content')) content=c;
    }
    if(!nav || !content) return;
    var tabs=[].slice.call(nav.children).filter(function(el){ return el.tagName==='LI'; });
    var panes=[].slice.call(content.children).filter(function(el){ return el.tagName==='DIV'; });
    if(!tabs.length || !panes.length) return;
    var activeIdx=0;
    for(var j=0;j<tabs.length;j++){
      if(tabs[j].classList.contains('selected')){ activeIdx=j; break; }
    }
    if(activeIdx>=panes.length) activeIdx=0;
    tabs.forEach(function(t,k){ t.classList.toggle('selected', k===activeIdx); });
    panes.forEach(function(p,k){
      p.style.display='';
      p.classList.toggle('_tab-active', k===activeIdx);
    });
  });

  // ── Wikidot 著作信息弹窗（#u-credit-view / #u-credit-otherwise）注入原生关闭按钮 ──
  ['u-credit-view','u-credit-otherwise'].forEach(function(id){
    var modal=document.getElementById(id);
    if(!modal) return;
    var box=modal.querySelector('.modalbox');
    if(box && !box.querySelector('._credit-close')){
      var btn=document.createElement('button');
      btn.type='button'; btn.className='_credit-close'; btn.textContent='✕';
      btn.setAttribute('aria-label','关闭');
      btn.addEventListener('click',function(ev){
        ev.preventDefault(); ev.stopPropagation();
        modal.classList.remove('_credit-open');
      });
      box.appendChild(btn);
    }
    modal.addEventListener('click',function(ev){
      if(ev.target===modal || (ev.target.classList && ev.target.classList.contains('modalcontainer'))){
        modal.classList.remove('_credit-open');
      }
    });
  });

  buildToc();
  updateTocActive();
}
if(document.readyState==='loading'){
  document.addEventListener('DOMContentLoaded',_initReader);
}else{
  _initReader();
}
// ── 用户头像修复:[[user]] 的 avatar.php URL 被 wikidot 双重转义(&amp;amp;),
// size=small 参数名变成 amp;size 而失效,服务端返回默认大尺寸头像;
// 修回单层转义后取回 16px 小图,尺寸由 CSS .printuser img 固定 ──
[].slice.call(document.querySelectorAll('img[src*="avatar.php"]')).forEach(function(im){
  if(im.src.indexOf('&amp;')>=0)im.src=im.src.replace(/&amp;/g,'&');
});
// ── 防超宽:所有表格包进 _tablewrap 横向滚动,宽表不再撑破页面布局 ──
[].slice.call(document.querySelectorAll('table')).forEach(function(tb){
  if(tb.closest('._tablewrap'))return;
  var w=document.createElement('div');w.className='_tablewrap';
  tb.parentNode.insertBefore(w,tb);w.appendChild(tb);
});
// ── 自动滚动（rAF 帧驱动，无级平滑；触摸即暂停；到底自动停止）──
// _post 供全脚本使用（进度上报/自动滚动事件），必须位于顶层作用域
function _post(o){ try{ if(window.Reader&&Reader.postMessage)Reader.postMessage(JSON.stringify(o)); }catch(e){} }
var _auto={on:false,speed:120,last:0,raf:0};
function __autoStart(sp){
  __autoStop();
  _auto.on=true;_auto.speed=sp;_auto.last=0;
  function step(ts){
    if(!_auto.on)return;
    if(_auto.last===0)_auto.last=ts;
    var dt=(ts-_auto.last)/1000;_auto.last=ts;
    var h=document.documentElement.scrollHeight-window.innerHeight;
    if(h>0&&window.scrollY>=h-1){_auto.on=false;_post({t:'auto_end'});return;}
    window.scrollBy(0,_auto.speed*dt);
    _auto.raf=requestAnimationFrame(step);
  }
  _auto.raf=requestAnimationFrame(step);
}
function __autoStop(){
  _auto.on=false;
  if(_auto.raf){cancelAnimationFrame(_auto.raf);_auto.raf=0;}
}
document.addEventListener('touchstart',function(){
  if(_auto.on)_post({t:'auto_touch'});
},{passive:true});
// ── 展开包裹目标标题的折叠块 / 标签页 / details，避免隐藏元素 getBoundingClientRect().top 为 0 导致跳转失效 ──
function _revealForToc(el){
  var changed = false;
  var cur = el;
  while(cur && cur !== document.body && cur !== document.documentElement){
    if(cur.classList){
      if(cur.classList.contains('collapsible-block-unfolded')){
        var cb = cur.closest('.collapsible-block');
        if(cb){
          var cf = cb.querySelector('.collapsible-block-folded');
          if(cf) cf.style.display='none';
        }
        if(cur.style.display!=='block'){ cur.style.display='block'; changed=true; }
      }
      if(cur.classList.contains('foldable-block-unfolded')){
        var fb = cur.closest('.foldable-block');
        if(fb){
          var ff = fb.querySelector('.foldable-block-folded');
          if(ff) ff.style.display='none';
        }
        if(cur.style.display!=='block'){ cur.style.display='block'; changed=true; }
      }
    }
    var p = cur.parentElement;
    if(p && p.classList && p.classList.contains('yui-content') && cur.tagName==='DIV'){
      var box = p.parentElement;
      if(box && box.classList && box.classList.contains('yui-navset')){
        var nav = null;
        for(var ni=0;ni<box.children.length;ni++){
          if(box.children[ni].classList && box.children[ni].classList.contains('yui-nav')){
            nav = box.children[ni]; break;
          }
        }
        if(nav){
          var tabs=[].slice.call(nav.children).filter(function(n){ return n.tagName==='LI'; });
          var panes=[].slice.call(p.children).filter(function(n){ return n.tagName==='DIV'; });
          var tidx = panes.indexOf(cur);
          if(tidx>=0 && !cur.classList.contains('_tab-active')){
            tabs.forEach(function(t,k){ t.classList.toggle('selected', k===tidx); });
            panes.forEach(function(pn,k){
              pn.style.display='';
              pn.classList.toggle('_tab-active', k===tidx);
            });
            changed = true;
          }
        }
      }
    }
    if(cur.tagName==='DETAILS' && !cur.open){
      cur.open = true;
      changed = true;
    }
    if(cur.style && cur.style.display==='none' &&
       (!cur.classList || (!cur.classList.contains('collapsible-block-folded') &&
         !cur.classList.contains('foldable-block-folded') &&
         cur.id!=='u-credit-view' && cur.id!=='u-credit-otherwise'))){
      cur.style.display='block';
      changed = true;
    }
    cur = cur.parentElement;
  }
  return changed;
}
// ── 目录跳转（供 Flutter 侧与页内锚点调用）：先展开隐藏容器，再避让顶部悬浮栏平滑滚动 ──
window.__tocGo=function(id){
  var el=(window.__tocMap && window.__tocMap[id]) || document.getElementById(id);
  if(!el)return;
  var revealed = _revealForToc(el);
  if(revealed && window.__remeasureToc) window.__remeasureToc();
  var scrollToEl = function(){
    if(el.getClientRects().length===0) return;
    var padTop = parseFloat(getComputedStyle(document.body).paddingTop) || 12;
    var offset = Math.max(12, padTop);
    var y = el.getBoundingClientRect().top + window.scrollY - offset;
    window.scrollTo({top: y<0?0:y, behavior:'smooth'});
    if(window.__remeasureToc) setTimeout(window.__remeasureToc, 260);
  };
  if(revealed){
    requestAnimationFrame(scrollToEl);
  }else{
    scrollToEl();
  }
};
// ── 点击事件 ──
document.addEventListener('click',function(e){
  // 图片点击放大（普通图文图片直接打开原生灯箱；仅当被 <a> 包裹且指向非图片网页链接时放行跳转）
  var im = (e.target && e.target.tagName==='IMG') ? e.target : (e.target && e.target.closest ? e.target.closest('img') : null);
  if(im && !im.closest('#toc, #_fnpop, #_lightbox, .page-rate-widget-box')){
    var src=im.currentSrc||im.src||im.getAttribute('data-orig-src')||'';
    var la=im.closest('a'), href=la?(la.getAttribute('href')||''):'';
    var fullHref=la?(la.href||''):'';
    var imgRe=/\\.(png|jpe?g|gif|webp|bmp|svg|avif)(\\?.*)?\$/i;
    var isNonImageLink = !!(la && href && href!=='#' && href.indexOf('javascript:')!==0 && !imgRe.test(fullHref));
    if(src && !isNonImageLink){
      e.preventDefault();e.stopPropagation();
      if(window.__readerExt && window.__readerExt.openNativeLightbox(im)) return;
      var box=document.createElement('div');box.id='_lightbox';
      var big=document.createElement('img');big.src=imgRe.test(fullHref)?fullHref:src;
      box.appendChild(big);
      var blk=im.closest('.scp-image-block');
      if(blk){var cp=blk.querySelector('.scp-image-caption');
        if(cp&&cp.textContent.trim()){var c=document.createElement('div');c.className='cap';c.textContent=cp.textContent.trim();box.appendChild(c);}}
      box.style.display='flex';
      box.addEventListener('click',function(ev){ev.stopPropagation();ev.preventDefault();box.remove();},true);
      document.body.appendChild(box);
      return;
    }
  }
  // collapsible blocks
  var f=e.target.closest('.collapsible-block-folded');
  if(f){var b=f.closest('.collapsible-block');var u=b.querySelector('.collapsible-block-unfolded');
  f.style.display='none';u.style.display='block';if(window.__remeasureToc)setTimeout(window.__remeasureToc,60);return;}
  var uc=e.target.closest('.collapsible-block-unfolded-link');
  if(uc){var b=uc.closest('.collapsible-block');var f2=b.querySelector('.collapsible-block-folded');
  var un=b.querySelector('.collapsible-block-unfolded');
  un.style.display='none';f2.style.display='block';if(window.__remeasureToc)setTimeout(window.__remeasureToc,60);return;}
  // foldable blocks
  var ff=e.target.closest('.foldable-block-folded');
  if(ff){var fb=ff.closest('.foldable-block');var fu=fb.querySelector('.foldable-block-unfolded');
  ff.style.display='none';fu.style.display='block';if(window.__remeasureToc)setTimeout(window.__remeasureToc,60);return;}
  var fu=e.target.closest('.foldable-block-unfolded-link');
  if(fu){var fb=fu.closest('.foldable-block');var ff2=fb.querySelector('.foldable-block-folded');
  var fu2=fb.querySelector('.foldable-block-unfolded');
  fu2.style.display='none';ff2.style.display='block';if(window.__remeasureToc)setTimeout(window.__remeasureToc,60);return;}
  // ── Wikidot TabView (.yui-navset) 标签点击切换 ──
  var tabLi = e.target.closest('.yui-nav > li');
  if(tabLi){
    var nav = tabLi.parentElement;
    var box = nav ? nav.parentElement : null;
    if(box && box.classList && box.classList.contains('yui-navset')){
      e.preventDefault(); e.stopPropagation();
      var content = null;
      for(var ci=0;ci<box.children.length;ci++){
        if(box.children[ci].classList && box.children[ci].classList.contains('yui-content')){
          content = box.children[ci]; break;
        }
      }
      if(content){
        var tabs=[].slice.call(nav.children).filter(function(el){ return el.tagName==='LI'; });
        var panes=[].slice.call(content.children).filter(function(el){ return el.tagName==='DIV'; });
        var idx = tabs.indexOf(tabLi);
        if(idx>=0 && idx<panes.length){
          tabs.forEach(function(t,k){ t.classList.toggle('selected', k===idx); });
          panes.forEach(function(p,k){
            p.style.display='';
            p.classList.toggle('_tab-active', k===idx);
          });
          if(window.__remeasureToc) setTimeout(window.__remeasureToc, 60);
        }
      }
      return;
    }
  }
  // ── Wikidot 著作信息弹窗打开（点击 ⓘ 按钮或锚点链接）──
  var creditLink = e.target.closest('a[href="#u-credit-view"],a[href="#u-credit-otherwise"],.creditButton a');
  if(creditLink){
    e.preventDefault(); e.stopPropagation();
    var href = creditLink.getAttribute('href') || '#u-credit-view';
    var targetId = href.charAt(0)==='#' ? href.substring(1) : 'u-credit-view';
    var modal = document.getElementById(targetId) || document.getElementById('u-credit-view');
    if(modal){ modal.classList.add('_credit-open'); }
    return;
  }
  // Rate widget clicks — no-op in WebView
  if(e.target.closest('.page-rate-widget-box')){e.preventDefault();return;}
  // 脚注弹窗 — 交由 Flutter 双主题浮层渲染（完美适配默认主题 & 液态玻璃主题）
  var fr=e.target.closest('.footnoteref');
  if(fr){
    e.preventDefault();e.stopPropagation();
    var id=(fr.id||'').replace('footnoteref-','');
    var fn=document.getElementById('footnote-'+id);
    if(fn){
      if(window.Reader && Reader.postMessage){
        var clone=fn.cloneNode(true);
        var backA=clone.querySelector('a[href^="javascript"]');
        if(backA) backA.remove();
        var fnText=(clone.innerText||clone.textContent||'').replace(/^\\s*\\d+\\.\\s*/,'').trim();
        var r=fr.getBoundingClientRect();
        var vv=window.visualViewport;
        var sc=vv?vv.scale:1, ox=vv?vv.offsetLeft:0, oy=vv?vv.offsetTop:0;
        Reader.postMessage(JSON.stringify({
          t:'footnote', num:id, text:fnText,
          rect:{x:r.left,y:r.top,w:r.width,h:r.height}, scale:sc, ox:ox, oy:oy
        }));
        var closeFn=function(){
          try{ Reader.postMessage(JSON.stringify({t:'footnote_clear'})); }catch(_){}
        };
        window.addEventListener('scroll', closeFn, {once:true, passive:true});
        return;
      }
      var pop=document.getElementById('_fnpop');
      if(!pop){
        pop=document.createElement('div');pop.id='_fnpop';
        pop.style.cssText='position:absolute;z-index:99999;background:${pal.fnBgHex};color:${pal.fnTextHex};border:1px solid ${pal.fnBorderHex};padding:10px 14px 12px;border-radius:8px;font-size:13px;line-height:1.6;box-shadow:0 4px 24px rgba(0,0,0,0.25);max-width:88vw;pointer-events:auto;';
        // header
        var hd=document.createElement('div');
        hd.style.cssText='display:flex;justify-content:space-between;align-items:center;margin-bottom:6px;';
        var lb=document.createElement('span');lb.textContent='脚注';lb.style.cssText='font-size:11px;opacity:0.5;';
        var cl=document.createElement('span');cl.textContent='✕';cl.style.cssText='font-size:16px;cursor:pointer;padding:0 4px;opacity:0.6;';
        cl.onclick=function(ev){ev.stopPropagation();pop.remove();};
        hd.appendChild(lb);hd.appendChild(cl);pop.appendChild(hd);
        // body
        var bd=document.createElement('div');pop.appendChild(bd);
        document.body.appendChild(pop);
        // 滚动或窗口大小变化时关闭
        var closePop=function(){if(pop.parentNode)pop.remove();};
        window.addEventListener('scroll',closePop,{once:true});
        window.addEventListener('resize',closePop,{once:true});
      }
      var bd=pop.querySelector('div:last-child');
      bd.innerHTML=fn.innerHTML;
      // 定位：获取 fr 相对 viewport 的位置
      var rect=fr.getBoundingClientRect();
      var pageTop=window.scrollY+rect.top;
      pop.style.display='block';pop.style.visibility='hidden';
      var ph=pop.offsetHeight,pw=pop.offsetWidth,vw=window.innerWidth;
      var popTop=pageTop-ph-8; // 默认上方
      if(popTop<window.scrollY+8)popTop=pageTop+rect.height+8; // 上方不够放下方
      var popLeft=rect.left+rect.width/2-pw/2;
      popLeft=Math.max(8,Math.min(popLeft,vw-pw-8));
      pop.style.top=popTop+'px';pop.style.left=popLeft+'px';
      pop.style.visibility='visible';
      requestAnimationFrame(function(){pop.className='_fnpop show';});
    }
    return;
  }
  // 页内锚点跳转（如 Wikidot 内嵌 #toc 链接）
  var anchor=e.target.closest('a[href^="#"]');
  if(anchor){
    var ah=anchor.getAttribute('href')||'';
    if(ah.length>1 && ah!=='#u-credit-view' && ah!=='#u-credit-otherwise'){
      var aid=ah.substring(1);
      try{ aid=decodeURIComponent(aid); }catch(_){}
      if((window.__tocMap && window.__tocMap[aid]) || document.getElementById(aid)){
        e.preventDefault(); e.stopPropagation();
        window.__tocGo(aid);
        return;
      }
    }
  }
  // 点击其他地方关闭脚注弹窗
  var p=document.getElementById('_fnpop');
  if(p&&p.style.display!=='none'&&!p.contains(e.target)&&!e.target.closest('.footnoteref')){p.remove();}
});
$darkFixJs
window.__imgProxyBase=${jsonEncode(ImageCacheService.instance.baseUrl ?? '')};
${buildLvdouTtsRuntimeJs()}
${buildReaderEnhancementsJs()}
</script></head><body>
<div id="_progress"></div>
<div id="_ruler"></div>
$content
<script>
(function(){
  var timer=null,rafId=0,hasSel=false;
  function post(o){try{Selection.postMessage(JSON.stringify(o));}catch(e){}}
  function vp(){var vv=window.visualViewport;return vv?{s:vv.scale,ox:vv.offsetLeft,oy:vv.offsetTop}:{s:1,ox:0,oy:0};}
  function clearSel(){hasSel=false;post({t:'clear'});}
  function report(){
    var s=window.getSelection();
    if(!s||s.isCollapsed||!s.rangeCount){clearSel();return;}
    var txt=s.toString();
    if(!txt.trim()){clearSel();return;}
    var r=s.getRangeAt(0).getBoundingClientRect();
    var v=vp();
    hasSel=true;
    post({t:'show',text:txt.slice(0,20000),
      rect:{x:r.left,y:r.top,w:r.width,h:r.height},scale:v.s,ox:v.ox,oy:v.oy});
  }
  document.addEventListener('selectionchange',function(){clearTimeout(timer);timer=setTimeout(report,320);});
  // 滚动/缩放时选区仍在:只更新浮窗位置让它跟着文本走,不清除
  function follow(){
    if(!hasSel)return;
    if(rafId)return;
    rafId=requestAnimationFrame(function(){
      rafId=0;
      var s=window.getSelection();
      if(!s||s.isCollapsed||!s.rangeCount){clearSel();return;}
      var r=s.getRangeAt(0).getBoundingClientRect();
      // 选区完全滚出视口则隐藏浮窗
      if((r.width===0&&r.height===0)||r.bottom<0||r.top>window.innerHeight){clearSel();return;}
      var v=vp();
      post({t:'move',rect:{x:r.left,y:r.top,w:r.width,h:r.height},scale:v.s,ox:v.ox,oy:v.oy});
    });
  }
  window.addEventListener('scroll',follow,{passive:true});
  window.addEventListener('resize',follow,{passive:true});
  window.__selClear=function(){var s=window.getSelection();if(s){s.removeAllRanges();}clearSel();};
})();
</script>
</body></html>''';

    ctrl.setNavigationDelegate(NavigationDelegate(
      onPageFinished: (_) async {
          _detectOffsetsAndDiscussion();
          if (widget.autoStartTts && !_autoTtsTriggered) {
            _autoTtsTriggered = true;
            Future.delayed(const Duration(milliseconds: 650), () {
              if (mounted && !_ttsState.value.isPlaying) _ttsTogglePlay();
            });
          }
        // 新页面没有旧选区:浮窗可能还挂着(触摸不再清空),这里兜底
        _selection.value = null;
        // 页面渲染完成后恢复阅读位置
        if (_pendingScrollY != null && _pendingScrollY! > 0) {
          try {
            await ctrl.runJavaScript('window.scrollTo(0, $_pendingScrollY)');
          } catch (_) {}
          _pendingScrollY = null;
        }
        // loadHtmlString 后立即启动的自动滚动可能早于脚本就绪而空转，这里补一次
        if (_autoScrolling) {
          try {
            final px = (PreferenceService.getAutoScrollSpeed() * 60).clamp(30.0, 480.0).toStringAsFixed(1);
            await ctrl.runJavaScript('if(window.__autoStart)__autoStart($px)');
          } catch (_) {}
        }
      },
      onNavigationRequest: (req) async {
        if (!req.isMainFrame) return NavigationDecision.navigate;
        if (req.url.startsWith('about:blank')) return NavigationDecision.navigate;
        final uri = Uri.tryParse(req.url);
        if (uri == null) {
          launchUrl(Uri.parse(req.url), mode: LaunchMode.externalApplication);
          return NavigationDecision.prevent;
        }

        // 识别站内链接（兼容主站与所有备用镜像域名）
        final isWikidot = SCPConstants.isScpSiteHost(uri.host);
        final isRelative = !uri.hasScheme || uri.host.isEmpty;
        final isAboutBlank = uri.scheme == 'about' && uri.path.isNotEmpty;

        if (isWikidot || isRelative || isAboutBlank) {
          String pn = uri.path;
          if (isAboutBlank) {
            pn = uri.path; // about:blank/scp-173 → /scp-173 或 scp-173
          }
          if (pn.startsWith('/')) pn = pn.substring(1);
          // 去掉fragment hash
          if (pn.contains('#')) pn = pn.split('#').first;
          if (pn.isEmpty || pn.startsWith('system:') || pn.startsWith('_')) {
            return NavigationDecision.prevent;
          }
          // 查本地数据库（尝试多种链接格式）
          String? dbTitle;
          try {
            // 优先精确匹配
            var match = await DatabaseHelper.getScpByLink('/$pn');
            if (match == null) {
              // 尝试转小写（Wikidot 链接大小写不敏感）
              match = await DatabaseHelper.getScpByLink('/${pn.toLowerCase()}');
            }
            if (match == null) {
              // 尝试去掉特殊后缀
              final base = pn.replaceAll(RegExp(r'_[a-z]+$'), '');
              if (base != pn) {
                match = await DatabaseHelper.getScpByLink('/$base');
              }
            }
            if (match != null) {
              final m = match; // 局部固定非空引用
              dbTitle = m.title;
              if (mounted) {
                _showInternalLinkPreview(m.link, m.title);
                return NavigationDecision.prevent;
              }
            }
          } catch (_) {}
          // 数据库未命中：用 pn 生成友好标题
          final fallbackTitle = dbTitle ?? pn.replaceAll('-', ' ').replaceAll('_', ' ');
          if (mounted) {
            Navigator.push(context,
                MaterialPageRoute(builder: (_) => DetailPage(link: pn, title: fallbackTitle)));
          }
          return NavigationDecision.prevent;
        }

        // 外部链接
        launchUrl(Uri.parse(req.url), mode: LaunchMode.externalApplication);
        return NavigationDecision.prevent;
      },
    ));

    _wordCount = ArticleText.extract(content).replaceAll(RegExp(r'\s+'), '').length;
    await ctrl.loadHtmlString(html, baseUrl: WikidotClient.instance.activeBaseUrl);
    _loadExtras();
    _webController = ctrl;

    // 应用系统设置
    _applySystemSettings();
    // 自动滚动
    if (PreferenceService.getAutoScroll()) _startAutoScroll(autoSpeed);
  }

  void _applySystemSettings() {
    // 「屏幕常亮」真正生效：原生 window 加 FLAG_KEEP_SCREEN_ON
    // （此前只设置了和休眠无关的 automaticSystemUiAdjustment，开关无效）
    SystemFlags.setKeepScreenOn(PreferenceService.getKeepScreenOn());
    if (PreferenceService.getFullScreen()) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    } else {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
  }

  // ═══ 自动滚动 ═══

  /// [speed] 为设置面板 0.5~5.0 档位；×60 换算为 px/s（与旧版每 50ms speed*3px 等速），
  /// 实际滚动由页面内 rAF 逐帧执行，比 Timer + scrollBy 平滑得多
  void _startAutoScroll(double speed) {
    _autoScrolling = true;
    final px = (speed * 60).clamp(30.0, 480.0).toStringAsFixed(1);
    try {
      _webController?.runJavaScript('if(window.__autoStart)__autoStart($px)');
    } catch (_) {}
  }

  void _stopAutoScroll() {
    _autoScrolling = false;
    try {
      _webController?.runJavaScript('if(window.__autoStop)__autoStop()');
    } catch (_) {}
  }

  // ═══ JS 通道（Reader）═══

  void _onReaderMessage(JavaScriptMessage msg) {
    Object? data;
    try {
      data = jsonDecode(msg.message);
    } catch (_) {
      return;
    }
    if (data is! Map) return;
    switch (data['t']) {
      case 'progress':
        final p = (data['p'] as num?)?.round();
        if (p == null || p < -1 || p > 100) return;
        if (p != _readingPct && mounted) setState(() => _readingPct = p);
        break;
      case 'auto_touch': // 用户触摸屏幕 → 暂停自动滚动
      case 'auto_end': // 滚动到页面底部 → 停止
        if (!_autoScrolling) return;
        _stopAutoScroll();
        if (mounted) {
          setState(() {});
          if (data['t'] == 'auto_end') _snack('已到达页面底部');
        }
        break;
      case 'toc': // 页面解析出目录
        final list = data['items'];
        if (list is! List) return;
        final items = <TocItem>[];
        for (final it in list) {
          if (it is Map && it['id'] != null) {
            items.add(TocItem(
              level: (it['lvl'] as num?)?.toInt() ?? 2,
              text: (it['text'] ?? '').toString(),
              id: it['id'].toString(),
            ));
          }
        }
        if (mounted) setState(() => _toc = items);
        break;
      case 'tocActive': // 当前所在章节变化
        final idx = (data['idx'] as num?)?.toInt() ?? -1;
        if (idx != _tocActive.value) _tocActive.value = idx;
        break;
      case 'tts': // 离线朗读状态变化（绿豆 TTS）
        final st = LvdouTtsState.fromMap(data);
        if (st.status == 'done') {
          NativeReaderBridge.stopTtsAudio();
          _ttsState.value = const LvdouTtsState();
          if (_ttsSleepMinutes == -1) {
            _setTtsSleepTimer(0);
            if (mounted) _snack('本篇朗读完毕，已自动停止');
          } else if (PreferenceService.getTtsAutoNext()) {
            _handleTtsAutoNext();
          }
        } else {
          _ttsState.value = st;
          if (st.isPaused) {
            NativeReaderBridge.updateTtsMeta(
              title: widget.title,
              subtitle: st.preview,
              playing: false,
            );
          }
        }
        break;
      case 'tts_pcm': // 绿豆 TTS 合成的 PCM16 音频，交由原生 AudioTrack 后台播放
        final b64 = data['b64']?.toString() ?? '';
        final uid = (data['id'] as num?)?.toInt() ?? 0;
        final sr = (data['sr'] as num?)?.toInt() ?? 24000;
        final preview = data['p']?.toString() ?? '';
        if (b64.isNotEmpty) {
          try {
            final pcm = base64Decode(b64);
            NativeReaderBridge.playTtsPcm(
              pcm16: pcm,
              sampleRate: sr,
              title: widget.title,
              subtitle: preview,
              utteranceId: uid,
            );
          } catch (_) {}
        }
        break;
      case 'find': // 页内搜索结果计数
        final total = (data['total'] as num?)?.toInt() ?? 0;
        final cur = (data['current'] as num?)?.toInt() ?? 0;
        if (mounted) {
          setState(() {
            _findTotal = total;
            _findCurrent = cur;
          });
        }
        break;
      case 'lightbox': // 原生全屏图片灯箱
        final rawItems = data['items'];
        final idx = (data['index'] as num?)?.toInt() ?? 0;
        if (rawItems is List && rawItems.isNotEmpty && mounted) {
          final imgs = <LightboxImageItem>[
            for (final it in rawItems)
              if (it is Map && (it['src']?.toString().isNotEmpty ?? false))
                LightboxImageItem(
                  src: it['src'].toString(),
                  origSrc: (it['origSrc'] ?? '').toString(),
                  caption: (it['caption'] ?? '').toString(),
                ),
          ];
          if (imgs.isNotEmpty) {
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) =>
                    ImageLightboxPage(images: imgs, initialIndex: idx),
              ),
            );
          }
        }
        break;
      case 'hl_click': // 点击正文划线高亮 → 编辑/删除批注
        final id = data['id']?.toString() ?? '';
        if (id.isNotEmpty) _onHighlightTapped(id);
        break;
      case 'footnote': // 双主题注释弹窗
        final rep = FootnoteReport.tryParse(data);
        if (mounted) _footnote.value = rep;
        break;
      case 'footnote_clear':
        if (mounted && _footnote.value != null) _footnote.value = null;
        break;
    }
  }

  // ═══ 阅读位置 ═══

  void _startPositionTimer() {
    _stopPositionTimer();
    _positionTimer = Timer.periodic(const Duration(seconds: 3), (_) async {
      await _saveCurrentPosition();
    });
  }

  void _stopPositionTimer({bool saveFinal = false}) {
    _positionTimer?.cancel();
    _positionTimer = null;
    if (saveFinal) _saveCurrentPosition();
  }

  Future<void> _saveCurrentPosition() async {
    if (_webController == null || !_positionRestored) return;
    try {
      final result = await _webController!.runJavaScriptReturningResult(
          'window.scrollY || document.documentElement.scrollTop || 0');
      final scrollY = double.tryParse(result.toString()) ?? 0;
      await DatabaseHelper.saveReadingPosition(_cleanLink, scrollY);
    } catch (_) {}
  }

  Future<void> _restorePosition() async {
    if (_positionRestored || _webController == null) return;
    _positionRestored = true;
    try {
      final saved = await DatabaseHelper.getReadingPosition(_cleanLink);
      if (saved != null && saved > 0) {
        _pendingScrollY = saved;
        // 立即尝试 scrollTo — 页面可能已渲染完毕
        await _tryScrollNow(saved);
        // 让用户知道位置变化来自"继续阅读"而非页面 bug
        if (mounted && _readingPct > 0) {
          _snack('已恢复上次阅读位置 · $_readingPct%');
        } else if (mounted) {
          _snack('已恢复上次阅读位置');
        }
      }
    } catch (_) {}
    _startPositionTimer();
  }

  /// 立即尝试滚动，不等待 onPageFinished
  Future<void> _tryScrollNow(double y) async {
    if (_webController == null) return;
    try {
      await _webController!.runJavaScript('window.scrollTo(0, $y)');
    } catch (_) {}
  }

  // ═══ 目录 ═══

  Future<void> _showToc() async {
    if (_toc.length < 2) return;
    if (context.supportsSplitToc) {
      setState(() => _tocSidebarOpen = !_tocSidebarOpen);
      return;
    }
    final h = MediaQuery.sizeOf(context).height;
    await showAppGlassBottomSheet(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      constraints: BoxConstraints(
        maxHeight: h * (context.isCompactHeight ? 0.90 : 0.78),
      ),
      builder: (_) => ReadingTocSheet(
        docTitle: widget.title,
        items: _toc,
        activeIndex: _tocActive,
        readingPct: _readingPct,
        onSelect: (it) => _tocGo(it.id),
        onJumpTop: _jumpToTop,
        onJumpBottom: _jumpToBottom,
      ),
    );
  }

  void _tocGo(String id) {
    final c = _webController;
    if (c == null) return;
    // 与触摸暂停一致：手动跳转章节时先停自动滚动，避免 rAF 打断平滑动画
    if (_autoScrolling) {
      _stopAutoScroll();
      if (mounted) setState(() {});
    }
    try {
      c.runJavaScript('window.__tocGo && window.__tocGo(${jsonEncode(id)})');
    } catch (_) {}
  }

  // ═══ 离线朗读（绿豆 TTS） ═══

  Future<String> _ttsConfigJsonAsync() async => jsonEncode({
        'voice': PreferenceService.getTtsVoice(),
        'speed': PreferenceService.getTtsSpeed(),
        'pitchOffset': PreferenceService.getTtsPitch(),
        'nativeAudio': NativeReaderBridge.supportsNativeTtsAudio,
        'lexicon': await TtsLexiconStore.loadActiveRuntimeMaps(),
      });

  Future<void> _ttsTogglePlay() async {
    final c = _webController;
    if (c == null) return;
    final st = _ttsState.value;
    if (st.isPlaying) {
      NativeReaderBridge.pauseTtsAudio();
      try {
        await c.runJavaScript('window.__lvdou && window.__lvdou.pause()');
      } catch (_) {}
      return;
    }
    if (st.isPaused) {
      NativeReaderBridge.resumeTtsAudio();
      try {
        await c.runJavaScript('window.__lvdou && window.__lvdou.resume()');
      } catch (_) {}
      return;
    }
    // 首次或停止后重新开始：先确保本地 129 KB 模型服务已启动
    if (_autoScrolling) {
      _stopAutoScroll();
      if (mounted) setState(() {});
    }
    final baseUrl = await LocalTtsServer.instance.ensureBaseUrl();
    if (baseUrl == null) {
      _ttsState.value = const LvdouTtsState(
        status: 'error',
        error: '无法启动本地离线语音服务',
      );
      return;
    }
    try {
      await c.runJavaScript(
        'window.__lvdou && window.__lvdou.start(${jsonEncode(baseUrl)}, ${await _ttsConfigJsonAsync()})',
      );
    } catch (e) {
      _ttsState.value = LvdouTtsState(status: 'error', error: '启动朗读失败: $e');
    }
  }

  void _ttsPrev() {
    try {
      _webController?.runJavaScript('window.__lvdou && window.__lvdou.prev()');
    } catch (_) {}
  }

  void _ttsNext() {
    try {
      _webController?.runJavaScript('window.__lvdou && window.__lvdou.next()');
    } catch (_) {}
  }

  void _ttsStop({bool silent = false}) {
    NativeReaderBridge.stopTtsAudio();
    _ttsSleepTicker?.cancel();
    _ttsSleepEndAt = null;
    _ttsSleepMinutes = 0;
    if (mounted) _ttsSleepLabel.value = null;
    try {
      _webController?.runJavaScript('window.__lvdou && window.__lvdou.stop()');
    } catch (_) {}
    if (!silent && mounted) {
      _ttsState.value = const LvdouTtsState();
    }
  }

  Future<void> _ttsStartFromSnippet(String snippet) async {
    final c = _webController;
    if (c == null) return;
    if (_autoScrolling) {
      _stopAutoScroll();
      if (mounted) setState(() {});
    }
    final baseUrl = await LocalTtsServer.instance.ensureBaseUrl();
    if (baseUrl == null) {
      _snack('无法启动本地离线语音服务');
      return;
    }
    try {
      await c.runJavaScript(
        'window.__lvdou && window.__lvdou.startFromText(${jsonEncode(baseUrl)}, ${await _ttsConfigJsonAsync()}, ${jsonEncode(snippet)})',
      );
      _snack('已从选中段落开始离线朗读');
    } catch (e) {
      _snack('启动朗读失败: $e');
    }
  }

  void _setTtsSleepTimer(int minutes) {
    _ttsSleepTicker?.cancel();
    _ttsSleepMinutes = minutes;
    if (minutes == 0) {
      _ttsSleepEndAt = null;
      _ttsSleepLabel.value = null;
      return;
    }
    if (minutes == -1) {
      _ttsSleepEndAt = null;
      _ttsSleepLabel.value = '播完本篇后停止';
      return;
    }
    _ttsSleepEndAt = DateTime.now().add(Duration(minutes: minutes));
    void tick() {
      final end = _ttsSleepEndAt;
      if (end == null) return;
      final rem = end.difference(DateTime.now());
      if (rem.inSeconds <= 0) {
        _ttsStop();
        if (mounted) _snack('睡眠定时已到，已停止朗读');
        return;
      }
      final mm = rem.inMinutes.toString().padLeft(2, '0');
      final ss = (rem.inSeconds % 60).toString().padLeft(2, '0');
      _ttsSleepLabel.value = '$mm:$ss 后停止';
    }
    tick();
    _ttsSleepTicker = Timer.periodic(const Duration(seconds: 1), (_) => tick());
  }

  Future<void> _ttsUpdateConfig({String? voice, double? speed, double? pitch}) async {
    if (voice != null) PreferenceService.setTtsVoice(voice);
    if (speed != null) PreferenceService.setTtsSpeed(speed);
    if (pitch != null) PreferenceService.setTtsPitch(pitch);
    try {
      final cfg = await _ttsConfigJsonAsync();
      await _webController?.runJavaScript(
        'window.__lvdou && window.__lvdou.updateConfig($cfg)',
      );
    } catch (_) {}
  }

  Future<void> _openTtsLexicon() async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const TtsLexiconPage()),
    );
    await _ttsUpdateConfig();
  }

  Future<void> _showTtsSheet() async {
    final h = MediaQuery.sizeOf(context).height;
    await showAppGlassBottomSheet(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      constraints: BoxConstraints(
        maxHeight: h * (context.isCompactHeight ? 0.90 : 0.78),
      ),
      builder: (_) => ReadingTtsSheet(
        docTitle: widget.title,
        state: _ttsState,
        sleepCountdown: _ttsSleepLabel,
        initialSleepMinutes: _ttsSleepMinutes,
        initialVoice: PreferenceService.getTtsVoice(),
        initialSpeed: PreferenceService.getTtsSpeed(),
        initialPitch: PreferenceService.getTtsPitch(),
        onTogglePlay: _ttsTogglePlay,
        onPrev: _ttsPrev,
        onNext: _ttsNext,
        onStop: _ttsStop,
        onOpenLexicon: _openTtsLexicon,
        onSetSleepTimer: _setTtsSleepTimer,
        onConfigChanged: _ttsUpdateConfig,
      ),
    );
  }

  Widget _buildExitBtn() {
    return GestureDetector(
      onTap: () {
        PreferenceService.setFullScreen(false);
        setState(() {});
        _applySystemSettings();
      },
      child: Container(
        width: 36, height: 36,
        decoration: BoxDecoration(
          color: Colors.black26,
          shape: BoxShape.circle,
        ),
        child: const Icon(Icons.close, size: 18, color: Colors.white70),
      ),
    );
  }

  Widget _buildTocBtn() {
    return GestureDetector(
      onTap: _showToc,
      child: Container(
        width: 36, height: 36,
        decoration: const BoxDecoration(
          color: Colors.black26,
          shape: BoxShape.circle,
        ),
        child: const Icon(Icons.list_alt, size: 18, color: Colors.white70),
      ),
    );
  }

  // ═══ 阅读增强：划线批注 / 页内查找 / 折叠块 / 相邻条目 / 内链预览 ═══

  Future<void> _loadExtras() async {
    try {
      final hl = await DatabaseHelper.getHighlightsForLink(_cleanLink);
      final adj = await DatabaseHelper.getAdjacentScp(_cleanLink);
      if (!mounted) return;
      setState(() {
        _highlights = hl;
        _prevScp = adj.prev;
        _nextScp = adj.next;
      });
      await Future<void>.delayed(const Duration(milliseconds: 220));
      await _syncHighlightsToWebView();
    } catch (_) {}
  }

  Future<void> _syncHighlightsToWebView() async {
    final c = _webController;
    if (c == null) return;
    final payload = jsonEncode([
      for (final h in _highlights)
        {
          'id': h.id,
          'quote': h.quote,
          'color': h.colorKey,
          'hasNote': h.note.trim().isNotEmpty,
        },
    ]);
    try {
      await c.runJavaScript(
        'window.__readerExt && window.__readerExt.applyHighlights($payload)',
      );
    } catch (_) {}
  }

  Future<void> _openHighlightCreator(String quote) async {
    if (quote.trim().isEmpty) return;
    await showAppGlassBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => HighlightEditorSheet(
        quote: quote,
        onShareCard: () => _openQuoteCard(quote),
        onSave: (colorKey, note) async {
          final now = DateTime.now().millisecondsSinceEpoch;
          final h = ReadingHighlight(
            id: 'hl_$now',
            link: _cleanLink,
            title: widget.title,
            quote: quote.trim(),
            note: note,
            colorKey: colorKey,
            createdAt: now,
            updatedAt: now,
          );
          await DatabaseHelper.upsertHighlight(h);
          final updated = await DatabaseHelper.getHighlightsForLink(_cleanLink);
          if (!mounted) return;
          setState(() => _highlights = updated);
          await _syncHighlightsToWebView();
          _snack(note.isNotEmpty ? '已保存划线与批注' : '已添加正文划线高亮');
        },
      ),
    );
  }

  Future<void> _onHighlightTapped(String id) async {
    ReadingHighlight? target;
    for (final h in _highlights) {
      if (h.id == id) {
        target = h;
        break;
      }
    }
    if (target == null || !mounted) return;
    final h = target;
    await showAppGlassBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => HighlightEditorSheet(
        quote: h.quote,
        initialColorKey: h.colorKey,
        initialNote: h.note,
        isEditing: true,
        onShareCard: () => _openQuoteCard(h.quote),
        onDelete: () async {
          await DatabaseHelper.deleteHighlight(h.id);
          final updated = await DatabaseHelper.getHighlightsForLink(_cleanLink);
          if (!mounted) return;
          setState(() => _highlights = updated);
          await _syncHighlightsToWebView();
          _snack('已删除划线');
        },
        onSave: (colorKey, note) async {
          await DatabaseHelper.upsertHighlight(h.copyWith(
            colorKey: colorKey,
            note: note,
            updatedAt: DateTime.now().millisecondsSinceEpoch,
          ));
          final updated = await DatabaseHelper.getHighlightsForLink(_cleanLink);
          if (!mounted) return;
          setState(() => _highlights = updated);
          await _syncHighlightsToWebView();
          _snack('已更新划线批注');
        },
      ),
    );
  }

  Future<void> _showArticleHighlights() async {
    await showAppGlassBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => ArticleHighlightsSheet(
        highlights: _highlights,
        onJump: (h) {
          _webController?.runJavaScript(
            'window.__readerExt && window.__readerExt.jumpHighlight(${jsonEncode(h.id)})',
          );
        },
        onEdit: (h) => _onHighlightTapped(h.id),
        onDelete: (h) async {
          await DatabaseHelper.deleteHighlight(h.id);
          final updated = await DatabaseHelper.getHighlightsForLink(_cleanLink);
          if (!mounted) return;
          setState(() => _highlights = updated);
          await _syncHighlightsToWebView();
          _snack('已删除划线');
        },
        onShareCard: (h) => _openQuoteCard(h.quote),
      ),
    );
  }

  Future<void> _openQuoteCard(String quote) async {
    if (quote.trim().isEmpty || !mounted) return;
    await showAppGlassBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => QuoteCardSheet(
        quote: quote,
        sourceTitle: widget.title,
        sourceLink: _cleanLink,
      ),
    );
  }

  void _toggleFindBar() {
    setState(() {
      _findOpen = !_findOpen;
      if (!_findOpen) {
        _findCtrl.clear();
        _findCurrent = 0;
        _findTotal = 0;
        _webController?.runJavaScript(
          'window.__readerExt && window.__readerExt.findClear()',
        );
      }
    });
  }

  void _runFindInPage(String q) {
    _webController?.runJavaScript(
      'window.__readerExt && window.__readerExt.find(${jsonEncode(q)})',
    );
  }

  Future<void> _toggleAllCollapsibles() async {
    final next = !_allExpanded;
    setState(() => _allExpanded = next);
    try {
      final res = await _webController?.runJavaScriptReturningResult(
        'window.__readerExt ? window.__readerExt.toggleAllCollapsibles(${next ? 'true' : 'false'}) : 0',
      );
      final count = int.tryParse(res?.toString() ?? '0') ?? 0;
      if (count == 0) {
        _snack('本文没有可展开的折叠块');
      } else {
        _snack(next ? '已展开全部 $count 个折叠块' : '已收起全部 $count 个折叠块');
      }
    } catch (_) {}
  }

  Future<void> _showInternalLinkPreview(String targetLink, String targetTitle) async {
    final clean = targetLink.replaceFirst(RegExp(r'^/+'), '');
    final cached = await DatabaseHelper.getCachedPage(clean);
    String snippet = '';
    if (cached?.detail != null && cached!.detail!.isNotEmpty) {
      final plain = ArticleText.extract(cached.detail!).replaceAll(RegExp(r'\s+'), ' ').trim();
      snippet = plain.length > 160 ? '${plain.substring(0, 160)}…' : plain;
    }
    if (!mounted) return;
    final cs = Theme.of(context).colorScheme;
    await showAppGlassBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.link_rounded, size: 18, color: cs.primary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      targetTitle.isEmpty ? clean : targetTitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                        color: cs.onSurface,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  Text(
                    '/$clean',
                    style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                    decoration: BoxDecoration(
                      color: (cached != null ? Colors.green : cs.primary)
                          .withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      cached != null ? '已离线缓存' : '点击在线加载',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: cached != null ? Colors.green : cs.primary,
                      ),
                    ),
                  ),
                ],
              ),
              if (snippet.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(
                  snippet,
                  maxLines: 4,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13.5,
                    height: 1.5,
                    color: cs.onSurfaceVariant,
                  ),
                ),
              ],
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () async {
                        await DatabaseHelper.addRecord(clean, targetTitle, 1);
                        if (!ctx.mounted) return;
                        Navigator.pop(ctx);
                        _snack('已将「$targetTitle」加入稍后再看');
                      },
                      icon: const Icon(Icons.bookmark_add_outlined, size: 17),
                      label: const Text('稍后再看'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: () {
                        Navigator.pop(ctx);
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => DetailPage(
                              link: targetLink,
                              title: targetTitle,
                            ),
                          ),
                        );
                      },
                      icon: const Icon(Icons.menu_book_rounded, size: 17),
                      label: const Text('立即阅读'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _openAdjacentScp(ScpItemModel item) {
    Navigator.pushReplacement(
      context,
      MaterialPageRoute(
        builder: (_) => DetailPage(
          link: item.link,
          title: item.title,
          scpType: item.scpType,
        ),
      ),
    );
  }

  String _readingRemainingText() {
    if (_readingPct < 0 || _wordCount < 150) return '$_readingPct%';
    final totalMins = (_wordCount / 380).ceil().clamp(1, 999);
    final rem = (((100 - _readingPct) / 100.0) * totalMins).ceil();
    if (_readingPct >= 98 || rem <= 0) return '$_readingPct% · 即将读完';
    return '$_readingPct% · 约剩 $rem 分钟';
  }

  Widget _buildFindOverlay(BuildContext context, _ReadingPalette pal) {
    final cs = Theme.of(context).colorScheme;
    final topPad = MediaQuery.of(context).padding.top +
        (PreferenceService.getFullScreen() ? 8 : kToolbarHeight + 8);
    return Positioned(
      top: topPad,
      left: 12,
      right: 12,
      child: Material(
        elevation: 6,
        borderRadius: BorderRadius.circular(14),
        color: pal.isDarkTheme ? const Color(0xFF22242C) : cs.surface,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: pal.borderColor),
          ),
          child: Row(
            children: [
              Icon(Icons.search_rounded, size: 18, color: pal.fgColor.withValues(alpha: 0.7)),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: _findCtrl,
                  autofocus: true,
                  style: TextStyle(fontSize: 14, color: pal.fgColor),
                  decoration: InputDecoration(
                    hintText: '页内查找关键词…',
                    hintStyle: TextStyle(color: pal.fgColor.withValues(alpha: 0.45)),
                    border: InputBorder.none,
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(vertical: 6),
                  ),
                  onChanged: _runFindInPage,
                  onSubmitted: (_) => _webController?.runJavaScript(
                    'window.__readerExt && window.__readerExt.findNext()',
                  ),
                ),
              ),
              if (_findCtrl.text.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: Text(
                    _findTotal > 0 ? '$_findCurrent/$_findTotal' : '0/0',
                    style: TextStyle(
                      fontSize: 12,
                      color: pal.fgColor.withValues(alpha: 0.65),
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              IconButton(
                tooltip: '上一个',
                visualDensity: VisualDensity.compact,
                icon: Icon(Icons.keyboard_arrow_up_rounded, color: pal.fgColor),
                onPressed: _findTotal > 0
                    ? () => _webController?.runJavaScript(
                        'window.__readerExt && window.__readerExt.findPrev()')
                    : null,
              ),
              IconButton(
                tooltip: '下一个',
                visualDensity: VisualDensity.compact,
                icon: Icon(Icons.keyboard_arrow_down_rounded, color: pal.fgColor),
                onPressed: _findTotal > 0
                    ? () => _webController?.runJavaScript(
                        'window.__readerExt && window.__readerExt.findNext()')
                    : null,
              ),
              IconButton(
                tooltip: '关闭查找',
                visualDensity: VisualDensity.compact,
                icon: Icon(Icons.close_rounded, size: 18, color: pal.fgColor),
                onPressed: _toggleFindBar,
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ═══ 设置面板 ═══

  Future<void> _showSettings() async {
    _stopAutoScroll();

    final h = MediaQuery.sizeOf(context).height;
    await showAppGlassBottomSheet(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      constraints: BoxConstraints(
        maxHeight: h * (context.isCompactHeight ? 0.92 : 0.82),
      ),
      builder: (_) => ReadingSettingsPanel(
        onChanged: (SettingChange type) {
          setState(() {});
          _applySystemSettings();
          if (type == SettingChange.visual && _webController != null && _detailHtml != null) {
            // 视觉变更(字号/字体/行高/图片/简繁) → 重载 WebView
            _reloadWebViewWithPosition();
          } else if (type == SettingChange.toggle) {
            // 简单开关(自动滚动/常亮/全屏) → 直接控制，不重载
            if (PreferenceService.getAutoScroll()) {
              _startAutoScroll(PreferenceService.getAutoScrollSpeed());
            } else {
              _stopAutoScroll();
            }
          }
        },
      ),
    );

    // 关闭面板后，确保自动滚动状态与 preference 一致
    if (PreferenceService.getAutoScroll()) {
      _startAutoScroll(PreferenceService.getAutoScrollSpeed());
    } else {
      _stopAutoScroll();
    }
  }

  /// 保存当前位置 → 重建 WebView → 恢复位置
  Future<void> _reloadWebViewWithPosition() async {
    if (_webController == null || _detailHtml == null) return;
    double scrollY = 0;
    try {
      final result = await _webController!.runJavaScriptReturningResult(
          'window.scrollY || document.documentElement.scrollTop || 0');
      scrollY = double.tryParse(result.toString()) ?? 0;
    } catch (_) {}
    await DatabaseHelper.saveReadingPosition(_cleanLink, scrollY);
    _positionRestored = false;
    _pendingScrollY = scrollY; // onPageFinished 会在页面渲染后恢复
    await _initWebView();
    if (_webController != null) {
      _positionRestored = true;
      _startPositionTimer();
    }
    setState(() {});
  }

  // ═══ 操作 ═══

  Future<void> _toggleLike() async {
    await DatabaseHelper.setLike(_cleanLink, widget.title, !_isLiked);
    setState(() => _isLiked = !_isLiked);
    _snack(_isLiked ? '已收藏' : '已取消收藏');
  }

  Future<void> _markRead() async {
    if (_isRead) {
      await DatabaseHelper.setUnread(_cleanLink);
      setState(() => _isRead = false);
      _snack('已取消已读');
    } else {
      await DatabaseHelper.setHasRead(_cleanLink, widget.title);
      // 写入历史记录(replace覆盖待读记录，因link是主键)
      await DatabaseHelper.addRecord(_cleanLink, widget.title, SCPConstants.historyType);
      setState(() => _isRead = true);
      _snack('已标记为已读');
    }
  }

  Future<void> _checkLaterStatus() async {
    try {
      final records = await DatabaseHelper.getRecords(SCPConstants.laterType);
      _isInLater = records.any((r) => r.link == _cleanLink);
      _laterChecked = true;
      if (mounted) setState(() {});
    } catch (_) {}
  }

  Future<void> _toggleLater() async {
    if (!_laterChecked) await _checkLaterStatus();
    if (_isInLater) {
      await DatabaseHelper.removeRecord(_cleanLink, listType: SCPConstants.laterType);
      _isInLater = false;
      _snack('已移出待读列表');
    } else {
      await DatabaseHelper.addRecord(_cleanLink, widget.title, SCPConstants.laterType);
      _isInLater = true;
      _snack('已加入待读列表');
    }
    if (mounted) setState(() {});
  }

  /// 打开 AI 助手(上下文 = 当前文档纯文本,配色跟随阅读主题)
  void _openAiAssistant() {
    final html = _detailHtml;
    if (html == null || html.isEmpty) {
      _snack('内容尚未加载');
      return;
    }
    final pal = _ReadingPalette.of(
        PreferenceService.getReadingTheme(), Theme.of(context).brightness);
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => AiChatPage(
          docTitle: widget.title,
          articleText: ArticleText.extract(html),
          bg: pal.bgColor,
          fg: pal.fgColor,
          border: pal.borderColor,
          dark: pal.isDarkTheme,
        ),
      ),
    );
  }

  void _openInBrowser() async {
    final url = '${SCPConstants.scpSiteUrl}/$_cleanLink';
    if (await canLaunchUrl(Uri.parse(url))) {
      await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
    }
  }

  void _copyLink() {
    Clipboard.setData(ClipboardData(text: '${SCPConstants.scpSiteUrl}/$_cleanLink'));
    _snack('链接已复制');
  }
  void _snack(String m, {SnackBarAction? action}) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(m),
        action: action,
      ));

  // ═══ 框选菜单 ═══

  void _onSelectionMessage(JavaScriptMessage msg) {
    final r = SelectionReport.tryParse(msg.message);
    if (!mounted) return;
    final cur = _selection.value;
    if (r != null && r.show && r.move) {
      // 滚动/缩放跟随:只更新矩形,文本沿用当前选区;当前无选区则忽略
      if (cur != null) _selection.value = SelectionReport(show: true, text: cur.text, rect: r.rect);
      return;
    }
    _selection.value = (r != null && r.show) ? r : null;
  }

  void _dismissSelection() {
    _selection.value = null;
    try {
      _webController?.runJavaScript('window.__selClear && window.__selClear()');
    } catch (_) {}
  }

  List<SelectionAction> _selectionQuick() {
    final ai = AiSettingsStore.loadSync();
    final feats = ai.effectiveFeatures().map((f) => f.id).toSet();
    final hasAiFeat = feats.contains('translate') || feats.contains('explain');
    return [
      const SelectionAction('copy', '复制', Icons.copy_rounded),
      const SelectionAction('highlight', '划线批注', Icons.border_color_rounded,
          shortLabel: '划线'),
      const SelectionAction('favorite', '自由收藏', Icons.bookmark_add_outlined,
          shortLabel: '收藏'),
      if (feats.contains('translate'))
        const SelectionAction('ai_translate', 'AI 翻译', Icons.translate_rounded,
            shortLabel: '翻译', highlight: true),
      if (feats.contains('explain'))
        const SelectionAction('ai_explain', 'AI 解释', Icons.auto_awesome_rounded,
            shortLabel: '解释', highlight: true),
      if (!hasAiFeat && AiSettingsStore.available(ai))
        const SelectionAction('ai_ask', '问 AI', Icons.auto_awesome_rounded,
            shortLabel: '问AI', highlight: true),
      const SelectionAction('app_search', '应用内搜索', Icons.search_rounded,
          shortLabel: '搜索'),
    ];
  }

  List<SelectionAction> _selectionItems() {
    final ai = AiSettingsStore.loadSync();
    final feats = ai.effectiveFeatures().map((f) => f.id).toSet();
    final hasAiFeat = feats.contains('translate') || feats.contains('explain');
    final q = (_sel?.text ?? '')
        .trim()
        .replaceAll(RegExp(r'\s+'), ' ');
    final short = q.length <= 12 ? q : '${q.substring(0, 12)}…';
    return [
      const SelectionAction('tts_here', '从此处开始朗读', Icons.play_circle_outline_rounded, highlight: true),
      const SelectionAction('quote_card', '生成金句分享卡片', Icons.style_outlined),
      const SelectionAction('copy_quote', '带出处引用复制', Icons.format_quote_rounded),
      if (hasAiFeat && AiSettingsStore.available(ai))
        const SelectionAction('ai_ask', '针对选段向 AI 提问',
            Icons.chat_bubble_outline_rounded,
            highlight: true),
      SelectionAction('site_search', '站内搜索「$short」', Icons.travel_explore_rounded),
      SelectionAction('web_search', '网页搜索「$short」', Icons.language_rounded),
      const SelectionAction('t2s', '转为简体并复制', Icons.spellcheck_rounded),
      const SelectionAction('s2t', '转为繁体并复制', Icons.abc_rounded),
    ];
  }

  Future<void> _handleSelectionAction(SelectionAction a) async {
    final text = _sel?.text ?? '';
    _dismissSelection();
    switch (a.id) {
      case 'copy':
        await Clipboard.setData(ClipboardData(text: text));
        _snack('已复制选段');
      case 'highlight':
        await _openHighlightCreator(text);
      case 'tts_here':
        await _ttsStartFromSnippet(text);
      case 'quote_card':
        await _openQuoteCard(text);
      case 'copy_quote':
        await Clipboard.setData(
            ClipboardData(text: '「${text.trim()}」\n—— ${widget.title}'));
        _snack('已复制引用选段');
      case 'app_search':
        if (!mounted) return;
        Navigator.push(context,
            MaterialPageRoute(builder: (_) => SearchPage(initialKeyword: text)));
      case 'site_search':
        _launchExternal(
            'https://scp-wiki-cn.wikidot.com/search:site/q/${Uri.encodeComponent(text)}');
      case 'web_search':
        _launchExternal(
            'https://www.google.com/search?q=${Uri.encodeComponent(text)}');
      case 't2s':
        await _convertCopy(text, false);
      case 's2t':
        await _convertCopy(text, true);
      case 'favorite':
        final added = await PreferenceService.addFavorite(FavoriteEntry(
          id: 'f${DateTime.now().microsecondsSinceEpoch}',
          content: text,
          source: widget.title,
          link: '${SCPConstants.scpSiteUrl}/$_cleanLink',
          createdAt: DateTime.now().millisecondsSinceEpoch,
        ));
        _snack(added ? '已加入自由收藏' : '已收藏过该选段',
            action: SnackBarAction(
              label: '查看',
              onPressed: () {
                if (!mounted) return;
                Navigator.push(context,
                    MaterialPageRoute(builder: (_) => const FavoriteListPage()));
              },
            ));
      case 'ai_translate':
        _openSelectionAi(text, 'translate');
      case 'ai_explain':
        _openSelectionAi(text, 'explain');
      case 'ai_ask':
        _openSelectionAi(text, null);
    }
  }

  Future<void> _convertCopy(String text, bool toTraditional) async {
    await ChineseConverter.ensureLoaded();
    final out = toTraditional
        ? ChineseConverter.toTraditional(text)
        : ChineseConverter.toSimplified(text);
    await Clipboard.setData(ClipboardData(text: out));
    _snack(toTraditional ? '已转为繁体并复制' : '已转为简体并复制');
  }

  void _launchExternal(String url) async {
    final uri = Uri.parse(url);
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } else {
      _snack('无法打开链接');
    }
  }

  void _openSelectionAi(String text, String? featureId) {
    final pal = _ReadingPalette.of(
        PreferenceService.getReadingTheme(), Theme.of(context).brightness);
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => AiChatPage(
          docTitle: widget.title,
          articleText: text,
          autoRunFeatureId: featureId,
          isSelection: true,
          bg: pal.bgColor,
          fg: pal.fgColor,
          border: pal.borderColor,
          dark: pal.isDarkTheme,
        ),
      ),
    );
  }


  Future<void> _jumpToTop() async {
    if (_webController != null) {
      try {
        await _webController!.runJavaScript('window.scrollTo({top:0,behavior:"smooth"})');
      } catch (_) {
        await _webController!.scrollTo(0, 0);
      }
    }
  }

  Future<void> _jumpToBottom() async {
    if (_webController != null) {
      try {
        await _webController!.runJavaScript(
          'window.scrollTo({top:document.documentElement.scrollHeight,behavior:"smooth"})',
        );
      } catch (_) {}
    }
  }

  // ═══ 构建 ═══

  @override
  Widget build(BuildContext context) {
    final fullScreen = PreferenceService.getFullScreen();
    final readingTheme = PreferenceService.getReadingTheme();
    final glass = context.liquidGlass.enabled;
    final pal = _ReadingPalette.of(readingTheme, Theme.of(context).brightness);
    final useGlassChrome = glass && readingTheme == 0;
    return Scaffold(
      extendBodyBehindAppBar: glass && !fullScreen,
      extendBody: glass && !fullScreen,
      backgroundColor: useGlassChrome ? Colors.transparent : pal.bgColor,
      appBar: fullScreen ? null : AppGlassAppBar(
        backgroundColor: (glass || useGlassChrome) ? Colors.transparent : pal.bgColor,
        foregroundColor: pal.fgColor,
        title: glass
            ? _buildFloatingGlassTitle(context, pal)
            : Text(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          ValueListenableBuilder<LvdouTtsState>(
            valueListenable: _ttsState,
            builder: (_, s, __) => AppGlassIconButton(
              icon: Icon(
                s.isPlaying
                    ? Icons.graphic_eq_rounded
                    : (s.isActive ? Icons.pause_circle_outline_rounded : Icons.headphones_rounded),
                size: 20,
              ),
              tooltip: s.isActive ? '离线朗读控制' : '离线朗读（绿豆 TTS）',
              onPressed: _showTtsSheet,
            ),
          ),
          if (_toc.length >= 2)
            AppGlassIconButton(icon: const Icon(Icons.list_alt, size: 20), tooltip: '目录', onPressed: _showToc),
          if (AiSettingsStore.available(AiSettingsStore.loadSync()))
            AppGlassIconButton(icon: const Icon(Icons.auto_awesome, size: 20), tooltip: 'AI 助手', onPressed: _openAiAssistant),
          AppGlassIconButton(icon: const Icon(Icons.settings, size: 20), tooltip: '阅读设置', onPressed: _showSettings),
          AppGlassMenuButton(
            icon: Icons.more_vert,
            tooltip: '更多操作',
            onSelected: (v) {
              switch (v) {
                case 'find': _toggleFindBar(); break;
                case 'toggle_fold': _toggleAllCollapsibles(); break;
                case 'highlights': _showArticleHighlights(); break;
                case 'reading_list':
                  showAddToReadingListSheet(context, link: _cleanLink, title: widget.title);
                  break;
                case 'reveal_hidden':
                  _toggleRevealHidden();
                  break;
                case 'discussion':
                  _openDiscussionSheet();
                  break;
                case 'export_epub':
                  _exportSingleEpub();
                  break;
                case 'tts_queue':
                  _addCurrentToTtsQueue();
                  break;
                case 'prev_scp':
                  if (_prevScp != null) _openAdjacentScp(_prevScp!);
                  break;
                case 'next_scp':
                  if (_nextScp != null) _openAdjacentScp(_nextScp!);
                  break;
                case 'like': _toggleLike(); break;
                case 'later': _toggleLater(); break;
                case 'refresh':
                  setState(() { _loading = true; _detailHtml = null; _webController = null; });
                  _loadData();
                  break;
                case 'browser': _openInBrowser(); break;
                case 'copy': _copyLink(); break;
                case 'read': _markRead(); break;
              }
            },
            entries: [
              const AppGlassMenuEntry('find', '页内查找', icon: Icons.search_rounded),
              AppGlassMenuEntry(
                'toggle_fold',
                _allExpanded ? '收起全部折叠块' : '展开全部折叠块',
                icon: _allExpanded ? Icons.unfold_less_rounded : Icons.unfold_more_rounded,
              ),
              AppGlassMenuEntry(
                'highlights',
                _highlights.isEmpty ? '划线与批注' : '划线与批注 (${_highlights.length})',
                icon: Icons.border_color_outlined,
              ),
              const AppGlassMenuEntry('reading_list', '加入自定义书单',
                  icon: Icons.folder_special_outlined),
              AppGlassMenuEntry(
                'reveal_hidden',
                _revealHidden ? '关闭显影模式' : '显影模式（透视隐藏字）',
                icon: _revealHidden
                    ? Icons.visibility_off_outlined
                    : Icons.visibility_outlined,
              ),
              const AppGlassMenuEntry('discussion', '讨论区与作者自述',
                  icon: Icons.forum_outlined),
              const AppGlassMenuEntry('tts_queue', '加入听书连播队列',
                  icon: Icons.queue_music_rounded),
              const AppGlassMenuEntry('export_epub', '导出为 EPUB 电子书',
                  icon: Icons.menu_book_rounded),
              if (_prevScp != null)
                AppGlassMenuEntry('prev_scp', '上一篇 · ${_prevScp!.title}',
                    icon: Icons.chevron_left_rounded),
              if (_nextScp != null)
                AppGlassMenuEntry('next_scp', '下一篇 · ${_nextScp!.title}',
                    icon: Icons.chevron_right_rounded),
              const AppGlassMenuEntry.divider(),
              AppGlassMenuEntry('like', _isLiked ? '取消收藏' : '收藏',
                  icon: _isLiked ? Icons.favorite : Icons.favorite_border),
              AppGlassMenuEntry('later', _isInLater ? '移出待读' : '加入待读',
                  icon: Icons.bookmark_border),
              const AppGlassMenuEntry.divider(),
              AppGlassMenuEntry('refresh', '刷新', icon: Icons.refresh),
              AppGlassMenuEntry('browser', '浏览器打开', icon: Icons.open_in_browser),
              AppGlassMenuEntry('copy', '复制链接', icon: Icons.copy),
              if (!_isRead)
                AppGlassMenuEntry('read', '标记已读', icon: Icons.check_circle_outline),
              if (_isRead)
                AppGlassMenuEntry('read', '取消已读', icon: Icons.undo),
            ],
          ),
        ],
      ),
      body: _loading
          ? Center(
              child: AppGlassCircularProgressIndicator(
                color: Theme.of(context).brightness == Brightness.dark
                    ? Colors.white70 : null))
          : _detailHtml == null || _detailHtml!.isEmpty
              ? Center(child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.error_outline, size: 48,
                        color: Theme.of(context).brightness == Brightness.dark
                            ? Colors.white30 : Colors.grey),
                    const SizedBox(height: 16),
                    Text('无法加载内容',
                        style: TextStyle(color: Theme.of(context).brightness == Brightness.dark
                            ? Colors.white54 : Colors.grey.shade600)),
                    const SizedBox(height: 16),
                    Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                      AppGlassFilledButton(
                        label: '刷新',
                        icon: Icons.refresh,
                        onPressed: () {
                          setState(() { _loading = true; _detailHtml = null; });
                          _loadData();
                        },
                      ),
                      const SizedBox(width: 12),
                      AppGlassFilledButton(label: '在浏览器中打开', icon: Icons.public, onPressed: _openInBrowser),
                    ]),
                  ],
                ))
              : _webController != null
                  ? Row(children: [
                      Expanded(child: Stack(children: [
                      WebViewWidget(controller: _webController!),
                      ValueListenableBuilder<SelectionReport?>(
                        valueListenable: _selection,
                        builder: (context, sel, _) => SelectionMenuHost(
                          selection: sel,
                          bg: pal.bgColor,
                          fg: pal.fgColor,
                          border: pal.borderColor,
                          dark: pal.isDarkTheme,
                          quick: _selectionQuick(),
                          items: _selectionItems(),
                          onAction: _handleSelectionAction,
                        ),
                      ),
                      ValueListenableBuilder<FootnoteReport?>(
                        valueListenable: _footnote,
                        builder: (context, fn, _) => FootnotePopupHost(
                          report: fn,
                          bg: pal.bgColor,
                          fg: pal.fgColor,
                          border: pal.borderColor,
                          dark: pal.isDarkTheme,
                          onDismiss: () => _footnote.value = null,
                          onCopy: (txt) async {
                            await Clipboard.setData(ClipboardData(text: txt));
                            _footnote.value = null;
                            _snack('已复制注释内容');
                          },
                        ),
                      ),
                      if (_offsets.length >= 2)
                        Positioned(
                          left: 12,
                          right: 12,
                          bottom: 12,
                          child: _buildOffsetBar(context, pal),
                        ),
                      if (_readingPct > 0)
                        Positioned(
                          bottom: MediaQuery.of(context).padding.bottom +
                              (glass && !fullScreen
                                  ? (context.isCompactHeight ? 68 : 78)
                                  : 14),
                          right: 16,
                          child: IgnorePointer(
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                              decoration: BoxDecoration(
                                color: (pal.isDarkTheme ? Colors.white : Colors.black)
                                    .withValues(alpha: pal.isDarkTheme ? 0.14 : 0.48),
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                _readingRemainingText(),
                                style: const TextStyle(
                                  fontSize: 11,
                                  color: Colors.white,
                                  fontWeight: FontWeight.w600,
                                  fontFeatures: [FontFeature.tabularFigures()],
                                ),
                              ),
                            ),
                          ),
                        ),
                      if (PreferenceService.getFullScreen())
                        Positioned(
                          top: MediaQuery.of(context).padding.top + 8,
                          right: 12,
                          child: _buildExitBtn(),
                        ),
                      if (PreferenceService.getFullScreen() && _toc.length >= 2)
                        Positioned(
                          top: MediaQuery.of(context).padding.top + 8,
                          right: 56,
                          child: _buildTocBtn(),
                        ),
                      if (_findOpen) _buildFindOverlay(context, pal),
                    ])),
                      if (context.supportsSplitToc && _tocSidebarOpen && _toc.length >= 2) ...[
                        VerticalDivider(width: 0.5, thickness: 0.5, color: pal.borderColor),
                        SizedBox(
                          width: 312,
                          child: ColoredBox(
                            color: context.liquidGlass.enabled
                                ? Colors.transparent
                                : pal.bgColor,
                            child: ReadingTocSheet(
                              docTitle: widget.title,
                              items: _toc,
                              activeIndex: _tocActive,
                              readingPct: _readingPct,
                              embedded: true,
                              onClose: () => setState(() => _tocSidebarOpen = false),
                              onSelect: (it) => _tocGo(it.id),
                              onJumpTop: _jumpToTop,
                              onJumpBottom: _jumpToBottom,
                            ),
                          ),
                        ),
                      ],
                    ])
                  : const Center(child: Text('加载中...')),
      bottomNavigationBar: fullScreen ? null : _buildBottomBar(context),
    );
  }

  /// 液态玻璃模式下的悬浮标题胶囊：确保正文滚过顶栏时标题依然清晰可读
  Widget _buildFloatingGlassTitle(BuildContext context, _ReadingPalette pal) {
    final isDark = pal.isDarkTheme;
    final settings = isDark
        ? const lg.LiquidGlassSettings(
            glassColor: Color(0x521A1C24),
            blur: 14.0,
            frost: 5.0,
            frostOpacity: 0.38,
            saturation: 1.45,
            thickness: 22.0,
            rimLight: 0.80,
            rimShade: 0.22,
            shadowElevation: 0.0,
          )
        : const lg.LiquidGlassSettings(
            glassColor: Color(0x58F6F8FC),
            blur: 14.0,
            frost: 4.5,
            frostOpacity: 0.34,
            saturation: 1.70,
            thickness: 22.0,
            rimLight: 1.0,
            rimShade: 0.26,
            shadowElevation: 0.0,
          );
    return RepaintBoundary(
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: isDark ? 0.34 : 0.08),
              blurRadius: 14,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(20),
          child: lg.GlassContainer(
            useOwnLayer: true,
            settings: settings,
            shape: const lg.LiquidRoundedSuperellipse(borderRadius: 20),
            quality: lg.GlassQuality.minimal,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: Colors.white.withValues(alpha: isDark ? 0.22 : 0.78),
                  width: 0.8,
                ),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                child: Text(
                  widget.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: pal.fgColor,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildBottomBar(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final glass = context.liquidGlass.enabled;
    final pal = _ReadingPalette.of(PreferenceService.getReadingTheme(), Theme.of(context).brightness);
    if (glass) {
      final compactH = context.isCompactHeight;
      final pillDark = pal.isDarkTheme;
      final pillSettings = pillDark
          ? const lg.LiquidGlassSettings(
              glassColor: Color(0x5E1A1C24),
              blur: 16.0,
              frost: 6.0,
              frostOpacity: 0.42,
              saturation: 1.50,
              thickness: 26.0,
              rimLight: 0.85,
              rimShade: 0.24,
              shadowElevation: 0.0,
            )
          : const lg.LiquidGlassSettings(
              glassColor: Color(0x5CF6F8FC),
              blur: 16.0,
              frost: 5.5,
              frostOpacity: 0.38,
              saturation: 1.80,
              thickness: 26.0,
              rimLight: 1.0,
              rimShade: 0.28,
              shadowElevation: 0.0,
            );
      final accent = context.liquidGlass.tokens.accent;
      return SafeArea(
        top: false,
        child: Padding(
          padding: EdgeInsets.fromLTRB(16, 0, 16, compactH ? 6 : 12),
          child: Center(
            heightFactor: 1.0,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: RepaintBoundary(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(30),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: pillDark ? 0.44 : 0.14),
                        blurRadius: 24,
                        spreadRadius: -2,
                        offset: const Offset(0, 10),
                      ),
                    ],
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(30),
                    child: lg.GlassContainer(
                      useOwnLayer: true,
                      settings: pillSettings,
                      shape: const lg.LiquidRoundedSuperellipse(borderRadius: 30),
                      quality: lg.GlassQuality.minimal,
                      padding: EdgeInsets.zero,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(30),
                          gradient: LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: [
                              Colors.white.withValues(alpha: pillDark ? 0.14 : 0.44),
                              Colors.white.withValues(alpha: pillDark ? 0.03 : 0.10),
                              Colors.white.withValues(alpha: pillDark ? 0.08 : 0.24),
                            ],
                          ),
                          border: Border.all(
                            color: Colors.white.withValues(alpha: pillDark ? 0.24 : 0.85),
                            width: 1.0,
                          ),
                        ),
                        child: Padding(
                          padding: EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: compactH ? 3 : 5,
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceAround,
                            children: [
                              _floatingPillBtn(
                                _isLiked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                                _isLiked ? Colors.redAccent : pal.fgColor,
                                '收藏',
                                _toggleLike,
                              ),
                              _floatingPillBtn(
                                _isInLater ? Icons.bookmark_rounded : Icons.bookmark_border_rounded,
                                _isInLater ? accent : pal.fgColor,
                                '待读',
                                _toggleLater,
                              ),
                              InkWell(
                                borderRadius: BorderRadius.circular(20),
                                onTap: _markRead,
                                child: Container(
                                  height: 36,
                                  padding: const EdgeInsets.symmetric(horizontal: 12),
                                  decoration: BoxDecoration(
                                    color: (_isRead ? accent : pal.fgColor)
                                        .withValues(alpha: _isRead ? 0.16 : (pillDark ? 0.10 : 0.06)),
                                    borderRadius: BorderRadius.circular(20),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        _isRead ? Icons.undo_rounded : Icons.check_circle_outline_rounded,
                                        size: 17,
                                        color: _isRead ? accent : pal.fgColor,
                                      ),
                                      const SizedBox(width: 5),
                                      Text(
                                        _isRead ? '取消已读' : '已读',
                                        maxLines: 1,
                                        softWrap: false,
                                        style: TextStyle(
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w600,
                                          color: _isRead ? accent : pal.fgColor,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              _floatingPillBtn(Icons.vertical_align_top_rounded, pal.fgColor, '顶部', _jumpToTop),
                              _floatingPillBtn(Icons.tune_rounded, pal.fgColor, '设置', _showSettings),
                              if (_autoScrolling)
                                _floatingPillBtn(Icons.pause_rounded, Colors.orange, '暂停', () {
                                  _stopAutoScroll();
                                  setState(() {});
                                }),
                              if (!_autoScrolling && PreferenceService.getAutoScroll())
                                _floatingPillBtn(Icons.play_arrow_rounded, Colors.green, '自动滚动', () {
                                  _startAutoScroll(PreferenceService.getAutoScrollSpeed());
                                  setState(() {});
                                }),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }
    return Container(
      decoration: BoxDecoration(
        color: pal.bgColor,
        border: Border(top: BorderSide(color: pal.borderColor)),
      ),
      child: SafeArea(
        child: Center(
          heightFactor: 1.0,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: 8,
                vertical: context.isCompactHeight ? 0 : 2,
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              _btn(Icons.favorite_outlined, _isLiked ? Colors.red : null, '收藏', _toggleLike),
              _btn(Icons.bookmark_border, null, '待读', _toggleLater),
              if (!_isRead)
                TextButton.icon(
                    icon: const Icon(Icons.check_circle_outline, size: 18),
                    label: Text('已读', style: TextStyle(fontSize: 12, color: isDark ? Colors.white70 : null)),
                    onPressed: _markRead),
              if (_isRead)
                TextButton.icon(
                    icon: const Icon(Icons.undo, size: 18),
                    label: Text('取消已读', style: TextStyle(fontSize: 12, color: isDark ? Colors.white70 : null)),
                    onPressed: _markRead),
              _btn(Icons.vertical_align_top, null, '顶部', _jumpToTop),
              _btn(Icons.settings, null, '设置', _showSettings),
              if (_autoScrolling)
                _btn(Icons.pause, Colors.orange, '暂停', () { _stopAutoScroll(); setState(() {}); }),
              if (!_autoScrolling && PreferenceService.getAutoScroll())
                _btn(Icons.play_arrow, Colors.green, '自动滚动', () { _startAutoScroll(PreferenceService.getAutoScrollSpeed()); setState(() {}); }),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _floatingPillBtn(IconData icon, Color color, String tooltip, VoidCallback onTap) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        borderRadius: BorderRadius.circular(22),
        onTap: () {
          HapticFeedback.selectionClick();
          onTap();
        },
        child: SizedBox(
          width: 40,
          height: 40,
          child: Icon(icon, size: 20, color: color),
        ),
      ),
    );
  }

  Widget _btn(IconData icon, Color? color, String tooltip, VoidCallback onTap) {
    return AppGlassIconButton(
      icon: Icon(icon, size: 20, color: color),
      onPressed: onTap, tooltip: tooltip,
      constraints: const BoxConstraints(minWidth: 36, minHeight: 36), padding: EdgeInsets.zero,
    );
  }

  void _syncVolumeKeyPaging() {
    final enabled = PreferenceService.getVolumeKeyPaging();
    NativeReaderBridge.setVolumeKeyPaging(
      enabled: enabled,
      onPage: (isDown) {
        if (!mounted) return;
        final c = _webController;
        if (c == null) return;
        try {
          c.runJavaScript(
            'window.__readerExt && window.__readerExt.pageScrollBy(${isDown ? 1 : -1})',
          );
        } catch (_) {}
      },
    );
  }

  Future<void> _toggleRevealHidden() async {
    final c = _webController;
    if (c == null) return;
    final next = !_revealHidden;
    setState(() => _revealHidden = next);
    try {
      final res = await c.runJavaScriptReturningResult(
        'window.__readerExt ? window.__readerExt.revealHiddenText(${next ? 'true' : 'false'}) : 0',
      );
      final count = int.tryParse(res.toString().replaceAll('"', '')) ?? 0;
      if (mounted) {
        _snack(next
            ? (count > 0 ? '已显影 $count 处隐藏文本' : '当前文档未检测到隐藏文本')
            : '已关闭显影模式');
      }
    } catch (_) {}
  }

  void _openDiscussionSheet() {
    DiscussionSheet.show(
      context,
      pagePath: _cleanLink,
      articleTitle: widget.title.isNotEmpty ? widget.title : _cleanLink,
      knownThreadUrl: _discussionThreadUrl,
    );
  }

  Future<void> _exportSingleEpub() async {
    final html = _detailHtml ?? '';
    if (html.trim().isEmpty) {
      _snack('当前正文尚未加载完成');
      return;
    }
    final title = widget.title.isNotEmpty ? widget.title : _cleanLink;
    final saved = await EpubExportService.exportAndSave(
      bookTitle: title,
      chapters: [
        EpubChapter(
          title: title,
          rawHtml: html,
          sourceLink: '${SCPConstants.scpSiteUrl}/$_cleanLink',
        ),
      ],
    );
    if (mounted && saved != null) {
      _snack('已导出 EPUB 电子书');
    }
  }

  Future<void> _addCurrentToTtsQueue() async {
    await TtsQueueStore.instance.enqueue(TtsQueueItem(
      link: widget.link,
      title: widget.title.isNotEmpty ? widget.title : widget.link,
      scpType: widget.scpType ?? 0,
    ));
    if (mounted) _snack('已加入听书连播队列');
  }

  Future<void> _handleTtsAutoNext() async {
    final queued = await TtsQueueStore.instance.popNext(widget.link);
    final nextLink = queued?.link ?? _nextScp?.link;
    final nextTitle = queued?.title ?? _nextScp?.title;
    if (nextLink == null || nextLink.isEmpty || !mounted) return;
    _snack('即将自动连播：${nextTitle ?? nextLink}');
    await Future.delayed(const Duration(milliseconds: 500));
    if (!mounted) return;
    Navigator.pushReplacement(
      context,
      MaterialPageRoute(
        builder: (_) => DetailPage(
          link: nextLink,
          title: (nextTitle ?? nextLink),
          scpType: queued?.scpType ?? _nextScp?.scpType,
          autoStartTts: true,
        ),
      ),
    );
  }

  void _detectOffsetsAndDiscussion() {
    final html = _detailHtml ?? '';
    if (html.isEmpty) return;
    final clean = _cleanLink;
    final curMatch = RegExp(r'^(.+?)/offset/(\d+)$').firstMatch(clean);
    final basePath = curMatch != null ? curMatch.group(1)! : clean;
    final curOff = curMatch != null ? (int.tryParse(curMatch.group(2)!) ?? 0) : 0;

    final found = <int>{0, curOff};
    final escapedBase = RegExp.escape(basePath);
    final re = RegExp(
      '(?:$escapedBase)?/offset/(\d+)',
      caseSensitive: false,
    );
    for (final m in re.allMatches(html)) {
      final n = int.tryParse(m.group(1) ?? '');
      if (n != null && n >= 0 && n <= 30) found.add(n);
    }
    final sorted = found.toList()..sort();

    final discMatch = RegExp('href=["\']([^"\']*?/forum/t-[^"\']+)["\']')
        .firstMatch(html);
    final threadUrl = discMatch?.group(1);

    if (mounted) {
      setState(() {
        _baseOffsetPath = basePath;
        _currentOffset = curOff;
        _offsets = sorted.length >= 2 ? sorted : [];
        if (threadUrl != null && threadUrl.isNotEmpty) {
          _discussionThreadUrl = threadUrl;
        }
      });
    }
  }

  Widget _buildOffsetBar(BuildContext context, _ReadingPalette pal) {
    final glass = AppTheme.isLiquidGlass;
    final content = SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.only(right: 6, left: 4),
            child: Text(
              '迭代',
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: pal.fgColor.withValues(alpha: 0.65),
              ),
            ),
          ),
          for (final off in _offsets)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: off == _currentOffset
                    ? null
                    : () {
                        final target =
                            off == 0 ? _baseOffsetPath : '$_baseOffsetPath/offset/$off';
                        Navigator.pushReplacement(
                          context,
                          MaterialPageRoute(
                            builder: (_) => DetailPage(
                              link: target,
                              title: widget.title,
                              scpType: widget.scpType,
                              index: widget.index,
                            ),
                          ),
                        );
                      },
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: off == _currentOffset
                        ? Theme.of(context).colorScheme.primary
                        : pal.fgColor.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Text(
                    '第 ${off + 1} 迭代',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: off == _currentOffset
                          ? FontWeight.w600
                          : FontWeight.normal,
                      color: off == _currentOffset
                          ? Theme.of(context).colorScheme.onPrimary
                          : pal.fgColor,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );

    if (glass) {
      return Center(
        child: lg.GlassContainer(
          useOwnLayer: true,
          shape: const lg.LiquidRoundedSuperellipse(borderRadius: 18),
          child: content,
        ),
      );
    }

    return Center(
      child: Material(
        elevation: 4,
        borderRadius: BorderRadius.circular(18),
        color: pal.bgColor,
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: pal.borderColor),
          ),
          child: content,
        ),
      ),
    );
  }

}

/// 阅读主题调色板 — WebView 内容与 Flutter 外壳（背景/AppBar/底栏/浮窗）共用，
/// 避免 sepia/纯黑等阅读主题下页面四周仍是系统主题颜色的割裂感
class _ReadingPalette {
  final bool isDarkTheme;
  // WebView CSS 用
  final String bgHex, textHex, linkHex, blockBgHex, blockBorderHex, secHex, headingHex, codeBgHex;
  // 脚注弹窗（此前硬编码深色，浅色主题下突兀）
  final String fnBgHex, fnTextHex, fnBorderHex;
  // Flutter 外壳用
  final Color bgColor, fgColor, borderColor;

  const _ReadingPalette({
    required this.isDarkTheme,
    required this.bgHex,
    required this.textHex,
    required this.linkHex,
    required this.blockBgHex,
    required this.blockBorderHex,
    required this.secHex,
    required this.headingHex,
    required this.codeBgHex,
    required this.fnBgHex,
    required this.fnTextHex,
    required this.fnBorderHex,
    required this.bgColor,
    required this.fgColor,
    required this.borderColor,
  });

  /// [rt] 阅读主题 (0=auto 1=light 2=sepia 3=dark 4=pure_dark)
  static _ReadingPalette of(int rt, Brightness systemBrightness) {
    final useSepia = rt == 2;
    final useDark = rt == 3 || rt == 4 || (rt == 0 && systemBrightness == Brightness.dark);
    final usePureDark = rt == 4;
    if (useSepia) {
      return const _ReadingPalette(
        isDarkTheme: false,
        bgHex: '#f5eedd', textHex: '#5b4636', linkHex: '#8b6914',
        blockBgHex: '#ede4c8', blockBorderHex: '#d8cdb0',
        secHex: '#8a7a6a', headingHex: '#3d2e1e', codeBgHex: '#e8dfc4',
        fnBgHex: '#fbf6ea', fnTextHex: '#5b4636', fnBorderHex: '#d8cdb0',
        bgColor: Color(0xFFF5EEDD), fgColor: Color(0xFF5B4636), borderColor: Color(0xFFD8CDB0),
      );
    }
    if (useDark) {
      return _ReadingPalette(
        isDarkTheme: true,
        bgHex: usePureDark ? '#000000' : '#16162a',
        textHex: '#d4d4d8', linkHex: '#7ec8f0',
        blockBgHex: usePureDark ? '#1a1a1a' : '#22223a',
        blockBorderHex: usePureDark ? '#2a2a2a' : '#3a3a52',
        secHex: '#9898b0', headingHex: '#e8e8ee',
        codeBgHex: usePureDark ? '#252525' : '#2e2e48',
        fnBgHex: usePureDark ? '#1f1f1f' : '#26263e',
        fnTextHex: '#e4e4e8',
        fnBorderHex: usePureDark ? '#333333' : '#3a3a52',
        bgColor: usePureDark ? const Color(0xFF000000) : const Color(0xFF16162A),
        fgColor: const Color(0xFFD4D4D8),
        borderColor: usePureDark ? const Color(0xFF2A2A2A) : const Color(0xFF3A3A52),
      );
    }
    return const _ReadingPalette(
      isDarkTheme: false,
      bgHex: '#ffffff', textHex: '#333333', linkHex: '#1565c0',
      blockBgHex: '#f5f5f7', blockBorderHex: '#e0e0e0',
      secHex: '#888', headingHex: '#222', codeBgHex: '#eef0f4',
      fnBgHex: '#ffffff', fnTextHex: '#333333', fnBorderHex: '#c9c9c9',
      bgColor: Colors.white, fgColor: Color(0xFF333333), borderColor: Color(0xFFE0E0E0),
    );
  }

}
