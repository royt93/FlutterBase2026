import 'package:flutter/material.dart';

import '../core/ad_manager.dart';
import '../core/ad_route_observer.dart';
import '../utils/async_epoch.dart';
import '../utils/safe_logger.dart';

/// Loading dialog shown before a fullscreen ad (inter / rewarded / app-open).
///
/// - Cannot be dismissed via back button, swipe, or tap outside
/// - Auto-dismisses after [durationMs] ms, then calls [onComplete]
///
/// The [durationMs] defaults to [AdManager]'s configured [AdConfig.loadingBufferMs].
class AdLoadingDialog {
  static const String _tag = 'AdLoadingDialog';

  /// Guard against concurrent calls (e.g. double-tap).
  /// If a dialog is already showing, the new call skips the dialog and
  /// immediately invokes [onComplete] — the caller still runs its ad flow.
  static bool _isShowingField = false;
  static bool get _isShowing => _isShowingField;
  static set _isShowing(bool value) {
    _isShowingField = value;
    isShowingNotifier.value = value;
  }

  /// Whether a loading dialog is currently on screen.
  /// Used by [AdManager.canShowInterstitial] / [canShowRewardedAd] to block
  /// a second ad flow while the first dialog buffer is still active.
  static bool get isShowing => _isShowing;

  /// T75 — reactive mirror of [isShowing], so [AdManager.fullscreenBusy]
  /// (and any other listener) can react to it without polling.
  static final ValueNotifier<bool> isShowingNotifier = ValueNotifier<bool>(
    false,
  );

  /// NavigatorState captured by [show] so [dismiss] can pop the right route.
  static NavigatorState? _activeNavigator;

  /// The exact [Route] this dialog pushed. Removed by identity (see
  /// [_removeDialogRoute]) instead of [NavigatorState.pop] — pop() always
  /// removes whatever route is currently topmost, so if some other modal
  /// (e.g. a bottom sheet triggered by an unrelated app flow) gets pushed on
  /// top of this dialog during the buffer window, a plain pop() would close
  /// that other route instead and strand this non-dismissable dialog on
  /// screen forever.
  static Route<void>? _activeRoute;

  /// Route the dialog was opened over, told when it becomes visible again.
  static ModalRoute<void>? _routeBelow;

  /// T115 — invalidated by [resetState]/[dismiss] to cancel any
  /// [showAdBuffer] timer still waiting on its `Future.delayed` — without
  /// this, a `resetState()` pop mid-buffer leaves the old timer to fire
  /// later and pop whatever route happens to be on top (a stranded/wrong-
  /// route pop). First production use of [AsyncEpoch] (see its own doc for
  /// why the rest of the SDK's ad-hoc generation counters aren't migrated
  /// yet).
  static final AsyncEpoch _epoch = AsyncEpoch();

  /// Reset static state — called by [AdManager.destroy()] to ensure
  /// _isShowing doesn't stay stuck true after a mid-dialog destroy.
  ///
  /// T13: if a dialog is still on screen, actively pop it first so a mid-dialog
  /// destroy/re-init can't strand a non-dismissable loading dialog on the
  /// navigator (which would then block a fresh dialog and freeze the UI).
  static void resetState() {
    final nav = _activeNavigator;
    final route = _activeRoute;
    final wasShowing = _isShowing;
    _isShowing = false;
    _activeNavigator = null;
    _activeRoute = null;
    _epoch.invalidate();
    if (!(wasShowing && nav != null && route != null)) _routeBelow = null;
    if (wasShowing && nav != null && route != null) {
      try {
        _removeDialogRoute(nav, route, resumeCovered: false);
      } catch (e) {
        SafeLogger.w(_tag, 'resetState: pop failed (navigator disposed?): $e');
      }
    }
  }

  /// Pushes the loading dialog content as a [DialogRoute] and remembers it
  /// (via [_activeRoute]) so it can later be removed by identity.
  static Route<void> _pushDialogRoute(BuildContext context) {
    final route = DialogRoute<void>(
      context: context,
      barrierDismissible: false,
      barrierColor: Colors.black.withValues(alpha: 0.72),
      builder: (ctx) => _AdLoadingDialogContent(
        loadingText: AdManager().config?.adLoadingMessage ?? 'Loading…',
      ),
    );
    final nav = Navigator.of(context, rootNavigator: true);
    // Read the real top route from the navigator: navigatorKey.currentContext
    // sits above every route, so ModalRoute.of(context) is null there.
    Route<dynamic>? top;
    nav.popUntil((r) {
      top = r;
      return true;
    });
    nav.push(route);
    _routeBelow = top is ModalRoute<void> ? top as ModalRoute<void> : null;
    return route;
  }

