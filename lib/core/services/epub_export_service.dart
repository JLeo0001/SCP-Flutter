import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// 待导出章节模型
class EpubChapter {
  final String title;
  final String rawHtml;
  final String sourceLink;

  const EpubChapter({
    required this.title,
    required this.rawHtml,
    this.sourceLink = '',
  });
}

/// 纯 Dart EPUB 3.0 电子书导出服务（零额外三方依赖）
///
/// 生成标准 EPUB 3.0 ZIP 容器：
/// - 首条目为无压缩 `mimetype` (`application/epub+zip`)
/// - `META-INF/container.xml`
/// - `OEBPS/content.opf`、`OEBPS/toc.ncx`、`OEBPS/nav.xhtml`、`OEBPS/style.css`
/// - 清洗后的规范 XHTML 章节文件（保留段落、标题、引用块、表格与折叠块内容）
class EpubExportService {
  EpubExportService._();

  /// 构建 EPUB 字节流
  static Uint8List buildEpubBytes({
    required String bookTitle,
    required List<EpubChapter> chapters,
    String author = 'SCP 基金会中文分部',
  }) {
    final safeBookTitle = _escXml(bookTitle.trim().isEmpty ? 'SCP 文档合集' : bookTitle.trim());
    final uid = 'urn:uuid:scp-flutter-${DateTime.now().millisecondsSinceEpoch}';
    final modified = '${DateTime.now().toUtc().toIso8601String().split('.').first}Z';

    final entries = <_ZipEntry>[];

    // 1. mimetype 必须为首个条目且不压缩 (STORED)
    entries.add(_ZipEntry.stored(
      'mimetype',
      utf8.encode('application/epub+zip'),
    ));

    // 2. META-INF/container.xml
    entries.add(_ZipEntry.deflated(
      'META-INF/container.xml',
      utf8.encode('''<?xml version="1.0" encoding="UTF-8"?>
<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
  <rootfiles>
    <rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/>
  </rootfiles>
</container>
'''),
    ));

    // 3. OEBPS/style.css
    entries.add(_ZipEntry.deflated(
      'OEBPS/style.css',
      utf8.encode('''body { font-family: serif; line-height: 1.75; margin: 1.2em; color: #1a1a1a; }
h1 { font-size: 1.45em; border-bottom: 1px solid #ccc; padding-bottom: 0.35em; margin-bottom: 0.9em; }
h2 { font-size: 1.2em; margin-top: 1.3em; }
h3 { font-size: 1.08em; margin-top: 1.1em; }
p { margin: 0.65em 0; text-indent: 0; }
blockquote { margin: 0.9em 0; padding: 0.6em 1em; border-left: 3px solid #888; background: #f5f5f5; }
hr { border: 0; border-top: 1px solid #ccc; margin: 1.2em 0; }
.meta { font-size: 0.85em; color: #666; margin-bottom: 1.2em; }
'''),
    ));

    final manifestBuf = StringBuffer();
    final spineBuf = StringBuffer();
    final navBuf = StringBuffer();
    final ncxBuf = StringBuffer();

    for (var i = 0; i < chapters.length; i++) {
      final ch = chapters[i];
      final idx = (i + 1).toString().padLeft(3, '0');
      final fileName = 'chap_$idx.xhtml';
      final chTitle = _escXml(ch.title.trim().isEmpty ? '章节 ${i + 1}' : ch.title.trim());
      final xhtmlBody = _htmlToSafeXhtml(ch.rawHtml);

      final xhtml = '''<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE html>
<html xmlns="http://www.w3.org/1999/xhtml" xml:lang="zh-CN">
<head>
  <meta charset="utf-8"/>
  <title>$chTitle</title>
  <link rel="stylesheet" type="text/css" href="style.css"/>
</head>
<body>
  <h1>$chTitle</h1>
  ${ch.sourceLink.isNotEmpty ? '<p class="meta">来源：${_escXml(ch.sourceLink)}</p>' : ''}
  $xhtmlBody
</body>
</html>
''';
      entries.add(_ZipEntry.deflated('OEBPS/$fileName', utf8.encode(xhtml)));

      manifestBuf.writeln(
        '    <item id="ch_$idx" href="$fileName" media-type="application/xhtml+xml"/>',
      );
      spineBuf.writeln('    <itemref idref="ch_$idx"/>');
      navBuf.writeln('      <li><a href="$fileName">$chTitle</a></li>');
      ncxBuf.writeln('''    <navPoint id="navPoint-${i + 1}" playOrder="${i + 1}">
      <navLabel><text>$chTitle</text></navLabel>
      <content src="$fileName"/>
    </navPoint>''');
    }

    // 4. OEBPS/nav.xhtml
    entries.add(_ZipEntry.deflated(
      'OEBPS/nav.xhtml',
      utf8.encode('''<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE html>
<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops" xml:lang="zh-CN">
<head>
  <meta charset="utf-8"/>
  <title>目录</title>
  <link rel="stylesheet" type="text/css" href="style.css"/>
</head>
<body>
  <nav epub:type="toc" id="toc">
    <h1>$safeBookTitle</h1>
    <ol>
$navBuf    </ol>
  </nav>
</body>
</html>
'''),
    ));

    // 5. OEBPS/toc.ncx
    entries.add(_ZipEntry.deflated(
      'OEBPS/toc.ncx',
      utf8.encode('''<?xml version="1.0" encoding="UTF-8"?>
<ncx xmlns="http://www.daisy.org/z3986/2005/ncx/" version="2005-1">
  <head>
    <meta name="dtb:uid" content="$uid"/>
    <meta name="dtb:depth" content="1"/>
  </head>
  <docTitle><text>$safeBookTitle</text></docTitle>
  <navMap>
$ncxBuf  </navMap>
</ncx>
'''),
    ));

    // 6. OEBPS/content.opf
    entries.add(_ZipEntry.deflated(
      'OEBPS/content.opf',
      utf8.encode('''<?xml version="1.0" encoding="UTF-8"?>
<package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="pub-id" xml:lang="zh-CN">
  <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
    <dc:identifier id="pub-id">$uid</dc:identifier>
    <dc:title>$safeBookTitle</dc:title>
    <dc:creator>${_escXml(author)}</dc:creator>
    <dc:language>zh-CN</dc:language>
    <meta property="dcterms:modified">$modified</meta>
  </metadata>
  <manifest>
    <item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>
    <item id="ncx" href="toc.ncx" media-type="application/x-dtbncx+xml"/>
    <item id="css" href="style.css" media-type="text/css"/>
$manifestBuf  </manifest>
  <spine toc="ncx">
$spineBuf  </spine>
</package>
'''),
    ));

    return _encodeZip(entries);
  }

