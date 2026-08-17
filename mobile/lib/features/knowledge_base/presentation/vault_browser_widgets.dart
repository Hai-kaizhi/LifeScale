import 'package:flutter/material.dart';

import '../../../core/contract/paths.dart' as vault_paths;
import '../../../core/theme/design_tokens.dart';
import '../../../core/theme/theme_providers.dart';
import '../data/vault_tree_service.dart';

class VaultEntryTile extends StatelessWidget {
  const VaultEntryTile({
    required this.tokens,
    required this.node,
    required this.onTap,
    this.onLongPress,
    this.onMore,
    this.onSelectionChanged,
    this.selecting = false,
    this.selected = false,
    super.key,
  });

  final ToneTokens tokens;
  final TreeNode node;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final VoidCallback? onMore;
  final VoidCallback? onSelectionChanged;
  final bool selecting;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final isDir = node.isDirectory;
    final isRecordsRoot = node.relativePath == vault_paths.kGeneratedRoot;
    return Padding(
      padding: const EdgeInsets.only(bottom: 7),
      child: Material(
        color: selected
            ? tokens.primary.withValues(alpha: .10)
            : isRecordsRoot
            ? tokens.primary.withValues(alpha: .055)
            : Colors.white,
        borderRadius: BorderRadius.circular(DesignTokens.radiusCard),
        child: InkWell(
          onTap: onTap,
          onLongPress: onLongPress,
          borderRadius: BorderRadius.circular(DesignTokens.radiusCard),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(DesignTokens.radiusCard),
              border: Border.all(
                color: selected
                    ? tokens.primary.withValues(alpha: .5)
                    : isRecordsRoot
                    ? tokens.primary.withValues(alpha: .24)
                    : DesignTokens.border,
              ),
            ),
            child: Row(
              children: [
                if (selecting) ...[
                  Checkbox(
                    value: selected,
                    onChanged: (_) => (onSelectionChanged ?? onTap)(),
                    activeColor: tokens.primary,
                    visualDensity: VisualDensity.compact,
                  ),
                  const SizedBox(width: 2),
                ],
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: tokens.primary.withValues(alpha: .11),
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: Icon(
                    isRecordsRoot
                        ? Icons.folder_special_outlined
                        : vaultEntryIcon(node.kind),
                    color: tokens.primary,
                    size: 19,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        node.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: tokens.text,
                          fontSize: 14,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Row(
                        children: [
                          _TypeBadge(
                            label: vaultEntryLabel(node.kind),
                            color: node.readOnly
                                ? tokens.primary
                                : tokens.muted,
                          ),
                          if (isRecordsRoot) ...[
                            const SizedBox(width: 5),
                            _TypeBadge(
                              label: 'LifeScale',
                              color: tokens.primary,
                            ),
                          ],
                          if (node.readOnly) ...[
                            const SizedBox(width: 5),
                            Icon(
                              Icons.lock_outline,
                              size: 12,
                              color: tokens.muted,
                            ),
                          ],
                          const SizedBox(width: 7),
                          Flexible(
                            child: Text(
                              isDir
                                  ? _relativeTime(node.modifiedAt)
                                  : '${formatBytes(node.size)} · ${_relativeTime(node.modifiedAt)}',
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: tokens.muted,
                                fontSize: 11,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                if (isDir) ...[
                  Icon(Icons.chevron_right, color: tokens.muted, size: 19),
                  if (!selecting && onMore != null)
                    IconButton(
                      tooltip: '更多',
                      onPressed: onMore,
                      icon: Icon(
                        Icons.more_horiz,
                        color: tokens.muted,
                        size: 20,
                      ),
                      visualDensity: VisualDensity.compact,
                    ),
                ] else if (!selecting && onMore != null)
                  IconButton(
                    tooltip: '更多',
                    onPressed: onMore,
                    icon: Icon(Icons.more_horiz, color: tokens.muted, size: 20),
                    visualDensity: VisualDensity.compact,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _TypeBadge extends StatelessWidget {
  const _TypeBadge({required this.label, required this.color});
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
    decoration: BoxDecoration(
      color: color.withValues(alpha: .09),
      borderRadius: BorderRadius.circular(5),
    ),
    child: Text(
      label,
      style: TextStyle(color: color, fontSize: 10, fontWeight: FontWeight.w700),
    ),
  );
}

IconData vaultEntryIcon(VaultEntryKind kind) => switch (kind) {
  VaultEntryKind.folder => Icons.folder_outlined,
  VaultEntryKind.markdown => Icons.description_outlined,
  VaultEntryKind.image => Icons.image_outlined,
  VaultEntryKind.text => Icons.text_snippet_outlined,
  VaultEntryKind.attachment => Icons.attach_file,
};

String vaultEntryLabel(VaultEntryKind kind) => switch (kind) {
  VaultEntryKind.folder => '文件夹',
  VaultEntryKind.markdown => 'Markdown',
  VaultEntryKind.image => '图片',
  VaultEntryKind.text => '文本',
  VaultEntryKind.attachment => '附件',
};

String formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
}

String _relativeTime(DateTime time) {
  final delta = DateTime.now().difference(time);
  if (delta.inMinutes < 1) return '刚刚';
  if (delta.inMinutes < 60) return '${delta.inMinutes}分钟前';
  if (delta.inHours < 24) return '${delta.inHours}小时前';
  if (delta.inDays < 30) return '${delta.inDays}天前';
  return '${time.year}-${time.month.toString().padLeft(2, '0')}-${time.day.toString().padLeft(2, '0')}';
}
