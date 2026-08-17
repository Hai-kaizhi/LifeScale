import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lifescale_mobile/core/theme/tone_theme.dart';
import 'package:lifescale_mobile/shared/widgets/markdown_preview.dart';

void main() {
  testWidgets('编辑器与长图共享预览契约：普通单换行逐行保留', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: LifeScaleMarkdownPreview(
            markdown: '第一行\n第二行',
            relativePath: 'note.md',
            tokens: ToneTheme.warm,
          ),
        ),
      ),
    );
    final markdown = tester.widget<MarkdownBody>(find.byType(MarkdownBody));
    expect(markdown.softLineBreak, isTrue);
  });

  testWidgets('受保护语法以源码样式逐字保留', (tester) async {
    const source = '---\ntitle: A\n---\n正文';
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: LifeScaleMarkdownPreview(
            markdown: source,
            relativePath: 'protected.md',
            tokens: ToneTheme.warm,
          ),
        ),
      ),
    );
    expect(find.text(source), findsOneWidget);
    expect(find.byType(MarkdownBody), findsNothing);
  });
}
