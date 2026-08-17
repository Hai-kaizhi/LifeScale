import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:lifescale_mobile/core/storage/app_paths.dart';
import 'package:lifescale_mobile/core/theme/theme_providers.dart';
import 'package:path/path.dart' as p;

bool containsProtectedMarkdown(String markdown) =>
    markdown.startsWith('---\n') ||
    markdown.contains('<!--') ||
    RegExp(r'\[\[.+\]\]').hasMatch(markdown);

/// 编辑器预览、只读预览和长图共同使用的 Markdown 表面。
/// softLineBreak=true 是 LifeScale 的移动端阅读契约：源码每一行都保留换行。
class LifeScaleMarkdownPreview extends StatefulWidget {
  const LifeScaleMarkdownPreview({
    required this.markdown,
    required this.relativePath,
    required this.tokens,
    this.selectable = true,
    this.padding = EdgeInsets.zero,
    this.onOpenLink,
    this.highlightedAnchor,
    super.key,
  });

  final String markdown;
  final String relativePath;
  final ToneTokens tokens;
  final bool selectable;
  final EdgeInsets padding;
  final ValueChanged<String>? onOpenLink;
  final String? highlightedAnchor;

  @override
  State<LifeScaleMarkdownPreview> createState() =>
      _LifeScaleMarkdownPreviewState();
}

class _LifeScaleMarkdownPreviewState extends State<LifeScaleMarkdownPreview> {
  final _highlightKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    _revealHighlight();
  }

  @override
  void didUpdateWidget(covariant LifeScaleMarkdownPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.highlightedAnchor != widget.highlightedAnchor ||
        oldWidget.markdown != widget.markdown) {
      _revealHighlight();
    }
  }

  void _revealHighlight() {
    if (widget.highlightedAnchor == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final target = _highlightKey.currentContext;
      if (target != null) {
        Scrollable.ensureVisible(
          target,
          duration: const Duration(milliseconds: 260),
          alignment: .28,
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    if (containsProtectedMarkdown(widget.markdown)) {
      return Padding(
        padding: widget.padding,
        child: SelectableText(
          widget.markdown,
          style: TextStyle(
            color: widget.tokens.text,
            fontFamily: 'monospace',
            fontSize: 14,
            height: 1.55,
          ),
        ),
      );
    }
    final split = _splitAtHeading(widget.markdown, widget.highlightedAnchor);
    return Padding(
      padding: widget.padding,
      child: split == null
          ? _body(widget.markdown)
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (split.before.isNotEmpty) _body(split.before),
                Container(
                  key: _highlightKey,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  decoration: BoxDecoration(
                    color: widget.tokens.primary.withValues(alpha: .14),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: _body(split.heading),
                ),
                if (split.after.isNotEmpty) _body(split.after),
              ],
            ),
    );
  }

  Widget _body(String markdown) => MarkdownBody(
    data: markdown,
    selectable: widget.selectable,
    softLineBreak: true,
    onTapLink: (_, href, _) {
      if (href != null) widget.onOpenLink?.call(href);
    },
    sizedImageBuilder: (config) => _image(
      config.uri,
      config.alt,
      widget.relativePath,
      widget.tokens.primary.withValues(alpha: .07),
      widget.tokens.muted,
    ),
    styleSheet: lifeScaleMarkdownStyle(widget.tokens),
  );
}

({String before, String heading, String after})? _splitAtHeading(
  String markdown,
  String? anchor,
) {
  if (anchor == null || anchor.isEmpty) return null;
  final lines = markdown.split('\n');
  for (var index = 0; index < lines.length; index++) {
    final match = RegExp(r'^\s*(#{2,3})\s+(.+?)\s*$').firstMatch(lines[index]);
    if (match != null && _headingAnchor(match.group(2)!) == anchor) {
      return (
        before: lines.take(index).join('\n'),
        heading: lines[index],
        after: lines.skip(index + 1).join('\n'),
      );
    }
  }
  return null;
}

String _headingAnchor(String text) {
  final buffer = StringBuffer();
  var dash = false;
  for (final rune in text.trim().toLowerCase().runes) {
    final character = String.fromCharCode(rune);
    if (RegExp(r'^[\p{L}\p{N}]$', unicode: true).hasMatch(character)) {
      buffer.write(character);
      dash = false;
    } else if (RegExp(r'\s|-').hasMatch(character) &&
        buffer.isNotEmpty &&
        !dash) {
      buffer.write('-');
      dash = true;
    }
  }
  return buffer.toString().replaceFirst(RegExp(r'-$'), '');
}

MarkdownStyleSheet lifeScaleMarkdownStyle(
  ToneTokens tokens,
) => MarkdownStyleSheet(
  p: TextStyle(color: tokens.text, fontSize: 15, height: 1.7),
  h1: TextStyle(color: tokens.text, fontSize: 22, fontWeight: FontWeight.w900),
  h2: TextStyle(color: tokens.text, fontSize: 19, fontWeight: FontWeight.w800),
  h3: TextStyle(color: tokens.text, fontSize: 16, fontWeight: FontWeight.w800),
  code: TextStyle(
    color: tokens.text,
    backgroundColor: tokens.primary.withValues(alpha: .06),
    fontSize: 13,
    fontFamily: 'monospace',
  ),
  codeblockDecoration: BoxDecoration(
    color: tokens.primary.withValues(alpha: .06),
    borderRadius: BorderRadius.circular(8),
  ),
  blockquoteDecoration: BoxDecoration(
    color: tokens.primary.withValues(alpha: .04),
    border: Border(left: BorderSide(color: tokens.primary, width: 3)),
  ),
);

Widget _image(
  Uri uri,
  String? alt,
  String markdownPath,
  Color placeholderColor,
  Color muted,
) {
  Widget placeholder() => Container(
    constraints: const BoxConstraints(minHeight: 100),
    alignment: Alignment.center,
    color: placeholderColor,
    padding: const EdgeInsets.all(16),
    child: Text('[图片] ${alt ?? ''}', style: TextStyle(color: muted)),
  );
  final raw = uri.toString();
  if (uri.hasScheme ||
      raw.startsWith('#') ||
      raw.toLowerCase().startsWith('data:')) {
    return placeholder();
  }
  final parent = p.posix.dirname(markdownPath);
  final decoded = Uri.decodeComponent(raw).replaceAll('\\', '/');
  final relative = p.posix.normalize(
    parent == '.' ? decoded : p.posix.join(parent, decoded),
  );
  if (relative == '..' || relative.startsWith('../')) return placeholder();
  try {
    final file = File(AppPaths.resolveVaultPath(relative));
    if (!file.existsSync()) return placeholder();
    return Image.file(
      file,
      fit: BoxFit.contain,
      errorBuilder: (_, _, _) => placeholder(),
    );
  } catch (_) {
    return placeholder();
  }
}
