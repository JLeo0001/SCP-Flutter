import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import '../../core/services/native_reader_bridge.dart';

class LightboxImageItem {
  final String src;
  final String origSrc;
  final String caption;

  const LightboxImageItem({
    required this.src,
    this.origSrc = '',
    this.caption = '',
  });

  String get saveUrl => origSrc.isNotEmpty ? origSrc : src;
}

/// 原生全屏图片灯箱：支持多图左右滑动、双指缩放、双击放大、代理失败自动回退原图与保存至相册
class ImageLightboxPage extends StatefulWidget {
  final List<LightboxImageItem> images;
  final int initialIndex;

  const ImageLightboxPage({
    super.key,
    required this.images,
    this.initialIndex = 0,
  });

  @override
  State<ImageLightboxPage> createState() => _ImageLightboxPageState();
}

class _ImageLightboxPageState extends State<ImageLightboxPage> {
  late final PageController _pageCtrl;
  late int _index;
  bool _saving = false;
  bool _showChrome = true;
  final Map<int, TransformationController> _zoomCtrls = {};
  final Set<int> _useOrigFallback = {};

  @override
  void initState() {
    super.initState();
    _index = widget.initialIndex.clamp(0, widget.images.length - 1);
    _pageCtrl = PageController(initialPage: _index);
  }

  @override
  void dispose() {
    _pageCtrl.dispose();
    for (final c in _zoomCtrls.values) {
      c.dispose();
    }
    super.dispose();
  }

  TransformationController _ctrlFor(int i) =>
      _zoomCtrls.putIfAbsent(i, () => TransformationController());

  void _toggleDoubleTapZoom(int i) {
    final c = _ctrlFor(i);
    final zoomed = c.value.getMaxScaleOnAxis() > 1.2;
    c.value = zoomed ? Matrix4.identity() : Matrix4.diagonal3Values(2.4, 2.4, 1);
  }

