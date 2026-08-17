import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:lifescale_mobile/core/operation/vault_operation_coordinator.dart';
import 'package:lifescale_mobile/core/storage/app_paths.dart';
import 'package:path/path.dart' as p;
import 'package:share_plus/share_plus.dart';

import '../domain/export_models.dart';

class AttachmentAnalysis {
  const AttachmentAnalysis({required this.paths, required this.missing});
  final List<String> paths;
  final List<String> missing;
}

class ShareSelectionAnalysis {
  const ShareSelectionAnalysis({
    required this.selectedPaths,
    required this.selectedDirectoryPaths,
    required this.expandedDirectoryPaths,
    required this.expandedFilePaths,
    required this.attachmentPaths,
    required this.missingPaths,
    required this.packagePaths,
  });

  final List<String> selectedPaths;
  final List<String> selectedDirectoryPaths;
  final List<String> expandedDirectoryPaths;
  final List<String> expandedFilePaths;
  final List<String> attachmentPaths;
  final List<String> missingPaths;
  final List<String> packagePaths;
}

class FileShareService {
  FileShareService(this._coordinator);

  final VaultOperationCoordinator _coordinator;

  Future<String> readMarkdownSnapshot(String relativePath) {
    final file = File(AppPaths.resolveVaultPath(relativePath));
    return _coordinator.runConsistentSnapshot(file.readAsString);
  }

  Future<AttachmentAnalysis> analyzeAttachments(String markdownPath) async {
    final markdown = await File(
      AppPaths.resolveVaultPath(markdownPath),
    ).readAsString();
    final candidates = <String>{};
    final linkPattern = RegExp(r'!?\[[^\]]*\]\(([^)]+)\)');
    for (final match in linkPattern.allMatches(markdown)) {
      var target = match.group(1)!.trim();
      if (target.startsWith('<') && target.contains('>')) {
        target = target.substring(1, target.indexOf('>'));
      } else {
        target = target.split(RegExp(r'''\s+["']''')).first;
      }
      if (_isNonLocalTarget(target)) continue;
      final decoded = Uri.decodeComponent(target.replaceAll('\\', '/'));
      final parent = p.posix.dirname(markdownPath);
      final resolved = p.posix.normalize(
        parent == '.' ? decoded : p.posix.join(parent, decoded),
      );
      if (resolved == '..' ||
          resolved.startsWith('../') ||
          !_isShareablePath(resolved)) {
        continue;
      }
      candidates.add(resolved);
    }
    final present = <String>[];
    final missing = <String>[];
    for (final relative in candidates) {
      final file = File(AppPaths.resolveVaultPath(relative));
      (await file.exists() ? present : missing).add(relative);
    }
    present.sort();
    missing.sort();
    return AttachmentAnalysis(paths: present, missing: missing);
  }

  Future<ShareSelectionAnalysis> analyzeSelection(
    Iterable<String> relativePaths,
  ) async {
    final selected = relativePaths.toSet().toList()..sort();
    final selectedDirectories = <String>{};
    final expandedDirectories = <String>{};
    final expandedFiles = <String>{};
    for (final path in selected) {
      final absolute = AppPaths.resolveVaultPath(path);
      final type = await FileSystemEntity.type(absolute, followLinks: false);
      if (type == FileSystemEntityType.file) {
        expandedFiles.add(path);
        continue;
      }
      if (type != FileSystemEntityType.directory) {
        throw FileSystemException('选中项不存在或不可分享', path);
      }
      selectedDirectories.add(path);
      expandedDirectories.add(path);
      await for (final entity in Directory(
        absolute,
      ).list(recursive: true, followLinks: false)) {
        final relative = p.posix.joinAll(
          p.split(p.relative(entity.path, from: AppPaths.vaultRoot.path)),
        );
        if (!_isShareablePath(relative)) continue;
        if (entity is File) {
          expandedFiles.add(relative);
        } else if (entity is Directory) {
          expandedDirectories.add(relative);
        }
      }
    }
    final attachments = <String>{};
    final missing = <String>{};
    for (final path in expandedFiles) {
      if (!path.toLowerCase().endsWith('.md')) continue;
      final analysis = await analyzeAttachments(path);
      attachments.addAll(analysis.paths);
      missing.addAll(analysis.missing);
    }
    final package = <String>{...expandedFiles, ...attachments}.toList()..sort();
    return ShareSelectionAnalysis(
      selectedPaths: selected,
      selectedDirectoryPaths: (selectedDirectories.toList()..sort()),
      expandedDirectoryPaths: (expandedDirectories.toList()..sort()),
      expandedFilePaths: (expandedFiles.toList()..sort()),
      attachmentPaths: (attachments.toList()..sort()),
      missingPaths: (missing.toList()..sort()),
      packagePaths: package,
    );
  }

