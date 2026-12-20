import 'package:baidupcs_app/src/rust/api/core_api.dart' as rust;

import '../models.dart';

/// Maps the FFI bridge error onto the UI-facing [CoreException].
///
/// `code`, `message` and `retryable` are preserved so pages can show Core's
/// human-readable message and decide whether a retry makes sense. The bridge's
/// optional `details` payload is carried diagnostically on [CoreException.details]
/// (for example `status_code=<Core code>`); UI still displays [message].
CoreException mapBridgeError(rust.BridgeError error) {
  return CoreException(
    code: error.code,
    message: error.message,
    retryable: error.retryable,
    details: error.details,
  );
}

/// Runs an FFI call and translates [rust.BridgeError] into [CoreException].
///
/// Non-bridge errors (programming errors, platform failures before reaching
/// the bridge) are intentionally not swallowed.
Future<T> guardFfi<T>(Future<T> Function() call) async {
  try {
    return await call();
  } on rust.BridgeError catch (error) {
    throw mapBridgeError(error);
  }
}