  /// Removes [route] by identity instead of [NavigatorState.pop] — see the
  /// [_activeRoute] doc comment for why identity matters here.
  static void _removeDialogRoute(NavigatorState nav, Route<void> route,
      {bool resumeCovered = true}) {
    final below = _routeBelow;
    _routeBelow = null;
    nav.removeRoute(route);
    // RouteObserver only reacts to didPop, never to removeRoute, so a banner
    // that was disposed when this dialog opened would stay blank. Skipped on
    // teardown, and when the observer never saw the dialog's push (it only
    // sends didPopNext for a didPushNext it delivered).
    if (!resumeCovered ||
        below == null ||
        !below.isCurrent ||
        !identical(adRouteObserver.navigator, nav)) {
      return;
    }
    try {
      adRouteObserver.didPop(route, below);
    } catch (e) {
      SafeLogger.w(_tag, 'resume notification failed: $e');
    }
  }

  /// Show a non-dismissable loading dialog that stays up until [dismiss] is
  /// called. Unlike [showAdBuffer] there is **no timer** — the caller controls
  /// dismissal (e.g. once an on-demand ad load resolves). No-op if a dialog is
  /// already showing (keeps the `_isShowing` single-dialog invariant).
  static void show(BuildContext context) {
    if (_isShowing) {
      SafeLogger.w(_tag, 'show: ⚠️ dialog already showing, skipping');
      return;
    }
    // m5 — same shape as the MJ16 fix in showAdBuffer: raise the flag only
    // once the route exists. `_isShowing` feeds `_fullscreenBusyReason`, so a
    // throw here used to leave every fullscreen format blocked. The one caller
    // wraps this in try/catch + resetState(), but relying on that is fragile —
    // fix it where the invariant lives.
    final NavigatorState navigator;
    final Route<dynamic> route;
    try {
      navigator = Navigator.of(context, rootNavigator: true);
      route = _pushDialogRoute(context);
    } catch (e) {
      SafeLogger.e(_tag, 'show: could not present the dialog: $e');
      _isShowing = false;
      _activeNavigator = null;
      _activeRoute = null;
      _routeBelow = null;
      rethrow;
    }
    _isShowing = true;
    _activeNavigator = navigator;
    _activeRoute = route;
  }

  /// Dismiss a dialog opened by [show]. Safe no-op if nothing is showing.
  static void dismiss() {
    if (!_isShowing) return;
    final nav = _activeNavigator;
    final route = _activeRoute;
    _activeNavigator = null;
    _activeRoute = null;
    _isShowing = false;
    // MJ17 — invalidate any [showAdBuffer] timer still sleeping, exactly as
    // [resetState] does. Without this, that timer woke up, saw its generation
    // was still current, and ran its `finally` — clearing `_isShowing` /
    // `_activeNavigator` / `_activeRoute` that by then belonged to a NEWER
    // dialog. The new dialog was then unclosable: `barrierDismissible: false`
    // plus `PopScope(canPop: false)`, and dismiss() early-returns on
    // `!_isShowing`. The UI froze with no way out.
    _epoch.invalidate();
    try {
      if (nav != null && route != null) _removeDialogRoute(nav, route);
    } catch (e) {
      SafeLogger.e(_tag, 'dismiss: pop failed (navigator disposed?): $e');
    }
  }

