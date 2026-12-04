// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:stream_chat_flutter_ai/stream_chat_flutter_ai.dart';

/// Ensures a [StreamTheme] extension is registered on the ambient [ThemeData].
///
/// If an ancestor [Theme] already carries a [StreamTheme], [child] is returned directly.
/// Otherwise, a default [StreamTheme] matching the ambient brightness and font family is attached
/// alongside any existing theme extensions so drop-in Stream AI widgets work inside a plain
/// [MaterialApp].
class EnsureStreamTheme extends StatelessWidget {
  /// Creates an [EnsureStreamTheme] wrapper around [child].
  const EnsureStreamTheme({super.key, required this.child});

  /// The subtree that reads [StreamTheme].
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (theme.extension<StreamTheme>() != null) return child;
    final materialStyle = theme.textTheme.bodyMedium;
    final streamTheme = StreamTheme(
      brightness: theme.brightness,
      fontFamily: materialStyle?.fontFamily,
      fontFamilyFallback: materialStyle?.fontFamilyFallback,
    );
    return Theme(
      data: theme.copyWith(extensions: [...theme.extensions.values, streamTheme]),
      child: child,
    );
  }
}
