import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/theme/app_palette.dart';
import '../../data/models.dart';
import '../../shared/widgets/brand_mark.dart';
import 'auth_controller.dart';

enum _LoginMethod { qr, cookie }

/// Full-screen sign-in surface shown by the app gate when nobody is signed in.
///
/// Desktop (width ≥ 900) shows a two-pane product card: brand / feature hero on
/// the left and the sign-in form on the right. Narrower windows / phones get a
/// single-column card inside a scrollable safe area.
///
/// The QR tab starts a session on mount and polls every ~2 seconds with a
/// single chained timer (no overlapping requests); switching tabs or leaving
/// the page cancels it. The Cookie tab accepts a full browser Cookie header,
/// validates empty input and surfaces Core's failure message.
class LoginPage extends ConsumerStatefulWidget {
  const LoginPage({super.key, this.addAccount = false});

  /// When true the page is pushed on top of the workspace from the account
  /// manager: QR polling passes `addAccount: true`, wording switches to
  /// 「添加账号」 and success returns to the caller via `Navigator.pop(user)`.
  final bool addAccount;

  @override
  ConsumerState<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends ConsumerState<LoginPage> {
  _LoginMethod _method = _LoginMethod.qr;

  void _finishAddAccount(AuthUser? user) {
    if (!widget.addAccount || !mounted) return;
    final NavigatorState navigator = Navigator.of(context);
    if (navigator.canPop()) navigator.pop<AuthUser?>(user);
  }

  void _selectMethod(_LoginMethod method) {
    if (_method == method) return;
    setState(() => _method = method);
  }

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    final bool dark = context.isDark;
    return Scaffold(
      key: const ValueKey<String>('login-page'),
      backgroundColor: palette.canvas,
      body: Stack(
        children: <Widget>[
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: <Color>[
                    Color.alphaBlend(
                      palette.primary.withValues(alpha: dark ? 0.10 : 0.055),
                      palette.canvas,
                    ),
                    palette.canvas,
                    Color.alphaBlend(
                      palette.teal.withValues(alpha: dark ? 0.08 : 0.045),
                      palette.canvas,
                    ),
                  ],
                ),
              ),
            ),
          ),
          Positioned(
            top: -150,
            right: -110,
            child: _GlowBlob(
              size: 360,
              color: palette.primary.withValues(alpha: dark ? 0.20 : 0.11),
            ),
          ),
          Positioned(
            bottom: -170,
            left: -130,
            child: _GlowBlob(
              size: 400,
              color: palette.teal.withValues(alpha: dark ? 0.14 : 0.085),
            ),
          ),
          Positioned.fill(
            child: SafeArea(
              child: LayoutBuilder(
                builder: (BuildContext context, BoxConstraints constraints) {
                  final bool wide = constraints.maxWidth >= 900;
                  final double horizontal = wide ? 32 : 16;
                  final double vertical = wide ? 28 : 14;
                  final double minHeight = math.max(
                    0,
                    constraints.maxHeight - vertical * 2,
                  );
                  return SingleChildScrollView(
                    padding: EdgeInsets.symmetric(
                      horizontal: horizontal,
                      vertical: vertical,
                    ),
                    child: ConstrainedBox(
                      constraints: BoxConstraints(minHeight: minHeight),
                      child: Center(
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                            maxWidth: wide ? 1020 : 460,
                          ),
                          child: _LoginCard(
                            wide: wide,
                            method: _method,
                            onMethodChanged: _selectMethod,
                            addAccount: widget.addAccount,
                            onAddAccountCompleted: widget.addAccount
                                ? _finishAddAccount
                                : null,
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _GlowBlob extends StatelessWidget {
  const _GlowBlob({required this.size, required this.color});

  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: RadialGradient(
            colors: <Color>[color, color.withValues(alpha: 0)],
          ),
        ),
      ),
    );
  }
}

class _LoginCard extends StatelessWidget {
  const _LoginCard({
    required this.wide,
    required this.method,
    required this.onMethodChanged,
    required this.addAccount,
    this.onAddAccountCompleted,
  });

  final bool wide;
  final _LoginMethod method;
  final ValueChanged<_LoginMethod> onMethodChanged;
  final bool addAccount;
  final ValueChanged<AuthUser?>? onAddAccountCompleted;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    final Widget form = _LoginFormPane(
      compact: !wide,
      method: method,
      onMethodChanged: onMethodChanged,
      addAccount: addAccount,
      onAddAccountCompleted: onAddAccountCompleted,
    );
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(wide ? 28 : 24),
        border: Border.all(color: palette.border),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: palette.shadow.withValues(
              alpha: context.isDark ? 0.34 : 0.12,
            ),
            blurRadius: 48,
            spreadRadius: -6,
            offset: const Offset(0, 22),
          ),
          BoxShadow(
            color: palette.shadow.withValues(
              alpha: context.isDark ? 0.18 : 0.05,
            ),
            blurRadius: 14,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: wide
          ? IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  const SizedBox(width: 388, child: _LoginHeroPane()),
                  Expanded(child: form),
                ],
              ),
            )
          : form,
    );
  }
}

