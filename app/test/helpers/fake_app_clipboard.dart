import 'package:baidupcs_app/core/utils/app_clipboard.dart';

/// In-memory clipboard double: records every `setText` and can be scripted to
/// throw. Widget tests override `appClipboardProvider` with this; no platform
/// channel is touched.
class FakeAppClipboard implements AppClipboard {
  final List<String> texts = <String>[];
  Object? error;
  String? clipboardText;

  String? get lastText => texts.isEmpty ? null : texts.last;

  @override
  Future<void> setText(String text) async {
    final Object? failure = error;
    if (failure != null) throw failure;
    texts.add(text);
    clipboardText = text;
  }

  @override
  Future<String?> readText() async {
    final Object? failure = error;
    if (failure != null) throw failure;
    return clipboardText;
  }
}
