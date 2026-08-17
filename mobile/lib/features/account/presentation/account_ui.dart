import 'package:flutter/material.dart';

import '../../../core/theme/design_tokens.dart';
import '../../../core/theme/tone_tokens.dart';

class AccountPageScaffold extends StatelessWidget {
  const AccountPageScaffold({
    required this.pageTitle,
    required this.heading,
    required this.subtitle,
    required this.tokens,
    required this.child,
    super.key,
  });

  final String pageTitle;
  final String heading;
  final String subtitle;
  final ToneTokens tokens;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: DesignTokens.bg,
      appBar: AppBar(
        backgroundColor: DesignTokens.bg,
        foregroundColor: tokens.text,
        elevation: 0,
        title: Text(pageTitle),
      ),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) => SingleChildScrollView(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 480),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          width: 48,
                          height: 48,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: tokens.primary,
                            borderRadius: BorderRadius.circular(14),
                            boxShadow: const [
                              BoxShadow(
                                color: Color(0x26E89651),
                                blurRadius: 18,
                                offset: Offset(0, 8),
                              ),
                            ],
                          ),
                          child: const Text(
                            'L',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 20,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                heading,
                                style: TextStyle(
                                  color: tokens.text,
                                  fontSize: 24,
                                  fontWeight: FontWeight.w900,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                subtitle,
                                style: TextStyle(
                                  color: tokens.muted,
                                  fontSize: 13,
                                  height: 1.5,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 28),
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: DesignTokens.surface,
                        border: Border.all(color: tokens.cardBorder),
                        borderRadius: BorderRadius.circular(16),
                        boxShadow: const [
                          BoxShadow(
                            color: DesignTokens.shadowColor,
                            blurRadius: 24,
                            offset: Offset(0, 10),
                          ),
                        ],
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(20),
                        child: child,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

Widget requiredFieldLabel(String text, ToneTokens tokens) {
  return Text.rich(
    TextSpan(
      children: [
        TextSpan(text: text, style: TextStyle(color: tokens.text)),
        const TextSpan(text: ' *', style: TextStyle(color: DesignTokens.error)),
      ],
    ),
  );
}

InputDecoration accountInputDecoration({
  required String label,
  required ToneTokens tokens,
  required IconData icon,
  String? hint,
  Widget? suffixIcon,
}) {
  return InputDecoration(
    label: requiredFieldLabel(label, tokens),
    hintText: hint,
    // 提示文字用弱化色，与已输入的正文色（tokens.text）明显区分。
    hintStyle: const TextStyle(color: DesignTokens.textMuted),
    prefixIcon: Icon(icon),
    suffixIcon: suffixIcon,
    filled: true,
    fillColor: DesignTokens.surfaceWarm,
    contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
    enabledBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(10),
      borderSide: BorderSide(color: tokens.cardBorder),
    ),
  );
}

class AccountStepIndicator extends StatelessWidget {
  const AccountStepIndicator({required this.current, required this.tokens, super.key});

  final int current;
  final ToneTokens tokens;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        _step(1, '账号信息'),
        Expanded(child: Divider(color: current >= 2 ? tokens.primary : tokens.cardBorder)),
        _step(2, '邮箱验证'),
      ],
    );
  }

  Widget _step(int value, String label) {
    final active = current >= value;
    return Row(
      children: [
        Container(
          width: 24,
          height: 24,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: active ? tokens.primary : Colors.transparent,
            border: Border.all(color: active ? tokens.primary : tokens.cardBorder),
            shape: BoxShape.circle,
          ),
          child: Text(
            '$value',
            style: TextStyle(
              color: active ? Colors.white : tokens.muted,
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        const SizedBox(width: 6),
        Text(label, style: TextStyle(color: active ? tokens.text : tokens.muted, fontSize: 12)),
      ],
    );
  }
}
