import 'advanced_filter_page.dart';
import 'package:flutter/material.dart';
import 'tag_detail_page.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/hig_layout.dart';
import '../../core/theme/liquid_glass.dart';

/// 标签搜索页面 — HIG 居中可读布局 + 全液态玻璃覆盖
class TagCloudPage extends StatefulWidget {
  const TagCloudPage({super.key});

  @override
  State<TagCloudPage> createState() => _TagCloudPageState();
}

class _TagCloudPageState extends State<TagCloudPage> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final tag = _controller.text.trim();
    if (tag.isEmpty) return;
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => TagDetailPage(tag: tag)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppGlassAppBar(
        title: const Text('标签搜索'),
        actions: [
          IconButton(
            tooltip: '多标签组合筛选',
            icon: const Icon(Icons.filter_alt_outlined),
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const AdvancedFilterPage()),
              );
            },
          ),
        ],
      ),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: HigContentContainer(
            maxWidth: 480,
            padding: EdgeInsets.zero,
            child: GlassCard(
              margin: EdgeInsets.zero,
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.label_outline,
                      size: 56,
                      color: cs.primary.withValues(alpha: 0.75),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      '输入标签名称查看关联页面',
                      style: TextStyle(
                        fontSize: HIG.callout,
                        fontWeight: FontWeight.w500,
                        color: cs.onSurface,
                      ),
                    ),
                    const SizedBox(height: 20),
                    AppGlassTextField(
                      controller: _controller,
                      decoration: InputDecoration(
                        hintText: '例如: keter、euclid、tale',
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                        prefixIcon: const Icon(Icons.search),
                      ),
                      onSubmitted: (_) => _submit(),
                    ),
                    const SizedBox(height: 16),
                    AppGlassTonalButton(
                      label: '搜索标签',
                      icon: Icons.search,
                      onPressed: _submit,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
