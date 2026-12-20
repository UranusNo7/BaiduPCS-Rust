import 'package:flutter/services.dart';

/// Minimal clipboard seam so UI copy actions are testable without the platform
/// channel. Production uses [SystemAppClipboard]; tests override
/// `appClipboardProvider` with an in-memory fake.
abstract interface class AppClipboard {
  Future<void> setText(String text);
  Future<String?> readText();
}

class SystemAppClipboard implements AppClipboard {
  const SystemAppClipboard();

  @override
  Future<void> setText(String text) =>
      Clipboard.setData(ClipboardData(text: text));

  @override
  Future<String?> readText() async {
    final ClipboardData? data = await Clipboard.getData(Clipboard.kTextPlain);
    return data?.text;
  }
}
