import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lifescale_mobile/core/theme/tone_theme.dart';
import 'package:lifescale_mobile/features/knowledge_base/data/vault_tree_service.dart';
import 'package:lifescale_mobile/features/knowledge_base/presentation/vault_browser_widgets.dart';

void main() {
  testWidgets('统一文件树显示真实文件名并允许选中文件夹', (tester) async {
    final now = DateTime(2026, 8, 6);
    var folderSelected = false;
    final nodes = [
      TreeNode(
        name: '我的记录',
        relativePath: '我的记录',
        kind: VaultEntryKind.folder,
        origin: VaultEntryOrigin.user,
        readOnly: false,
        size: 0,
        modifiedAt: now,
      ),
      TreeNode(
        name: '123',
        relativePath: '123',
        kind: VaultEntryKind.attachment,
        origin: VaultEntryOrigin.user,
        readOnly: false,
        size: 3,
        modifiedAt: now,
      ),
      TreeNode(
        name: '123.md',
        relativePath: '123.md',
        kind: VaultEntryKind.markdown,
        origin: VaultEntryOrigin.user,
        readOnly: false,
        size: 9,
        modifiedAt: now,
      ),
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListView(
            children: [
              ...nodes.map(
                (node) => VaultEntryTile(
                  tokens: ToneTheme.warm,
                  node: node,
                  onTap: () {},
                  selecting: true,
                  onSelectionChanged: node.isDirectory
                      ? () => folderSelected = true
                      : null,
                ),
              ),
            ],
          ),
        ),
      ),
    );
    expect(find.text('我的记录'), findsOneWidget);
    expect(find.text('LifeScale'), findsOneWidget);
    expect(find.byIcon(Icons.folder_special_outlined), findsOneWidget);
    expect(find.text('本机文档库'), findsNothing);
    expect(find.text('全部'), findsNothing);
    expect(find.text('123'), findsOneWidget);
    expect(find.text('123.md'), findsOneWidget);
    expect(find.text('附件'), findsOneWidget);
    expect(find.text('Markdown'), findsOneWidget);
    expect(find.byType(Checkbox), findsNWidgets(3));
    await tester.tap(find.byType(Checkbox).first);
    expect(folderSelected, isTrue);
  });
}