  Future<void> _saveCurrentImage() async {
    if (_saving || widget.images.isEmpty) return;
    setState(() => _saving = true);
    try {
      final item = widget.images[_index];
      final candidates = <String>[
        item.saveUrl,
        if (item.src != item.saveUrl) item.src,
      ];
      Uint8List? bytes;
      String ext = 'png';
      String mime = 'image/png';
      Object? lastErr;

      for (final src in candidates) {
        try {
          if (src.startsWith('data:')) {
            final comma = src.indexOf(',');
            if (comma < 0) throw Exception('无效的 Data URI 图片');
            final meta = src.substring(5, comma);
            if (meta.contains('jpeg') || meta.contains('jpg')) {
              ext = 'jpg';
              mime = 'image/jpeg';
            } else if (meta.contains('webp')) {
              ext = 'webp';
              mime = 'image/webp';
            }
            bytes = base64Decode(src.substring(comma + 1));
            break;
          } else {
            final resp = await http.get(
              Uri.parse(src),
              headers: const {
                'User-Agent':
                    'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 Chrome/126.0 Mobile Safari/537.36',
              },
            );
            if (resp.statusCode != 200 || resp.bodyBytes.isEmpty) {
              throw Exception('HTTP ${resp.statusCode}');
            }
            bytes = resp.bodyBytes;
            final ct = resp.headers['content-type']?.toLowerCase() ?? '';
            if (ct.contains('jpeg') ||
                src.toLowerCase().endsWith('.jpg') ||
                src.toLowerCase().endsWith('.jpeg')) {
              ext = 'jpg';
              mime = 'image/jpeg';
            } else if (ct.contains('webp') ||
                src.toLowerCase().endsWith('.webp')) {
              ext = 'webp';
              mime = 'image/webp';
            } else if (ct.contains('gif') ||
                src.toLowerCase().endsWith('.gif')) {
              ext = 'gif';
              mime = 'image/gif';
            }
            break;
          }
        } catch (e) {
          lastErr = e;
        }
      }
      if (bytes == null) {
        throw Exception(lastErr ?? '下载失败');
      }

      final fileName = 'scp_img_${DateTime.now().millisecondsSinceEpoch}.$ext';
      final saved = await NativeReaderBridge.saveImageToGallery(
        bytes,
        fileName: fileName,
        mimeType: mime,
      );
      HapticFeedback.mediumImpact();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('已保存图片至相册：$saved'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('保存失败：$e'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _buildImage(int i) {
    final item = widget.images[i];
    final useOrig = _useOrigFallback.contains(i) && item.origSrc.isNotEmpty;
    final url = useOrig ? item.origSrc : item.src;
    if (url.startsWith('data:')) {
      try {
        final comma = url.indexOf(',');
        final bytes = base64Decode(url.substring(comma + 1));
        return Image.memory(bytes, fit: BoxFit.contain);
      } catch (_) {
        return const Icon(Icons.broken_image_outlined,
            color: Colors.white54, size: 48);
      }
    }
    return Image.network(
      url,
      fit: BoxFit.contain,
      loadingBuilder: (_, child, prog) {
        if (prog == null) return child;
        return const Center(
          child: SizedBox(
            width: 28,
            height: 28,
            child: CircularProgressIndicator(
              strokeWidth: 2.2,
              color: Colors.white70,
            ),
          ),
        );
      },
      errorBuilder: (_, __, ___) {
        if (!useOrig && item.origSrc.isNotEmpty && item.origSrc != item.src) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && !_useOrigFallback.contains(i)) {
              setState(() => _useOrigFallback.add(i));
            }
          });
          return const Center(
            child: SizedBox(
              width: 28,
              height: 28,
              child: CircularProgressIndicator(
                strokeWidth: 2.2,
                color: Colors.white70,
              ),
            ),
          );
        }
        return const Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.broken_image_outlined,
                  color: Colors.white54, size: 44),
              SizedBox(height: 8),
              Text('图片加载失败', style: TextStyle(color: Colors.white70)),
            ],
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final cur = widget.images[_index];
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          PageView.builder(
            controller: _pageCtrl,
            itemCount: widget.images.length,
            onPageChanged: (i) => setState(() => _index = i),
            itemBuilder: (_, i) {
              return GestureDetector(
                onTap: () => setState(() => _showChrome = !_showChrome),
                onDoubleTap: () => _toggleDoubleTapZoom(i),
                child: InteractiveViewer(
                  transformationController: _ctrlFor(i),
                  minScale: 0.8,
                  maxScale: 5.0,
                  child: Center(child: _buildImage(i)),
                ),
              );
            },
          ),
          if (_showChrome)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: Container(
                padding: EdgeInsets.fromLTRB(
                    8, MediaQuery.of(context).padding.top + 6, 8, 12),
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Colors.black87, Colors.transparent],
                  ),
                ),
                child: Row(
                  children: [
                    IconButton(
                      icon: const Icon(Icons.close_rounded, color: Colors.white),
                      tooltip: '关闭',
                      onPressed: () => Navigator.pop(context),
                    ),
                    const Spacer(),
                    if (widget.images.length > 1)
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          '${_index + 1} / ${widget.images.length}',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    const Spacer(),
                    IconButton(
                      tooltip: '保存到相册',
                      onPressed: _saving ? null : _saveCurrentImage,
                      icon: _saving
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Icon(Icons.download_rounded,
                              color: Colors.white),
                    ),
                  ],
                ),
              ),
            ),
          if (_showChrome && cur.caption.trim().isNotEmpty)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: Container(
                padding: EdgeInsets.fromLTRB(
                    18, 18, 18, MediaQuery.of(context).padding.bottom + 16),
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.bottomCenter,
                    end: Alignment.topCenter,
                    colors: [Colors.black87, Colors.transparent],
                  ),
                ),
                child: Text(
                  cur.caption.trim(),
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 13.5,
                    height: 1.45,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
