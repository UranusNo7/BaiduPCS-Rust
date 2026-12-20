import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/theme/app_palette.dart';
import '../../shared/widgets/brand_mark.dart';
import 'auth_controller.dart';

/// Branded splash shown while [authControllerProvider] asks Core whether a
/// session is already active.
class AuthLoadingView extends StatelessWidget {
  const AuthLoadingView({super.key});

  @override
  Widget build(BuildContext context) {
    final AppStrings s = AppStrings.of(context);
    final AppPalette palette = context.palette;
    return Scaffold(
      key: const ValueKey<String>('auth-gate-loading'),
      backgroundColor: palette.canvas,
      body: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: <Color>[
              Color.alphaBlend(
                palette.primary.withValues(alpha: context.isDark ? 0.10 : 0.05),
                palette.canvas,
              ),
              palette.canvas,
            ],
          ),
        ),
        child: SafeArea(
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                const BrandMark(size: 58),
                const SizedBox(height: 18),
                Text(
                  'BaiduPCS',
                  style: TextStyle(
                    fontSize: 19,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.2,
                    color: palette.textPrimary,
                  ),
                ),
                const SizedBox(height: 26),
                SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: palette.primary,
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  s.authCheckingSession,
                  style: TextStyle(
                    fontSize: 12.5,
                    color: palette.textSecondary,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Full-screen error state used when the auth controller cannot read the
/// session (Core unavailable / not initialized / unexpected bridge error).
class AuthErrorView extends StatelessWidget {
  const AuthErrorView({super.key, required this.error, required this.onRetry});

  final Object? error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final AppStrings s = AppStrings.of(context);
    final AppPalette palette = context.palette;
    final String detail = authErrorText(error, s);
    return Scaffold(
      key: const ValueKey<String>('auth-gate-error'),
      backgroundColor: palette.canvas,
      body: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: <Color>[
              Color.alphaBlend(
                palette.primary.withValues(alpha: context.isDark ? 0.10 : 0.05),
                palette.canvas,
              ),
              palette.canvas,
            ],
          ),
        ),
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 460),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    const BrandMark(size: 46),
                    const SizedBox(height: 20),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.fromLTRB(28, 30, 28, 26),
                      decoration: BoxDecoration(
                        color: palette.surface,
                        borderRadius: BorderRadius.circular(24),
                        border: Border.all(color: palette.border),
                        boxShadow: <BoxShadow>[
                          BoxShadow(
                            color: palette.shadow.withValues(
                              alpha: context.isDark ? 0.24 : 0.08,
                            ),
                            blurRadius: 28,
                            offset: const Offset(0, 14),
                          ),
                        ],
                      ),
                      child: Column(
                        children: <Widget>[
                          Container(
                            width: 60,
                            height: 60,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: palette.dangerSoft,
                              shape: BoxShape.circle,
                            ),
                            child: Icon(
                              Icons.cloud_off_rounded,
                              size: 28,
                              color: palette.danger,
                            ),
                          ),
                          const SizedBox(height: 18),
                          Text(
                            s.authGateErrorTitle,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 19,
                              fontWeight: FontWeight.w700,
                              color: palette.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 10),
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 11,
                            ),
                            decoration: BoxDecoration(
                              color: palette.dangerSoft,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Text(
                              detail,
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 13,
                                height: 1.55,
                                color: palette.danger,
                              ),
                            ),
                          ),
                          const SizedBox(height: 12),
                          Text(
                            s.authGateErrorHint,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 12,
                              height: 1.6,
                              color: palette.textTertiary,
                            ),
                          ),
                          const SizedBox(height: 22),
                          SizedBox(
                            width: double.infinity,
                            child: FilledButton.icon(
                              key: const ValueKey<String>('auth-gate-retry'),
                              onPressed: onRetry,
                              icon: const Icon(Icons.refresh_rounded, size: 18),
                              label: Text(s.actionRetry),
                            ),
                          ),
                        ],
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

/// Slim warning strip shown at the top of the workspace after a cookie login
/// whose backend notice mentions a warm-up problem (未预热 / 预热失败).
class AuthNoticeBar extends ConsumerWidget {
  const AuthNoticeBar({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final String? notice = ref.watch(authNoticeProvider);
    if (notice == null) return const SizedBox.shrink();
    final AppStrings s = AppStrings.of(context);
    final AppPalette palette = context.palette;
    return Container(
      key: const ValueKey<String>('auth-warmup-notice'),
      width: double.infinity,
      color: palette.warningSoft,
      padding: const EdgeInsets.fromLTRB(16, 7, 8, 7),
      child: Row(
        children: <Widget>[
          Icon(Icons.warning_amber_rounded, size: 18, color: palette.warning),
          const SizedBox(width: 9),
          Expanded(
            child: Text(
              notice,
              style: TextStyle(
                fontSize: 12,
                height: 1.45,
                fontWeight: FontWeight.w500,
                color: palette.textPrimary,
              ),
            ),
          ),
          IconButton(
            key: const ValueKey<String>('auth-warmup-dismiss'),
            tooltip: s.actionClose,
            onPressed: () => ref.read(authNoticeProvider.notifier).clear(),
            icon: Icon(
              Icons.close_rounded,
              size: 17,
              color: palette.textSecondary,
            ),
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints.tightFor(width: 30, height: 30),
            visualDensity: VisualDensity.compact,
          ),
        ],
      ),
    );
  }
}
