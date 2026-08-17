import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/theme_providers.dart';
import '../../../shared/widgets/app_widgets.dart';
import '../data/search_service.dart';
import 'search_controller.dart';

/// 搜索页（R-118 全文搜索）。
///
/// 输入框 + 结果列表（带命中片段与来源标注）；索引损坏横幅 + 重建入口；零结果空态。
class SearchPage extends ConsumerStatefulWidget {
  const SearchPage({super.key});

  @override
  ConsumerState<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends ConsumerState<SearchPage> {
  final _ctrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ref.read(searchControllerProvider.notifier).checkIndex();
    });
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = ref.watch(currentTokensProvider);
    final state = ref.watch(searchControllerProvider);

    ref.listen(searchControllerProvider, (_, next) {
      if (next.message != null && next.message!.isNotEmpty) {
        ScaffoldMessenger.of(context)
          ..clearSnackBars()
          ..showSnackBar(SnackBar(content: Text(next.message!)));
        ref.read(searchControllerProvider.notifier).clearMessage();
      }
    });

    return Scaffold(
      backgroundColor: const Color(0xFFFAFAF7),
      appBar: AppBar(
        backgroundColor: const Color(0xFFFAFAF7),
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          color: tokens.text,
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: TextField(
          controller: _ctrl,
          autofocus: true,
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(
            hintText: '搜索笔记、记录、报告',
            border: InputBorder.none,
            suffixIcon: _ctrl.text.isNotEmpty
                ? IconButton(
                    icon: const Icon(Icons.clear, size: 18),
                    onPressed: () {
                      _ctrl.clear();
                      ref.read(searchControllerProvider.notifier).search('');
                    },
                  )
                : null,
          ),
          onSubmitted: (v) =>
              ref.read(searchControllerProvider.notifier).search(v),
          onChanged: (v) => setState(() {}),
        ),
      ),
      body: Column(
        children: [
          if (!state.indexReady)
            HintBanner(
              tokens: tokens,
              icon: Icons.warning_amber_outlined,
              text: '搜索索引需要重建，已为你准备入口；期间可直接浏览仓库。',
              color: tokens.warning,
            ),
          if (state.status == SearchStatus.rebuilding)
            HintBanner(
              tokens: tokens,
              icon: Icons.hourglass_top,
              text: '索引正在重建，当前结果可能不完整，稍后可重试。',
              color: tokens.info,
            ),
          Expanded(child: _body(state, tokens)),
        ],
      ),
    );
  }

  Widget _body(SearchState state, ToneTokens tokens) {
    if (state.keyword.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.search, color: tokens.muted, size: 48),
            const SizedBox(height: 12),
            Text(
              '输入关键词搜索全部 Markdown',
              style: TextStyle(color: tokens.muted, fontSize: 14),
            ),
            if (!state.indexReady) ...[
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: () =>
                    ref.read(searchControllerProvider.notifier).rebuildIndex(),
                icon: const Icon(Icons.refresh, size: 18),
                label: const Text('重建索引'),
              ),
            ],
          ],
        ),
      );
    }
    if (state.status == SearchStatus.searching) {
      return Center(child: CircularProgressIndicator(color: tokens.primary));
    }
    if (state.results.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.search_off, color: tokens.muted, size: 48),
            const SizedBox(height: 12),
            Text(
              '未找到相关内容，可换个关键词试试',
              style: TextStyle(color: tokens.muted, fontSize: 14),
            ),
          ],
        ),
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(18, 4, 18, 18),
      itemCount: state.results.length,
      itemBuilder: (context, i) {
        final hit = state.results[i];
        return _ResultCard(
          tokens: tokens,
          hit: hit,
          keyword: state.keyword,
          onTap: () => context.push(
            '/notes/editor?path=${Uri.encodeComponent(hit.relativePath)}',
          ),
        );
      },
    );
  }
}

class _ResultCard extends StatelessWidget {
  const _ResultCard({
    required this.tokens,
    required this.hit,
    required this.keyword,
    required this.onTap,
  });
  final ToneTokens tokens;
  final SearchHit hit;
  final String keyword;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: GlassPanel(
        tokens: tokens,
        child: ListTile(
          onTap: onTap,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 12,
            vertical: 4,
          ),
          title: Text(
            SearchService.displayName(hit.relativePath),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: tokens.text,
              fontSize: 15,
              fontWeight: FontWeight.w800,
            ),
          ),
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(height: 2),
              Text(
                SearchService.parentDisplay(hit.relativePath),
                style: TextStyle(color: tokens.muted, fontSize: 11),
              ),
              const SizedBox(height: 4),
              _highlightedSnippet(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _highlightedSnippet() {
    // 简单关键词高亮：把片段按关键词切分，命中段染色。
    final snippet = hit.snippet;
    final lower = snippet.toLowerCase();
    final kwLower = keyword.toLowerCase();
    final idx = lower.indexOf(kwLower);
    if (idx < 0) {
      return Text(
        snippet,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontSize: 12),
      );
    }
    final before = snippet.substring(0, idx);
    final match = snippet.substring(idx, idx + keyword.length);
    final after = snippet.substring(idx + keyword.length);
    return RichText(
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      text: TextSpan(
        style: TextStyle(fontSize: 12, color: tokens.muted),
        children: [
          TextSpan(text: before),
          TextSpan(
            text: match,
            style: TextStyle(
              color: tokens.primary,
              fontWeight: FontWeight.w800,
            ),
          ),
          TextSpan(text: after),
        ],
      ),
    );
  }
}
