import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers.dart';
import 'data/cache_clear_service.dart';
import 'data/cache_rebuild_service.dart';
import 'data/file_share_service.dart';
import 'data/vault_export_service.dart';

final vaultExportServiceProvider = Provider<VaultExportService>((ref) {
  return VaultExportService(
    ref.watch(repositoryReadPortProvider),
    ref.watch(vaultOperationCoordinatorProvider),
  );
});

final fileShareServiceProvider = Provider<FileShareService>((ref) {
  return FileShareService(ref.watch(vaultOperationCoordinatorProvider));
});

final cacheRebuildServiceProvider = FutureProvider<CacheRebuildService>((
  ref,
) async {
  final cache = await ref.watch(derivativeCacheProvider.future);
  return CacheRebuildService(cache, ref.watch(repositoryReadPortProvider));
});

final cacheClearServiceProvider = FutureProvider<CacheClearService>((
  ref,
) async {
  final cache = await ref.watch(derivativeCacheProvider.future);
  final rebuild = await ref.watch(cacheRebuildServiceProvider.future);
  return CacheClearService(
    cache,
    ref.watch(repositoryReadPortProvider),
    ref.watch(vaultOperationCoordinatorProvider),
    rebuild,
  );
});
