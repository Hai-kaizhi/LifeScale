import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:lifescale_mobile/core/contract/fingerprint.dart';
import 'package:lifescale_mobile/core/operation/repository_read_port.dart';
import 'package:lifescale_mobile/core/storage/app_paths.dart';
import 'package:lifescale_mobile/core/storage/derivative_cache.dart';
import 'package:path/path.dart' as p;

import '../domain/export_models.dart';

enum CacheRebuildPhase {
  idle,
  scanning,
  building,
  completed,
  cancelled,
  failed,
}

class CacheRebuildState {
  const CacheRebuildState({
    this.phase = CacheRebuildPhase.idle,
    this.processed = 0,
    this.total = 0,
    this.abnormalFiles = const [],
    this.message,
  });

  final CacheRebuildPhase phase;
  final int processed;
  final int total;
  final List<String> abnormalFiles;
  final String? message;
  double get progress => total == 0 ? 0 : processed / total;
  bool get running =>
      phase == CacheRebuildPhase.scanning ||
      phase == CacheRebuildPhase.building;
}

class CacheRebuildService {
  CacheRebuildService(this._cache, this._reader);

  final DerivativeCache _cache;
  final RepositoryReadPort _reader;
  final _states = StreamController<CacheRebuildState>.broadcast();
  CacheRebuildState _state = const CacheRebuildState();
  Future<CacheRebuildState>? _running;
  CancellationToken? _token;

  Stream<CacheRebuildState> get states => _states.stream;
  CacheRebuildState get state => _state;

  Future<CacheRebuildState> rebuild() {
    return _running ??= _run().whenComplete(() => _running = null);
  }

  void cancel() => _token?.cancel();

  Future<CacheRebuildState> _run() async {
    _token = CancellationToken();
    int? generation;
    final abnormal = <String>[];
    try {
      _emit(const CacheRebuildState(phase: CacheRebuildPhase.scanning));
      final entries = (await _reader.listFiles())
          .where((entry) => entry.relativePath.toLowerCase().endsWith('.md'))
          .toList();
      _token!.throwIfCancelled();
      generation = await _cache.beginGeneration();
      for (var i = 0; i < entries.length; i++) {
        final entry = entries[i];
        _token!.throwIfCancelled();
        try {
          final file = File(AppPaths.resolveVaultPath(entry.relativePath));
          final stat = await file.stat(); // Tier 1: mtime
          final bytes = await file.readAsBytes();
          final hash = fnv1a64Hex(bytes); // Tier 2: hash
          final content = utf8.decode(
            bytes,
            allowMalformed: false,
          ); // Tier 3: parse
          await _cache.putGenerationDocument(
            generation: generation,
            relativePath: entry.relativePath,
            title: _titleOf(entry.relativePath, content),
            content: content,
            mtimeMillis: stat.modified.millisecondsSinceEpoch,
            contentHash: hash,
            projections: _projections(entry.relativePath, content),
          );
        } catch (_) {
          abnormal.add(entry.relativePath);
        }
        _emit(
          CacheRebuildState(
            phase: CacheRebuildPhase.building,
            processed: i + 1,
            total: entries.length,
            abnormalFiles: List.unmodifiable(abnormal),
          ),
        );
      }
      _token!.throwIfCancelled();
      await _cache.activateGeneration(
        generation,
        fileCount: entries.length - abnormal.length,
        errorCount: abnormal.length,
      );
      generation = null;
      return _emit(
        CacheRebuildState(
          phase: CacheRebuildPhase.completed,
          processed: entries.length,
          total: entries.length,
          abnormalFiles: List.unmodifiable(abnormal),
          message: abnormal.isEmpty
              ? '缓存重建完成（${entries.length} 篇文档）'
              : '缓存重建完成，${abnormal.length} 个异常文件已跳过',
        ),
      );
    } on OperationCancelledException {
      if (generation != null) await _cache.abandonGeneration(generation);
      return _emit(
        CacheRebuildState(
          phase: CacheRebuildPhase.cancelled,
          abnormalFiles: List.unmodifiable(abnormal),
          message: '已取消，继续使用原有缓存',
        ),
      );
    } catch (error) {
      if (generation != null) await _cache.abandonGeneration(generation);
      return _emit(
        CacheRebuildState(
          phase: CacheRebuildPhase.failed,
          abnormalFiles: List.unmodifiable(abnormal),
          message: '重建失败，已保留原有缓存：$error',
        ),
      );
    } finally {
      _token = null;
    }
  }

  CacheRebuildState _emit(CacheRebuildState value) {
    _state = value;
    _states.add(value);
    return value;
  }

  String _titleOf(String path, String content) {
    for (final line in content.split('\n')) {
      final match = RegExp(r'^#\s+(.+)$').firstMatch(line.trim());
      if (match != null) return match.group(1)!.trim();
    }
    return p.posix.basenameWithoutExtension(path);
  }

  Iterable<CacheProjection> _projections(String path, String content) sync* {
    final occurrences = <String, int>{};
    for (final line in content.split('\n')) {
      final match = RegExp(
        r'^\s*[-*+]\s+(?:\[[ xX]\]\s*)?(.+)$',
      ).firstMatch(line);
      if (match == null) continue;
      final value = match.group(1)!.trim();
      final occurrence = occurrences[value] ?? 0;
      occurrences[value] = occurrence + 1;
      yield CacheProjection(
        itemId: derivedId(
          path: path,
          kind: 'list-item',
          content: value,
          occurrence: occurrence,
        ),
        kind: 'list-item',
        payloadJson: jsonEncode({'content': value}),
      );
    }
  }
}
