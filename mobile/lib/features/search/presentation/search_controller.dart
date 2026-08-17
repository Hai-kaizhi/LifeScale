import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/search_service.dart';
import '../../../core/providers.dart';

/// 搜索状态。
enum SearchStatus { idle, searching, ready, rebuilding, error }

class SearchState {
  const SearchState({
    this.status = SearchStatus.idle,
    this.keyword = '',
    this.results = const [],
    this.indexReady = true,
    this.message,
    this.error,
  });

  final SearchStatus status;
  final String keyword;
  final List<SearchHit> results;
  final bool indexReady; // false 时提示重建（R118-4）
  final String? message;
  final String? error;

  SearchState copyWith({
    SearchStatus? status,
    String? keyword,
    List<SearchHit>? results,
    bool? indexReady,
    String? message,
    bool clearMessage = false,
    String? error,
    bool clearError = false,
  }) {
    return SearchState(
      status: status ?? this.status,
      keyword: keyword ?? this.keyword,
      results: results ?? this.results,
      indexReady: indexReady ?? this.indexReady,
      message: clearMessage ? null : (message ?? this.message),
      error: clearError ? null : (error ?? this.error),
    );
  }
}

/// 搜索控制器（R-118 全文搜索）。
class SearchController extends StateNotifier<SearchState> {
  SearchController(this._service) : super(const SearchState());

  final SearchService _service;

  /// 检查索引状态（R118-4）。首次访问触发内存索引构建。
  Future<void> checkIndex() async {
    await _service.ensureReady();
    state = state.copyWith(indexReady: _service.hasIndex());
  }

  /// 执行搜索（R118-3 带片段与来源标注）。
  Future<void> search(String keyword) async {
    final trimmed = keyword.trim();
    if (trimmed.isEmpty) {
      state = state.copyWith(
        status: SearchStatus.idle,
        keyword: '',
        results: const [],
      );
      return;
    }
    state = state.copyWith(status: SearchStatus.searching, keyword: trimmed);
    try {
      final results = await _service.search(trimmed);
      state = state.copyWith(status: SearchStatus.ready, results: results);
    } catch (e) {
      state = state.copyWith(status: SearchStatus.error, error: '搜索失败：$e');
    }
  }

  /// 触发索引重建（R118-4/R118-5 旧索引持续服务到新索引可用）。
  Future<void> rebuildIndex() async {
    state = state.copyWith(status: SearchStatus.rebuilding);
    try {
      final count = await _service.rebuildIndex();
      state = state.copyWith(
        status: SearchStatus.idle,
        indexReady: true,
        message: '索引已重建（$count 篇文档）',
      );
    } catch (e) {
      state = state.copyWith(status: SearchStatus.error, error: '重建失败：$e');
    }
  }

  void clearMessage() {
    state = state.copyWith(clearMessage: true, clearError: true);
  }
}

final searchServiceProvider = Provider<SearchService>((ref) {
  final cache = ref.watch(derivativeCacheProvider).asData?.value;
  return SearchService(cache: cache);
});

final searchControllerProvider =
    StateNotifierProvider<SearchController, SearchState>((ref) {
      final service = ref.watch(searchServiceProvider);
      return SearchController(service);
    });