  Future<FileShareResult> share(FileShareRequest request) async {
    if (request.format == ShareFormat.longImage) {
      return const FileShareResult(
        status: OperationStatus.failed,
        message: '请先生成并预览长图',
      );
    }
    final paths = request.relativePaths.toSet().toList()..sort();
    if (paths.isEmpty) {
      return const FileShareResult(
        status: OperationStatus.failed,
        message: '请先选择要分享的文件',
      );
    }
    if (request.format == ShareFormat.plainText && paths.length != 1) {
      return const FileShareResult(
        status: OperationStatus.failed,
        message: '纯文本分享仅支持单篇 Markdown',
      );
    }
    Directory? operationDir;
    try {
      operationDir = await Directory(
        p.join(
          AppPaths.tempDir.path,
          '${VaultExportServicePrefix.value}${DateTime.now().microsecondsSinceEpoch}-share',
        ),
      ).create(recursive: true);
      if (request.format == ShareFormat.plainText) {
        final sourcePath = paths.single;
        final source = File(AppPaths.resolveVaultPath(sourcePath));
        if (!await source.exists()) {
          return const FileShareResult(
            status: OperationStatus.failed,
            message: '文件不存在，无法分享',
          );
        }
        final markdown = await _coordinator.runConsistentSnapshot(
          source.readAsString,
        );
        final text = markdownToPlainText(
          markdown,
          sourcePath: request.includeSource ? sourcePath : null,
        );
        final result = await SharePlus.instance.share(
          ShareParams(
            text: text,
            title: p.posix.basenameWithoutExtension(sourcePath),
          ),
        );
        final mapped = _fromSystemResult(result);
        return FileShareResult(
          status: mapped.status,
          selectedFileCount: 1,
          outputFileCount: 1,
          message: mapped.message,
        );
      }

      final workingDir = operationDir;
      late ShareSelectionAnalysis analysis;
      final output = await _coordinator.runConsistentSnapshot(() async {
        for (final path in paths) {
          final type = await FileSystemEntity.type(
            AppPaths.resolveVaultPath(path),
            followLinks: false,
          );
          if (type != FileSystemEntityType.file &&
              type != FileSystemEntityType.directory) {
            throw FileSystemException('文件不存在，无法分享', path);
          }
        }
        analysis = await analyzeSelection(paths);
        if (analysis.selectedDirectoryPaths.isEmpty &&
            analysis.packagePaths.length == 1) {
          final source = File(
            AppPaths.resolveVaultPath(analysis.packagePaths.single),
          );
          final copied = File(p.join(workingDir.path, p.basename(source.path)));
          await source.copy(copied.path);
          return copied;
        }
        final snapshot = await Directory(
          p.join(workingDir.path, 'snapshot'),
        ).create(recursive: true);
        for (final relative in analysis.expandedDirectoryPaths) {
          await Directory(
            p.joinAll([snapshot.path, ...p.posix.split(relative)]),
          ).create(recursive: true);
        }
        for (final relative in analysis.packagePaths) {
          final target = File(
            p.joinAll([snapshot.path, ...p.posix.split(relative)]),
          );
          await target.parent.create(recursive: true);
          await File(AppPaths.resolveVaultPath(relative)).copy(target.path);
        }
        final archive = File(p.join(workingDir.path, _selectionZipName()));
        await ZipFileEncoder().zipDirectory(
          snapshot,
          filename: archive.path,
          followLinks: false,
        );
        return archive;
      });
      final result = await SharePlus.instance.share(
        ShareParams(
          files: [XFile(output.path)],
          title: paths.length == 1
              ? p.posix.basename(paths.single)
              : 'LifeScale 文件（${paths.length} 项）',
        ),
      );
      final mapped = _fromSystemResult(result);
      return FileShareResult(
        status: mapped.status,
        selectedFileCount: paths.length,
        outputFileCount: analysis.packagePaths.length,
        attachmentCount: analysis.attachmentPaths.length,
        missingAttachments: analysis.missingPaths,
        message: mapped.message,
      );
    } catch (error) {
      return FileShareResult(
        status: OperationStatus.failed,
        message: '分享失败：$error',
      );
    } finally {
      if (operationDir != null && await operationDir.exists()) {
        await operationDir.delete(recursive: true);
      }
    }
  }