  /// 导出并保存 EPUB 文件，返回最终保存路径（用户取消时返回 null）
  static Future<String?> exportAndSave({
    required String bookTitle,
    required List<EpubChapter> chapters,
  }) async {
    if (chapters.isEmpty) return null;
    final bytes = buildEpubBytes(bookTitle: bookTitle, chapters: chapters);
    final safeName = bookTitle
        .replaceAll(RegExp(r'[\\/:*?"<>|\r\n]'), '_')
        .trim();
    final fileName =
        '${safeName.isEmpty ? "scp_export" : safeName}.epub';

    try {
      final saved = await FilePicker.platform.saveFile(
        dialogTitle: '保存 EPUB 电子书',
        fileName: fileName,
        bytes: bytes,
      );
      if (saved != null && saved.isNotEmpty) {
        // 某些桌面平台 saveFile 仅返回路径不自动写入 bytes
        final f = File(saved);
        if (!f.existsSync() || f.lengthSync() == 0) {
          await f.writeAsBytes(bytes, flush: true);
        }
        return saved;
      }
      return null;
    } catch (_) {
      // 回退到应用文档目录
      final dir = await getApplicationDocumentsDirectory();
      final outDir = Directory(p.join(dir.path, 'SCP_EPUB'));
      if (!outDir.existsSync()) await outDir.create(recursive: true);
      final outFile = File(p.join(outDir.path, fileName));
      await outFile.writeAsBytes(bytes, flush: true);
      return outFile.path;
    }
  }

  /// 将任意 Wikidot HTML 清洗为严格合法的 XHTML 片段
  static String _htmlToSafeXhtml(String rawHtml) {
    final doc = html_parser.parse(rawHtml);
    doc
        .querySelectorAll(
          'script, style, iframe, .page-rate-widget-box, .creditRate, #toc',
        )
        .forEach((e) => e.remove());

    final root = doc.body;
    if (root == null) return '<p>（暂无正文）</p>';

    final out = StringBuffer();
    void walk(dom.Node node) {
      if (node is dom.Text) {
        final t = node.text;
        if (t.trim().isNotEmpty) {
          out.write(_escXml(t));
        }
        return;
      }
      if (node is! dom.Element) return;
      final tag = node.localName?.toLowerCase() ?? '';
      switch (tag) {
        case 'h1':
        case 'h2':
        case 'h3':
        case 'h4':
        case 'p':
        case 'blockquote':
        case 'ul':
        case 'ol':
        case 'li':
        case 'strong':
        case 'b':
        case 'em':
        case 'i':
        case 'del':
        case 's':
        case 'sup':
        case 'sub':
        case 'code':
        case 'pre':
          final outTag = tag == 'h1' ? 'h2' : tag;
          out.write('<$outTag>');
          for (final c in node.nodes) {
            walk(c);
          }
          out.write('</$outTag>');
        case 'br':
          out.write('<br/>');
        case 'hr':
          out.write('<hr/>');
        case 'div':
        case 'section':
        case 'article':
        case 'table':
        case 'tbody':
        case 'thead':
        case 'tr':
        case 'td':
        case 'th':
          final isBlockText = node.children.isEmpty && node.text.trim().isNotEmpty;
          if (isBlockText) {
            out.write('<p>${_escXml(node.text.trim())}</p>');
          } else {
            for (final c in node.nodes) {
              walk(c);
            }
          }
        default:
          for (final c in node.nodes) {
            walk(c);
          }
      }
    }

    for (final c in root.nodes) {
      walk(c);
    }
    final result = out.toString().trim();
    if (result.isEmpty) {
      final plain = root.text.trim();
      if (plain.isEmpty) return '<p>（暂无正文）</p>';
      return plain
          .split(RegExp(r'\n+'))
          .where((l) => l.trim().isNotEmpty)
          .map((l) => '<p>${_escXml(l.trim())}</p>')
          .join('\n');
    }
    return result;
  }