class _LoginHeroPane extends StatelessWidget {
  const _LoginHeroPane();

  @override
  Widget build(BuildContext context) {
    final AppStrings s = AppStrings.of(context);
    final bool dark = context.isDark;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: dark
              ? const <Color>[
                  Color(0xFF122A57),
                  Color(0xFF123F5C),
                  Color(0xFF0D4B49),
                ]
              : const <Color>[
                  Color(0xFF1541A8),
                  Color(0xFF1F5FE0),
                  Color(0xFF0C8C83),
                ],
        ),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          Positioned(
            top: -70,
            right: -50,
            child: _HeroCircle(size: 230, alpha: 0.08),
          ),
          Positioned(
            bottom: -90,
            left: -40,
            child: _HeroCircle(size: 250, alpha: 0.06),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(32, 32, 32, 28),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Container(
                      width: 38,
                      height: 38,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(11),
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.24),
                        ),
                      ),
                      child: const Icon(
                        Icons.cloud_rounded,
                        color: Colors.white,
                        size: 21,
                      ),
                    ),
                    const SizedBox(width: 11),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        const Text(
                          'BaiduPCS',
                          style: TextStyle(
                            fontSize: 16.5,
                            height: 1.15,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -0.2,
                            color: Colors.white,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'RUST CORE',
                          style: TextStyle(
                            fontSize: 9,
                            height: 1.1,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 1.35,
                            color: Colors.white.withValues(alpha: 0.66),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 38),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.18),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      const Icon(
                        Icons.shield_outlined,
                        size: 12.5,
                        color: Color(0xFFB9F4E8),
                      ),
                      const SizedBox(width: 5),
                      Flexible(
                        child: Text(
                          s.loginHeroBadge,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w600,
                            letterSpacing: 0.15,
                            color: Color(0xFFE6FFFA),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  s.loginHeroTitle,
                  style: const TextStyle(
                    fontSize: 30,
                    height: 1.34,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.5,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  s.loginHeroSubtitle,
                  style: TextStyle(
                    fontSize: 12.5,
                    height: 1.78,
                    color: Colors.white.withValues(alpha: 0.76),
                  ),
                ),
                const SizedBox(height: 30),
                _HeroFeature(
                  icon: Icons.memory_rounded,
                  title: s.loginFeatureCoreTitle,
                  body: s.loginFeatureCoreBody,
                ),
                const SizedBox(height: 16),
                _HeroFeature(
                  icon: Icons.qr_code_scanner_rounded,
                  title: s.loginFeatureMethodsTitle,
                  body: s.loginFeatureMethodsBody,
                ),
                const SizedBox(height: 16),
                _HeroFeature(
                  icon: Icons.lock_outline_rounded,
                  title: s.loginFeaturePrivacyTitle,
                  body: s.loginFeaturePrivacyBody,
                ),
                const SizedBox(height: 28),
                Row(
                  children: <Widget>[
                    Icon(
                      Icons.verified_user_outlined,
                      size: 13,
                      color: Colors.white.withValues(alpha: 0.55),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        s.loginSecurityNote,
                        style: TextStyle(
                          fontSize: 10.5,
                          height: 1.5,
                          color: Colors.white.withValues(alpha: 0.56),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _HeroCircle extends StatelessWidget {
  const _HeroCircle({required this.size, required this.alpha});

  final double size;
  final double alpha;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: Colors.white.withValues(alpha: alpha),
        ),
      ),
    );
  }
}

class _HeroFeature extends StatelessWidget {
  const _HeroFeature({
    required this.icon,
    required this.title,
    required this.body,
  });

  final IconData icon;
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Container(
          width: 32,
          height: 32,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.13),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(
            icon,
            size: 16.5,
            color: Colors.white.withValues(alpha: 0.94),
          ),
        ),
        const SizedBox(width: 11),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                title,
                style: const TextStyle(
                  fontSize: 12.5,
                  height: 1.3,
                  fontWeight: FontWeight.w600,
                  color: Colors.white,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                body,
                style: TextStyle(
                  fontSize: 11.2,
                  height: 1.45,
                  color: Colors.white.withValues(alpha: 0.64),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _LoginFormPane extends StatelessWidget {
  const _LoginFormPane({
    required this.compact,
    required this.method,
    required this.onMethodChanged,
    required this.addAccount,
    this.onAddAccountCompleted,
  });

  final bool compact;
  final _LoginMethod method;
  final ValueChanged<_LoginMethod> onMethodChanged;
  final bool addAccount;
  final ValueChanged<AuthUser?>? onAddAccountCompleted;

  @override
  Widget build(BuildContext context) {
    final AppStrings s = AppStrings.of(context);
    final AppPalette palette = context.palette;
    return Padding(
      padding: compact
          ? const EdgeInsets.fromLTRB(20, 20, 20, 18)
          : const EdgeInsets.fromLTRB(40, 34, 40, 26),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          if (addAccount) ...<Widget>[
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                key: const ValueKey<String>('login-add-account-back'),
                onPressed: () {
                  final NavigatorState navigator = Navigator.of(context);
                  if (navigator.canPop()) navigator.pop();
                },
                icon: const Icon(Icons.arrow_back_rounded, size: 17),
                label: Text(s.loginAddAccountBack),
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  minimumSize: const Size(0, 32),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
              ),
            ),
            const SizedBox(height: 8),
          ],
          if (compact) ...<Widget>[
            Row(
              children: <Widget>[
                const BrandMark(size: 32),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Text(
                        'BaiduPCS',
                        style: TextStyle(
                          fontSize: 15.5,
                          height: 1.15,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.2,
                          color: palette.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        s.appTagline,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 10,
                          height: 1.2,
                          fontWeight: FontWeight.w600,
                          letterSpacing: 0.35,
                          color: palette.textTertiary,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 20),
          ],
          Text(
            addAccount ? s.loginAddAccountTitle : s.loginTitle,
            key: const ValueKey<String>('login-title'),
            style: TextStyle(
              fontSize: compact ? 22.5 : 25,
              height: 1.22,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.4,
              color: palette.textPrimary,
            ),
          ),
          const SizedBox(height: 7),
          Text(
            addAccount ? s.loginAddAccountSubtitle : s.loginSubtitle,
            key: const ValueKey<String>('login-subtitle'),
            style: TextStyle(
              fontSize: 12.3,
              height: 1.62,
              color: palette.textSecondary,
            ),
          ),
          SizedBox(height: compact ? 16 : 20),
          _LoginMethodTabs(method: method, onChanged: onMethodChanged),
          SizedBox(height: compact ? 18 : 20),
          if (method == _LoginMethod.qr)
            _QrLoginPanel(
              key: const ValueKey<String>('login-qr-panel'),
              addAccount: addAccount,
              onAddAccountCompleted: onAddAccountCompleted,
            )
          else
            _CookieLoginPanel(
              key: const ValueKey<String>('login-cookie-panel'),
              addAccount: addAccount,
              onAddAccountCompleted: onAddAccountCompleted,
            ),
          SizedBox(height: compact ? 16 : 20),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              SizedBox(
                height: 16,
                child: Icon(
                  Icons.verified_user_outlined,
                  size: 14,
                  color: palette.textTertiary,
                ),
              ),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  s.loginSecurityNote,
                  style: TextStyle(
                    fontSize: 10.6,
                    height: 1.5,
                    color: palette.textTertiary,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _LoginMethodTabs extends StatelessWidget {
  const _LoginMethodTabs({required this.method, required this.onChanged});

  final _LoginMethod method;
  final ValueChanged<_LoginMethod> onChanged;

  @override
  Widget build(BuildContext context) {
    final AppStrings s = AppStrings.of(context);
    final AppPalette palette = context.palette;
    final bool dark = context.isDark;
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: palette.surfaceSubtle,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: palette.border.withValues(alpha: 0.9)),
      ),
      child: Row(
        children: <Widget>[
          Expanded(
            child: _LoginMethodTab(
              key: const ValueKey<String>('login-tab-qr'),
              icon: Icons.qr_code_2_rounded,
              label: s.loginTabQr,
              selected: method == _LoginMethod.qr,
              onTap: () => onChanged(_LoginMethod.qr),
              dark: dark,
              palette: palette,
            ),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: _LoginMethodTab(
              key: const ValueKey<String>('login-tab-cookie'),
              icon: Icons.cookie_outlined,
              label: s.loginTabCookie,
              selected: method == _LoginMethod.cookie,
              onTap: () => onChanged(_LoginMethod.cookie),
              dark: dark,
              palette: palette,
            ),
          ),
        ],
      ),
    );
  }
}

class _LoginMethodTab extends StatelessWidget {
  const _LoginMethodTab({
    super.key,
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
    required this.dark,
    required this.palette,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final bool dark;
  final AppPalette palette;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(10),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            curve: Curves.easeOut,
            padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 6),
            decoration: BoxDecoration(
              color: selected ? palette.surface : Colors.transparent,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: selected ? palette.border : Colors.transparent,
              ),
              boxShadow: selected
                  ? <BoxShadow>[
                      BoxShadow(
                        color: palette.shadow.withValues(
                          alpha: dark ? 0.30 : 0.07,
                        ),
                        blurRadius: 8,
                        offset: const Offset(0, 2),
                      ),
                    ]
                  : const <BoxShadow>[],
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                Icon(
                  icon,
                  size: 16,
                  color: selected ? palette.primary : palette.textSecondary,
                ),
                const SizedBox(width: 7),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      height: 1.25,
                      fontWeight: FontWeight.w600,
                      color: selected
                          ? palette.textPrimary
                          : palette.textSecondary,
                    ),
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

// -----------------------------------------------------------------------------
// QR login
// -----------------------------------------------------------------------------

/// Fixed ink colours for the always-white QR tile (readable in both themes).
abstract final class _QrInk {
  static const Color primary = Color(0xFF1F5FE0);
  static const Color teal = Color(0xFF0F766E);
  static const Color danger = Color(0xFFDC2626);
  static const Color secondary = Color(0xFF5A6A82);
  static const Color tertiary = Color(0xFF8996AB);
  static const Color placeholderBg = Color(0xFFF6F8FC);
  static const Color placeholderBorder = Color(0xFFE4E9F2);
}

class _QrLoginPanel extends ConsumerStatefulWidget {
  const _QrLoginPanel({
    super.key,
    this.addAccount = false,
    this.onAddAccountCompleted,
  });

  final bool addAccount;
  final ValueChanged<AuthUser?>? onAddAccountCompleted;

  @override
  ConsumerState<_QrLoginPanel> createState() => _QrLoginPanelState();
}

class _QrLoginPanelState extends ConsumerState<_QrLoginPanel> {
  static const Duration _pollInterval = Duration(seconds: 2);

  QrLoginSession? _session;
  Uint8List? _imageBytes;
  QrLoginStatus? _status;
  String? _errorText;
  Timer? _timer;
  bool _starting = true;
  bool _completed = false;
  int _activePolls = 0;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    final int generation = ++_generation;
    unawaited(_begin(generation));
  }

  @override
  void dispose() {
    _generation++;
    _timer?.cancel();
    _timer = null;
    super.dispose();
  }

  void _restart() {
    final int generation = ++_generation;
    _timer?.cancel();
    _timer = null;
    _completed = false;
    setState(() {
      _starting = true;
      _session = null;
      _imageBytes = null;
      _status = null;
      _errorText = null;
    });
    unawaited(_begin(generation));
  }

  Future<void> _begin(int generation) async {
    try {
      final QrLoginSession session = await ref
          .read(authControllerProvider.notifier)
          .startQrLogin();
      if (!mounted || generation != _generation) return;
      final Uint8List? bytes = session.decodeImageBytes();
      setState(() {
        _starting = false;
        _session = session;
        _imageBytes = bytes;
        _status = const QrLoginStatus(state: QrLoginState.waiting);
        _errorText = null;
      });
      _schedule(generation);
    } catch (error) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _starting = false;
        _errorText = authErrorText(error, AppStrings.of(context));
      });
    }
  }

  void _schedule(int generation) {
    _timer?.cancel();
    _timer = null;
    if (!mounted || generation != _generation || _completed) return;
    _timer = Timer(_pollInterval, () {
      _timer = null;
      unawaited(_poll(generation));
    });
  }

  Future<void> _poll(int generation) async {
    if (!mounted || generation != _generation || _completed) {
      return;
    }
    // A poll from an earlier session may still be in flight after a refresh.
    // Never start a second concurrent request; wait one more interval.
    if (_activePolls > 0) {
      _schedule(generation);
      return;
    }
    final QrLoginSession? session = _session;
    if (session == null) return;
    _activePolls++;
    try {
      final QrLoginStatus status = await ref
          .read(authControllerProvider.notifier)
          .pollQrLogin(session.sign, addAccount: widget.addAccount);
      if (!mounted || generation != _generation) return;
      if (status.state == QrLoginState.success) {
        _completed = true;
        _timer?.cancel();
        _timer = null;
        setState(() => _status = status);
        if (widget.addAccount) {
          // AuthController already stored the new active user and reset the
          // per-account caches; return to the account manager sheet.
          widget.onAddAccountCompleted?.call(status.user);
        }
        // Normal sign-in: the app gate replaces this page with the workspace
        // on the next frame.
        return;
      }
      if (status.state == QrLoginState.expired ||
          status.state == QrLoginState.failed) {
        _completed = true;
        _timer?.cancel();
        _timer = null;
        setState(() => _status = status);
        return;
      }
      setState(() => _status = status);
      _schedule(generation);
    } catch (error) {
      if (!mounted || generation != _generation) return;
      _completed = true;
      _timer?.cancel();
      _timer = null;
      setState(() {
        _errorText = authErrorText(error, AppStrings.of(context));
      });
    } finally {
      _activePolls--;
    }
  }

  Future<void> _openSignInLink(String url, AppStrings s) async {
    final Uri? uri = Uri.tryParse(url.trim());
    if (uri == null || !uri.hasScheme) {
      _showLoginSnack(context, s.loginQrOpenLinkFailed);
      return;
    }
    bool opened = false;
    try {
      opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      opened = false;
    }
    if (!mounted) return;
    if (!opened) {
      _showLoginSnack(context, s.loginQrOpenLinkFailed);
    }
  }

  @override
  Widget build(BuildContext context) {
    final AppStrings s = AppStrings.of(context);
    final AppPalette palette = context.palette;
    final QrLoginState state = _status?.state ?? QrLoginState.waiting;
    final bool hasSession = _session != null;
    final bool imageInvalid = hasSession && _imageBytes == null;
    final bool pollFailed = _errorText != null && hasSession;
    final String? url = _session?.qrcodeUrl.trim();
    final bool hasLink = url != null && url.isNotEmpty;
    final bool terminalFailure =
        pollFailed ||
        state == QrLoginState.expired ||
        state == QrLoginState.failed;
    final bool needsAttention =
        _errorText != null || terminalFailure || imageInvalid;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Center(
          child: _QrFrame(
            starting: _starting,
            hasSession: hasSession,
            imageBytes: _imageBytes,
            state: state,
            pollFailed: pollFailed,
            strings: s,
          ),
        ),
        const SizedBox(height: 14),
        Center(child: _buildHint(s, state, hasSession, pollFailed, palette)),
        const SizedBox(height: 10),
        Wrap(
          alignment: WrapAlignment.center,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 4,
          runSpacing: 2,
          children: <Widget>[
            if (needsAttention && !_starting)
              FilledButton.tonalIcon(
                key: const ValueKey<String>('login-qr-refresh'),
                onPressed: _restart,
                icon: const Icon(Icons.refresh_rounded, size: 17),
                label: Text(s.loginQrRefresh),
              )
            else
              TextButton.icon(
                key: const ValueKey<String>('login-qr-refresh'),
                onPressed: _starting ? null : _restart,
                icon: const Icon(Icons.refresh_rounded, size: 16),
                label: Text(s.loginQrRefresh),
              ),
            if (hasLink)
              TextButton.icon(
                key: const ValueKey<String>('login-qr-open-link'),
                onPressed: () {
                  unawaited(_openSignInLink(url, s));
                },
                icon: const Icon(Icons.open_in_new_rounded, size: 15),
                label: Text(s.loginQrOpenLink),
              ),
          ],
        ),
      ],
    );
  }

  Widget _buildHint(
    AppStrings s,
    QrLoginState state,
    bool hasSession,
    bool pollFailed,
    AppPalette palette,
  ) {
    if (_starting) {
      return _QrHint(
        icon: Icons.qr_code_2_rounded,
        color: palette.primary,
        title: s.loginQrLoading,
      );
    }
    if (_errorText != null) {
      return _QrHint(
        icon: Icons.error_outline_rounded,
        color: palette.danger,
        title: _errorText!,
      );
    }
    if (!hasSession) {
      return _QrHint(
        icon: Icons.error_outline_rounded,
        color: palette.danger,
        title: s.loginQrFailed,
      );
    }
    if (pollFailed) {
      return _QrHint(
        icon: Icons.error_outline_rounded,
        color: palette.danger,
        title: s.loginQrFailed,
      );
    }
    return switch (state) {
      QrLoginState.waiting => _QrHint(
        icon: Icons.qr_code_scanner_rounded,
        color: palette.primary,
        title: s.loginQrWaiting,
        subtitle: s.loginQrWaitingHint,
      ),
      QrLoginState.scanned => _QrHint(
        icon: Icons.phone_iphone_rounded,
        color: palette.warning,
        title: s.loginQrScanned,
      ),
      QrLoginState.success => _QrHint(
        icon: Icons.check_circle_rounded,
        color: palette.success,
        title: s.loginQrSuccess,
      ),
      QrLoginState.expired => _QrHint(
        icon: Icons.timer_off_outlined,
        color: palette.textSecondary,
        title: s.loginQrExpired,
      ),
      QrLoginState.failed => _QrHint(
        icon: Icons.error_outline_rounded,
        color: palette.danger,
        title: _status?.reason?.trim().isNotEmpty ?? false
            ? _status!.reason!.trim()
            : s.loginQrFailed,
      ),
    };
  }
}

class _QrFrame extends StatelessWidget {
  const _QrFrame({
    required this.starting,
    required this.hasSession,
    required this.imageBytes,
    required this.state,
    required this.pollFailed,
    required this.strings,
  });

  final bool starting;
  final bool hasSession;
  final Uint8List? imageBytes;
  final QrLoginState state;
  final bool pollFailed;
  final AppStrings strings;

  @override
  Widget build(BuildContext context) {
    final Widget base;
    if (starting) {
      base = const Center(
        child: SizedBox(
          width: 26,
          height: 26,
          child: CircularProgressIndicator(
            strokeWidth: 2.4,
            color: _QrInk.primary,
          ),
        ),
      );
    } else if (!hasSession) {
      base = const _QrPlaceholder(icon: Icons.qr_code_2_rounded, label: null);
    } else if (imageBytes == null) {
      base = _QrPlaceholder(
        icon: Icons.broken_image_outlined,
        label: strings.loginQrInvalidImage,
      );
    } else {
      base = Image.memory(
        imageBytes!,
        key: const ValueKey<String>('login-qr-image'),
        fit: BoxFit.contain,
        filterQuality: FilterQuality.none,
        gaplessPlayback: true,
        semanticLabel: strings.loginQrImageLabel,
        errorBuilder: (BuildContext context, Object error, StackTrace? stack) {
          return _QrPlaceholder(
            icon: Icons.broken_image_outlined,
            label: strings.loginQrInvalidImage,
          );
        },
      );
    }

    String? badge;
    IconData badgeIcon = Icons.hourglass_empty_rounded;
    Color badgeColor = _QrInk.secondary;
    if (!starting && hasSession) {
      if (pollFailed || state == QrLoginState.failed) {
        badge = strings.loginQrFailedBadge;
        badgeIcon = Icons.error_outline_rounded;
        badgeColor = _QrInk.danger;
      } else if (state == QrLoginState.expired) {
        badge = strings.loginQrExpiredBadge;
        badgeIcon = Icons.timer_off_outlined;
        badgeColor = _QrInk.secondary;
      } else if (state == QrLoginState.scanned ||
          state == QrLoginState.success) {
        badge = strings.loginQrScannedBadge;
        badgeIcon = Icons.mark_email_read_rounded;
        badgeColor = _QrInk.teal;
      }
    }

    return Container(
      width: 224,
      height: 224,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: _QrInk.placeholderBorder),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: const Color(0xFF14213D).withValues(alpha: 0.10),
            blurRadius: 18,
            offset: const Offset(0, 7),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(11),
        child: Stack(
          fit: StackFit.expand,
          children: <Widget>[
            base,
            if (badge != null)
              Container(
                color: Colors.white.withValues(alpha: 0.90),
                alignment: Alignment.center,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Icon(badgeIcon, size: 34, color: badgeColor),
                    const SizedBox(height: 8),
                    Text(
                      badge,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: badgeColor,
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _QrPlaceholder extends StatelessWidget {
  const _QrPlaceholder({required this.icon, required this.label});

  final IconData icon;
  final String? label;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: _QrInk.placeholderBg,
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(icon, size: 42, color: _QrInk.tertiary),
            if (label != null) ...<Widget>[
              const SizedBox(height: 8),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Text(
                  label!,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 11.2,
                    height: 1.5,
                    color: _QrInk.secondary,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _QrHint extends StatelessWidget {
  const _QrHint({
    required this.icon,
    required this.color,
    required this.title,
    this.subtitle,
  });

  final IconData icon;
  final Color color;
  final String title;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    return ConstrainedBox(
      key: const ValueKey<String>('login-qr-status'),
      constraints: const BoxConstraints(maxWidth: 330),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(icon, size: 16, color: color),
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 12.4,
                    height: 1.45,
                    fontWeight: FontWeight.w600,
                    color: palette.textPrimary,
                  ),
                ),
                if (subtitle != null) ...<Widget>[
                  const SizedBox(height: 2),
                  Text(
                    subtitle!,
                    style: TextStyle(
                      fontSize: 11,
                      height: 1.45,
                      color: palette.textTertiary,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// Cookie login
// -----------------------------------------------------------------------------

class _CookieLoginPanel extends ConsumerStatefulWidget {
  const _CookieLoginPanel({
    super.key,
    this.addAccount = false,
    this.onAddAccountCompleted,
  });

  final bool addAccount;
  final ValueChanged<AuthUser?>? onAddAccountCompleted;

  @override
  ConsumerState<_CookieLoginPanel> createState() => _CookieLoginPanelState();
}

class _CookieLoginPanelState extends ConsumerState<_CookieLoginPanel> {
  final TextEditingController _controller = TextEditingController();
  bool _submitting = false;
  String? _fieldError;
  String? _serverError;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _paste(AppStrings s) async {
    try {
      final ClipboardData? data = await Clipboard.getData(Clipboard.kTextPlain);
      if (!mounted) return;
      final String text = data?.text?.trim() ?? '';
      if (text.isEmpty) {
        _showLoginSnack(context, s.loginClipboardEmpty);
        return;
      }
      _controller.value = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      );
      setState(() {
        _fieldError = null;
        _serverError = null;
      });
    } catch (_) {
      if (!mounted) return;
      _showLoginSnack(context, s.loginClipboardFailed);
    }
  }

  Future<void> _submit() async {
    if (_submitting) return;
    final AppStrings s = AppStrings.of(context);
    final String cookies = _controller.text.trim();
    if (cookies.isEmpty) {
      setState(() {
        _fieldError = s.loginCookieEmpty;
        _serverError = null;
      });
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _submitting = true;
      _fieldError = null;
      _serverError = null;
    });
    try {
      final CookieLoginResult result = await ref
          .read(authControllerProvider.notifier)
          .loginWithCookies(cookies);
      if (widget.addAccount) {
        if (!mounted) return;
        // Success: AuthController stored the new active user and reset the
        // per-account caches; return to the account manager sheet.
        widget.onAddAccountCompleted?.call(result.user);
      }
      // Normal sign-in: AuthController stored the user and the gate swaps to
      // the workspace on the next frame, disposing this form.
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _serverError = authErrorText(error, AppStrings.of(context));
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final AppStrings s = AppStrings.of(context);
    final AppPalette palette = context.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        TextField(
          key: const ValueKey<String>('login-cookie-field'),
          controller: _controller,
          enabled: !_submitting,
          minLines: 3,
          maxLines: 5,
          keyboardType: TextInputType.multiline,
          textInputAction: TextInputAction.newline,
          autocorrect: false,
          enableSuggestions: false,
          onChanged: (_) {
            if (_fieldError != null || _serverError != null) {
              setState(() {
                _fieldError = null;
                _serverError = null;
              });
            }
          },
          style: TextStyle(
            fontSize: 12.4,
            height: 1.55,
            color: palette.textPrimary,
          ),
          decoration: InputDecoration(
            hintText: s.loginCookieFieldHint,
            hintMaxLines: 4,
            errorText: _fieldError,
            errorMaxLines: 2,
            filled: true,
            fillColor: palette.surfaceSubtle,
            contentPadding: const EdgeInsets.fromLTRB(14, 13, 14, 13),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: BorderSide(
                color: _fieldError != null ? palette.danger : palette.border,
              ),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: BorderSide(
                color: _fieldError != null ? palette.danger : palette.primary,
                width: 1.4,
              ),
            ),
            disabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: BorderSide(color: palette.border),
            ),
            errorBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: BorderSide(color: palette.danger),
            ),
            focusedErrorBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: BorderSide(color: palette.danger, width: 1.4),
            ),
          ),
        ),
        if (_serverError != null) ...<Widget>[
          const SizedBox(height: 10),
          Container(
            key: const ValueKey<String>('login-cookie-error'),
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
            decoration: BoxDecoration(
              color: palette.dangerSoft,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: palette.danger.withValues(alpha: 0.22)),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Padding(
                  padding: const EdgeInsets.only(top: 1),
                  child: Icon(
                    Icons.error_outline_rounded,
                    size: 16,
                    color: palette.danger,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _serverError!,
                    style: TextStyle(
                      fontSize: 12.2,
                      height: 1.5,
                      fontWeight: FontWeight.w500,
                      color: palette.danger,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 10),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            SizedBox(
              height: 16,
              child: Icon(
                Icons.shield_outlined,
                size: 14,
                color: palette.textTertiary,
              ),
            ),
            const SizedBox(width: 7),
            Expanded(
              child: Text(
                s.loginCookiePrivacy,
                style: TextStyle(
                  fontSize: 10.8,
                  height: 1.5,
                  color: palette.textTertiary,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        Row(
          children: <Widget>[
            OutlinedButton.icon(
              key: const ValueKey<String>('login-cookie-paste'),
              onPressed: _submitting
                  ? null
                  : () {
                      unawaited(_paste(AppStrings.of(context)));
                    },
              icon: const Icon(Icons.content_paste_rounded, size: 15),
              label: Text(s.loginCookiePaste),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(0, 44),
                padding: const EdgeInsets.symmetric(horizontal: 16),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: FilledButton.icon(
                key: const ValueKey<String>('login-cookie-submit'),
                onPressed: _submitting
                    ? null
                    : () {
                        unawaited(_submit());
                      },
                icon: _submitting
                    ? SizedBox(
                        width: 15,
                        height: 15,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Theme.of(
                            context,
                          ).colorScheme.onSurface.withValues(alpha: 0.54),
                        ),
                      )
                    : const Icon(Icons.login_rounded, size: 17),
                label: Text(
                  _submitting ? s.loginCookieSubmitting : s.loginCookieSubmit,
                ),
                style: FilledButton.styleFrom(
                  minimumSize: const Size(0, 44),
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

void _showLoginSnack(BuildContext context, String message) {
  final ScaffoldMessengerState? messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) return;
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
    );
}