  String _selectionZipName() {
    final now = DateTime.now();
    String two(int value) => value.toString().padLeft(2, '0');
    return 'lifescale-files-${now.year}${two(now.month)}${two(now.day)}-'
        '${two(now.hour)}${two(now.minute)}.zip';
  }

  Future<FileShareResult> shareGeneratedImage(String pngPath) async {
    try {
      final result = await SharePlus.instance.share(
        ShareParams(
          files: [XFile(pngPath, mimeType: 'image/png')],
          title: 'LifeScale 长图',
        ),
      );
      return _fromSystemResult(result);
    } catch (error) {
      return FileShareResult(
        status: OperationStatus.failed,
        message: '分享失败：$error',
      );
    }
  }

  FileShareResult _fromSystemResult(ShareResult result) {
    return switch (result.status) {
      ShareResultStatus.success => const FileShareResult(
        status: OperationStatus.completed,
      ),
      ShareResultStatus.dismissed => const FileShareResult(
        status: OperationStatus.cancelled,
      ),
      ShareResultStatus.unavailable => const FileShareResult(
        status: OperationStatus.failed,
        message: '无法确认系统分享结果，请重试',
      ),
    };
  }

  bool _isNonLocalTarget(String target) {
    final lower = target.toLowerCase();
    return target.isEmpty ||
        target.startsWith('#') ||
        lower.startsWith('data:') ||
        lower.startsWith('http://') ||
        lower.startsWith('https://') ||
        lower.startsWith('mailto:') ||
        lower.startsWith('file:');
  }

  bool _isShareablePath(String relative) {
    final segments = p.posix.split(relative);
    return !segments.any((segment) => segment.startsWith('.')) &&
        !AppPaths.isInternalRuntimePath(relative);
  }
}

/// 未知扩展不删除；只转换已知 Markdown 标记。
String markdownToPlainText(String markdown, {String? sourcePath}) {
  var inFence = false;
  final output = <String>[];
  for (final rawLine in markdown.split('\n')) {
    if (rawLine.trimLeft().startsWith('```') ||
        rawLine.trimLeft().startsWith('~~~')) {
      inFence = !inFence;
      continue;
    }
    if (inFence) {
      output.add(rawLine);
      continue;
    }
    var line = rawLine;
    line = line.replaceFirst(RegExp(r'^\s{0,3}#{1,6}\s+'), '');
    line = line.replaceAllMapped(
      RegExp(r'!\[[^\]]*\]\([^)]+\)'),
      (_) => '[图片]',
    );
    line = line.replaceAllMapped(
      RegExp(r'\[([^\]]+)\]\(([^)]+)\)'),
      (match) => '${match.group(1)}（${match.group(2)}）',
    );
    line = line.replaceAll(RegExp(r'(?<!\\)(\*\*|__|~~|`)(.+?)\1'), r'$2');
    output.add(line);
  }
  var text = output.join('\n').trimRight();
  if (sourcePath != null) text = '$text\n\n来源：LifeScale · $sourcePath';
  return text;
}

/// 与启动清理约定一致，避免在服务间复制魔法字符串。
abstract final class VaultExportServicePrefix {
  static const value = 'lifescale-op-';
}