  static String _escXml(String s) => s
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;')
      .replaceAll("'", '&apos;');

  // ── 极简标准 ZIP 编码器（支持 STORED & DEFLATED）──
  static Uint8List _encodeZip(List<_ZipEntry> entries) {
    final out = BytesBuilder(copy: false);
    final central = BytesBuilder(copy: false);
    var offset = 0;

    for (final e in entries) {
      final nameBytes = utf8.encode(e.name);
      final crc = _crc32(e.rawData);
      final compData = e.method == 8
          ? Uint8List.fromList(ZLibCodec(raw: true, level: 6).encode(e.rawData))
          : e.rawData;

      // Local file header
      final lh = ByteData(30);
      lh.setUint32(0, 0x04034b50, Endian.little);
      lh.setUint16(4, 20, Endian.little);
      lh.setUint16(6, 0x0800, Endian.little); // UTF-8 flag
      lh.setUint16(8, e.method, Endian.little);
      lh.setUint16(10, 0, Endian.little);
      lh.setUint16(12, 0, Endian.little);
      lh.setUint32(14, crc, Endian.little);
      lh.setUint32(18, compData.length, Endian.little);
      lh.setUint32(22, e.rawData.length, Endian.little);
      lh.setUint16(26, nameBytes.length, Endian.little);
      lh.setUint16(28, 0, Endian.little);

      out.add(lh.buffer.asUint8List());
      out.add(nameBytes);
      out.add(compData);

      // Central directory header
      final ch = ByteData(46);
      ch.setUint32(0, 0x02014b50, Endian.little);
      ch.setUint16(4, 20, Endian.little);
      ch.setUint16(6, 20, Endian.little);
      ch.setUint16(8, 0x0800, Endian.little);
      ch.setUint16(10, e.method, Endian.little);
      ch.setUint16(12, 0, Endian.little);
      ch.setUint16(14, 0, Endian.little);
      ch.setUint32(16, crc, Endian.little);
      ch.setUint32(20, compData.length, Endian.little);
      ch.setUint32(24, e.rawData.length, Endian.little);
      ch.setUint16(28, nameBytes.length, Endian.little);
      ch.setUint16(30, 0, Endian.little);
      ch.setUint16(32, 0, Endian.little);
      ch.setUint16(34, 0, Endian.little);
      ch.setUint16(36, 0, Endian.little);
      ch.setUint32(38, 0, Endian.little);
      ch.setUint32(42, offset, Endian.little);

      central.add(ch.buffer.asUint8List());
      central.add(nameBytes);

      offset += 30 + nameBytes.length + compData.length;
    }

    final centralBytes = central.toBytes();
    out.add(centralBytes);

    // End of central directory
    final eocd = ByteData(22);
    eocd.setUint32(0, 0x06054b50, Endian.little);
    eocd.setUint16(4, 0, Endian.little);
    eocd.setUint16(6, 0, Endian.little);
    eocd.setUint16(8, entries.length, Endian.little);
    eocd.setUint16(10, entries.length, Endian.little);
    eocd.setUint32(12, centralBytes.length, Endian.little);
    eocd.setUint32(16, offset, Endian.little);
    eocd.setUint16(20, 0, Endian.little);
    out.add(eocd.buffer.asUint8List());

    return out.toBytes();
  }

  static final List<int> _crcTable = List<int>.generate(256, (n) {
    var c = n;
    for (var k = 0; k < 8; k++) {
      c = (c & 1) != 0 ? (0xedb88320 ^ (c >>> 1)) : (c >>> 1);
    }
    return c;
  });

  static int _crc32(List<int> data) {
    var c = 0xffffffff;
    for (final b in data) {
      c = _crcTable[(c ^ b) & 0xff] ^ (c >>> 8);
    }
    return (c ^ 0xffffffff) & 0xffffffff;
  }
}

class _ZipEntry {
  final String name;
  final Uint8List rawData;
  final int method; // 0 = STORED, 8 = DEFLATED

  _ZipEntry.stored(this.name, List<int> data)
      : rawData = Uint8List.fromList(data),
        method = 0;

  _ZipEntry.deflated(this.name, List<int> data)
      : rawData = Uint8List.fromList(data),
        method = 8;
}