  /// Show the buffer dialog and call [onComplete] after the delay.
  ///
  /// [onComplete] is **always** called — even if the context becomes unmounted
  /// during the delay — so callers must guard with `mounted` checks themselves.
  static Future<void> showAdBuffer(
    BuildContext context, {
    required VoidCallback onComplete,
    int? durationMs,
  }) async {
    final ms = durationMs ?? AdManager().config?.loadingBufferMs ?? 1000;

    // ✅ FIX 1: Concurrent guard — prevents double-tap from stacking two dialogs.
    // If two dialogs stack, the first navigator.pop() dismisses the WRONG dialog.
    if (_isShowing) {
      SafeLogger.w(
        _tag,
        'showAdBuffer: ⚠️ dialog already showing, skipping duplicate — calling onComplete immediately',
      );
      onComplete();
      return;
    }

    SafeLogger.d(_tag, 'showAdBuffer: showing dialog, bufferMs=$ms');

    // ✅ FIX 2 (from 1.0.8): capture NavigatorState BEFORE any async gap.
    // NavigatorState is owned by the navigator widget (lives at app root),
    // NOT by the screen's State. It survives even when the screen is disposed.
    // Old code: checked `context.mounted` AFTER await → if screen was disposed
    // during the wait, pop() was skipped → dialog hangs forever.
    //
    // MJ16 — `_isShowing = true` used to be set ABOVE this, and neither call
    // below was guarded. Both can throw (no Navigator in this context, a
    // deactivated widget), and every caller is fire-and-forget, so a throw
    // left `_isShowing` stuck true forever: `_fullscreenBusyReason` then
    // reported "ad loading buffer showing" for the rest of the session,
    // blocking ALL FOUR fullscreen formats — and `onComplete` never ran, so a
    // splash awaiting it hung too. Two changes: the flag is only raised once
    // the route actually exists, and a throw still honours the docstring's
    // promise that `onComplete` is always called.
    final NavigatorState navigator;
    final int myGen;
    final Route<dynamic> route;
    try {
      navigator = Navigator.of(context, rootNavigator: true);
      _epoch.invalidate();
      myGen = _epoch.token;
      route = _pushDialogRoute(context);
    } catch (e, st) {
      SafeLogger.e(_tag, 'showAdBuffer: could not present the dialog: $e\n$st');
      _isShowing = false;
      _activeNavigator = null;
      _activeRoute = null;
      _routeBelow = null;
      onComplete();
      return;
    }
    _isShowing = true;
    _activeNavigator = navigator;
    _activeRoute = route;

    await Future.delayed(Duration(milliseconds: ms));

    // ✅ FIX (T-stranded-dialog): resetState() may have already popped this
    // exact dialog (and invalidated the epoch) while we were asleep in the
    // delay above. If so, the dialog is gone and _isShowing/_activeNavigator
    // already belong to whatever came next — popping again here would close
    // an unrelated route.
    if (!_epoch.isCurrent(myGen)) {
      SafeLogger.d(
        _tag,
        'showAdBuffer: generation stale (resetState already handled this dialog), skipping pop',
      );
      onComplete();
      return;
    }

    // Always dismiss via pre-captured navigator/route — context.mounted is
    // irrelevant here. Removing by identity (not navigator.pop()) matters:
    // if some unrelated modal (e.g. a bottom sheet) got pushed on top of this
    // dialog during the buffer wait above, pop() would close THAT route
    // instead and strand this one on screen forever.
    SafeLogger.d(_tag, 'showAdBuffer: timer done, dismissing dialog');
    try {
      _removeDialogRoute(navigator, route);
      SafeLogger.d(_tag, 'showAdBuffer: dialog dismissed ✅');
    } catch (e) {
      // Only reachable if the navigator itself was disposed (app shutting down)
      SafeLogger.e(_tag, 'showAdBuffer: pop failed (navigator disposed?): $e');
    } finally {
      _isShowing = false;
      _activeNavigator = null;
      _activeRoute = null;
    }

    // Always call onComplete — screen-side callers guard with mounted/isDisposed
    SafeLogger.d(_tag, 'showAdBuffer: calling onComplete()');
    onComplete();
  }
}

class _AdLoadingDialogContent extends StatefulWidget {
  const _AdLoadingDialogContent({required this.loadingText});

  final String loadingText;

  @override
  State<_AdLoadingDialogContent> createState() =>
      _AdLoadingDialogContentState();
}

class _AdLoadingDialogContentState extends State<_AdLoadingDialogContent>
    with SingleTickerProviderStateMixin {
  AnimationController? _fadeController;
  Animation<double>? _fadeAnimation;

  @override
  void initState() {
    super.initState();
    final ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 180),
    );
    _fadeController = ctrl;
    _fadeAnimation = CurvedAnimation(parent: ctrl, curve: Curves.easeOut);
    ctrl.forward();
  }

  @override
  void dispose() {
    _fadeController?.dispose();
    _fadeController = null;
    _fadeAnimation = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final fade = _fadeAnimation;
    // CRITICAL: wrap in Material so the Text below inherits the host app's
    // DefaultTextStyle (theme font) — without it Flutter falls back to a
    // blocky raw-renderer font with red underlines (the "yellow-text-on-red-
    // underline debug look") and the dialog renders broken.
    // Barrier is a dark scrim whatever the host theme, so content stays light
    // (theme-based tinting rendered black-on-dark, 1.43:1 contrast).
    const base = Colors.white;
    return Material(
      type: MaterialType.transparency,
      child: PopScope(
        canPop: false,
        child: fade == null
            ? const SizedBox.shrink()
            : FadeTransition(
                opacity: fade,
                child: Center(
                  child: Container(
                    constraints: const BoxConstraints(
                      minWidth: 120,
                      maxWidth: 200,
                      minHeight: 120,
                    ),
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    decoration: BoxDecoration(
                      color: base.withValues(alpha: 0.10),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                        color: base.withValues(alpha: 0.18),
                        width: 1.2,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.30),
                          blurRadius: 24,
                          spreadRadius: 2,
                        ),
                      ],
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        SizedBox(
                          width: 44,
                          height: 44,
                          child: CircularProgressIndicator(
                            strokeWidth: 3.5,
                            valueColor: AlwaysStoppedAnimation<Color>(
                              base.withValues(alpha: 0.90),
                            ),
                            backgroundColor: base.withValues(alpha: 0.18),
                          ),
                        ),
                        const SizedBox(height: 14),
                        Text(
                          widget.loadingText,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: base.withValues(alpha: 0.82),
                            fontSize: 13,
                            fontWeight: FontWeight.w500,
                            letterSpacing: 0.3,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
      ),
    );
  }
}
