import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lifescale_mobile/core/providers.dart';
import 'package:lifescale_mobile/core/storage/prefs_store.dart';
import 'package:lifescale_mobile/features/data_export/presentation/data_export_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('R128 数据与导出页移除风险卡并缩小详情文字', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = PrefsStore(await SharedPreferences.getInstance());
    await tester.pumpWidget(
      ProviderScope(
        overrides: [prefsStoreProvider.overrideWithValue(prefs)],
        child: const MaterialApp(home: DataExportPage()),
      ),
    );
    expect(find.text('数据与导出'), findsOneWidget);
    expect(find.text('导出文档库副本'), findsOneWidget);
    expect(find.text('分享文件'), findsOneWidget);
    expect(find.text('重建缓存'), findsOneWidget);
    expect(find.text('清缓存'), findsOneWidget);
    expect(find.textContaining('数据风险说明'), findsNothing);
    expect(find.textContaining('卸载应用或清除应用数据'), findsNothing);
    final tileTheme = ListTileTheme.of(tester.element(find.text('分享文件')));
    expect(tileTheme.titleTextStyle?.fontSize, 15);
    expect(tileTheme.subtitleTextStyle?.fontSize, 12);
    expect(find.textContaining('云备份'), findsNothing);
    expect(find.textContaining('已同步'), findsNothing);
  });
}
