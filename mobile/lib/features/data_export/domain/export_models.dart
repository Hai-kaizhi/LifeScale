enum OperationStatus { completed, cancelled, failed }

enum ShareFormat { original, longImage, plainText }

class VaultExportRequest {
  const VaultExportRequest({
    required this.suggestedFileName,
    this.onProgress,
    this.cancellationToken,
  });

  final String suggestedFileName;
  final void Function(double progress)? onProgress;
  final CancellationToken? cancellationToken;
}

class VaultExportResult {
  const VaultExportResult({
    required this.status,
    this.fileCount = 0,
    this.totalBytes = 0,
    this.message,
  });

  final OperationStatus status;
  final int fileCount;
  final int totalBytes;
  final String? message;
}

class FileShareRequest {
  const FileShareRequest({
    required this.relativePaths,
    required this.format,
    this.includeSource = true,
  });

  final List<String> relativePaths;
  final ShareFormat format;
  final bool includeSource;
}

class FileShareResult {
  const FileShareResult({
    required this.status,
    this.selectedFileCount = 0,
    this.outputFileCount = 0,
    this.attachmentCount = 0,
    this.missingAttachments = const [],
    this.outputPath,
    this.message,
  });

  final OperationStatus status;
  final int selectedFileCount;
  final int outputFileCount;
  final int attachmentCount;
  final List<String> missingAttachments;
  final String? outputPath;
  final String? message;
}

class CancellationToken {
  bool _cancelled = false;
  bool get isCancelled => _cancelled;
  void cancel() => _cancelled = true;
  void throwIfCancelled() {
    if (_cancelled) throw const OperationCancelledException();
  }
}

class OperationCancelledException implements Exception {
  const OperationCancelledException();
}
