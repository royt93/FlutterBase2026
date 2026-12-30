import 'dart:async';

import 'package:applovin_max/applovin_max.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:visibility_detector/visibility_detector.dart';

import '../adapters/applovin_ad_revenue.dart';
import '../compliance/ad_flight_recorder.dart';
import '../core/ad_manager.dart';
import '../core/ad_route_observer.dart';
import '../core/ad_safety_config.dart';
import '../state/ad_event.dart';
import '../state/ad_placement.dart';
import '../state/ad_slot.dart';
import '../utils/safe_logger.dart';
import 'banner_ad_widget.dart' show HouseAdItem, HouseAdSlot;
import 'inline_ad_controller.dart';
import 'shimmer_view.dart';

/// MREC (medium rectangle, 300x250) ad widget — provider-agnostic.
///
/// Unlike [BannerAdWidget], MREC has a fixed native size on both providers.
///
/// Place anywhere in your screen tree:
/// ```dart
/// Column(children: [buildMrec(), ...])     // inside an AdScreenState
/// // or directly:
/// const MrecAdWidget()
/// ```
///
/// See [BannerAdWidget] for the `TickerMode`/`IndexedStack` visibility notes.
class MrecAdWidget extends StatefulWidget {
  const MrecAdWidget({
    super.key,
    this.placement = AdPlacement.unspecified,
    this.active,
    this.controller,
    this.houseAd,
    this.houseAdDelay = const Duration(seconds: 10),
  }) : assert(
          active == null || controller == null,
          'Pass either active or controller, not both — controller owns '
          'pause/resume once attached.',
        );

  /// T107 — tags this instance for analytics/per-placement caps, same as
  /// the `placement` param on `showInterstitialAd`/`showRewardedAd`.
  final AdPlacement placement;

  /// Manual visibility override — see `BannerAdWidget.active`'s doc comment;
  /// this widget follows the identical pattern.
  final bool? active;

  /// T201 — imperative refresh/pause/resume/status handle for this ONE
  /// instance. Mutually exclusive with [active] (asserted in the
  /// constructor) — see `BannerAdWidget.controller`'s doc comment.
  final InlineAdController? controller;

  /// T240 — local fallback shown after [houseAdDelay] of sustained no-fill,
  /// offline, or gated state, same contract as `BannerAdWidget.houseAd`.
  final HouseAdItem? houseAd;

  /// See `BannerAdWidget.houseAdDelay`'s doc comment — identical contract.
  final Duration houseAdDelay;

  @override
  State<MrecAdWidget> createState() => _MrecAdWidgetState();
}

class _MrecAdWidgetState extends State<MrecAdWidget>
    with RouteAware
    implements InlineAdControllerTarget {
  static const String _tag = 'MrecAdWidget';

  final ValueNotifier<bool> _initStarted = ValueNotifier<bool>(false);
  final ValueNotifier<bool> _allowed = ValueNotifier<bool>(false);

  ModalRoute<void>? _subscribedRoute;

  bool _initScheduled = false;

  /// AdMob only: true while this route is the top route.
  final ValueNotifier<bool> _admobIsTop = ValueNotifier<bool>(false);

  /// Round-31 audit fix (MAJOR) — see `BannerAdWidget`'s matching field
  /// for the full reasoning (IndexedStack/PageView tab switches keep this
  /// widget mounted with no route change to key off).
  bool? _lastTickerMode;

  /// Round-39 audit fix (MAJOR) — see `BannerAdWidget`'s matching field for
  /// the full reasoning.
  bool? _lastEffectiveVisible;

  /// Round-39 audit re-review (MAJOR, independent Gemini pass) — see
  /// `BannerAdWidget._bannerInitCalled`'s doc comment for the full reasoning;
  /// this widget follows the identical pattern.
  bool _mrecInitCalled = false;

  /// T231 — recorder-only transition dedup, independent of
  /// [_lastEffectiveVisible] (see BannerAdWidget's twin): manual overrides still
  /// need REAL on-screen evidence from [VisibilityDetector].
  bool? _lastFlightRecorderVisible;
  Offset _lastFlightRecorderOrigin = Offset.zero;
  Size _lastFlightRecorderSize = Size.zero;

  /// The recorder that holds the open `mrecVisible` interval (see
  /// BannerAdWidget's twin), so [dispose] closes against the right chain.
  AdFlightRecorder? _lastFlightRecorderInstance;

  /// Mirrors BannerAdWidget's getter: the recorder and the dispose-time close
  /// agree on whether house-ad content is on screen.
  bool get _isShowingHouseAdFallback =>
      widget.houseAd != null &&
      (!_allowed.value || AdManager().mrecHasError(this).value);

  void _recordFlightRecorderVisibility(VisibilityInfo info) {
    final recorder = AdManager().flightRecorder;
    if (recorder == null) return;
    // T240: house content is not provider evidence; the state that picks the
    // fallback branch also gates recorder writes.
    if (_isShowingHouseAdFallback) {
      return;
    }
    _lastVisibilityInfo = info;
    // L-01: a shimmer is not a shown ad (same rule as native, T236).
    final visible =
        info.visibleFraction > 0 && AdManager().mrecIsLoaded(this).value;
    if (_lastFlightRecorderVisible == visible) return;
    if (_lastFlightRecorderVisible == null && !visible) {
      _lastFlightRecorderVisible = false;
      return;
    }
    _lastFlightRecorderVisible = visible;
    final box = context.findRenderObject();
    final origin = (box is RenderBox && box.attached)
        ? box.localToGlobal(Offset.zero)
        : Offset.zero;
    final size = (box is RenderBox) ? box.size : Size.zero;
    if (visible) {
      _lastFlightRecorderOrigin = origin;
      _lastFlightRecorderSize = size;
      _lastFlightRecorderInstance = recorder;
    }
    unawaited(AdManager().recordFlightRecorderEvent(
      label: visible ? 'mrecVisible' : 'mrecHidden',
      type: AdSlotType.mrec,
      placement: widget.placement,
      viewabilityFraction: info.visibleFraction,
      screenX: origin.dx,
      screenY: origin.dy,
      widthPx: size.width,
      heightPx: size.height,
    ));
  }

  VisibilityInfo? _lastVisibilityInfo;
  ValueListenable<bool>? _isLoadedSub;

  void _recheckVisibilityAfterLoad() {
    final info = _lastVisibilityInfo;
    if (mounted && info != null) _recordFlightRecorderVisibility(info);
  }

  void _subscribeIsLoaded() {
    final n = AdManager().mrecIsLoaded(this);
    if (identical(n, _isLoadedSub)) return;
    _isLoadedSub?.removeListener(_recheckVisibilityAfterLoad);
    (_isLoadedSub = n).addListener(_recheckVisibilityAfterLoad);
  }

  void _onVisibilityChanged(VisibilityInfo info) {
    // See `BannerAdWidget._onVisibilityChanged`'s doc comment for why this
    // must be checked explicitly here.
    if (!mounted) return;
    _subscribeIsLoaded();
    _recordFlightRecorderVisibility(info);
    if (widget.active != null || widget.controller != null) return;
    _applyVisibility(info.visibleFraction > 0);
  }

  // ─── InlineAdControllerTarget (T201) ────────────────────────────────────

  @override
  void controllerRefresh() {
    if (!mounted) return;
    // Audit finding (self-review) — see BannerAdWidget.controllerRefresh's
    // matching comment: refresh() must not silently resume a paused slot.
    if (_pausedByController) {
      SafeLogger.d(_tag, 'controllerRefresh ⏭️ paused');
      return;
    }
    final mgr = AdManager();
    if (!mgr.canLoadMrec(this)) {
      SafeLogger.d(_tag, 'controllerRefresh ⏭️ cooldown');
      return;
    }
    SafeLogger.d(_tag, 'controllerRefresh — reloading');
    mgr.disposeMrecInstance(this);
    _allowed.value = false;
    _initMrec(context);
  }

  @override
  void controllerSetPaused(bool paused) {
    if (!mounted) return;
    _applyVisibility(!paused);
    // T201 — see BannerAdWidget.controllerSetPaused's matching comment.
    WidgetsBinding.instance.scheduleFrame();
  }

  /// T201 — see `BannerAdWidget._pausedByController`'s doc comment.
  bool get _pausedByController =>
      widget.controller?.status == InlineAdControllerStatus.paused;

  void _applyVisibility(bool visible) {
    final last = _lastEffectiveVisible;
    _lastEffectiveVisible = visible;
    if (last == visible) return;
    if (visible) {
      if (!_mrecInitCalled) {
        _initMrec(context);
      } else if (last != null) {
        didPopNext();
      }
    } else {
      if (_mrecInitCalled) didPushNext();
    }
  }

  @override
  void didUpdateWidget(MrecAdWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    final active = widget.active;
    if (active != null) _applyVisibility(active);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller?.detach(this);
      widget.controller?.attach(this);
    }
  }

  @override
  void initState() {
    super.initState();
    SafeLogger.d(_tag, 'initState');
    widget.controller?.attach(this);
    AdManager().canRequestAdsListenable.addListener(_onCanRequestAdsChanged);
    // M1 — withdrawing personalisation does NOT close the canRequestAds gate,
    // so the listener above never fires for it and this widget would keep
    // showing (and refreshing) an ad loaded under the old consent.
    AdManager()
        .personalisationRevision
        .addListener(_onPersonalisationWithdrawn);
    AdManager().fullscreenBusy.addListener(_onFullscreenBusyChanged);
  }

  bool get _fullscreenAdShowing {
    final a = AdManager().adapter;
    return a != null &&
        (a.appOpenSlot.isShowing ||
            a.interstitialSlot.isShowing ||
            a.rewardedSlot.isShowing ||
            a.rewardedInterstitialSlot.isShowing);
  }

  bool _initDeferredForFullscreen = false;

  // As BannerAdWidget: after a real route-away, reload 5 s after the last request.
  int _lastRequestMs = 0;
  bool _goneByRouteAway = false;

  /// See BannerAdWidget's twin: a live AdMob ad was disposed by the hide path.
  bool _awaitingRouteResume = false;
  Timer? _returnReloadTimer;

  void _onFullscreenBusyChanged() {
    if (!_initDeferredForFullscreen || !mounted || _fullscreenAdShowing) return;
    _initDeferredForFullscreen = false;
    if (_allowed.value ||
        _initScheduled ||
        widget.active == false ||
        _pausedByController ||
        _lastTickerMode == false ||
        _subscribedRoute?.isCurrent == false) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _initMrec(context);
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  /// M1 — drop the live instance so the next load carries the new consent,
  /// then re-run init. Mirrors the gate-closed path below, which is the only
  /// mechanism in this widget that reliably replaces a mounted ad.
  void _onPersonalisationWithdrawn() {
    if (!mounted) return;
    final mgr = AdManager();
    SafeLogger.w(
        _tag, '🔒 personalisation withdrawn — replacing mounted MREC instance');
    _closeFlightRecorderVisibilityForUnmount();
    mgr.disposeMrecInstance(this);
    _allowed.value = false;
    if (!mgr.canRequestAds || !mgr.isInitialised || mgr.isVIPMember()) return;
    // Round-39 audit re-review (MAJOR) — see BannerAdWidget's matching
    // comment: this consent-driven reinit path is independent of the
    // active-param gate and must respect it too.
    if (widget.active == false || _pausedByController) return;
    // Covered by another route: didPopNext reloads on return, and a hidden
    // AdMob view has no pause API (it would keep refreshing under the route).
    if (_subscribedRoute?.isCurrent == false ||
        _lastTickerMode == false ||
        _awaitingRouteResume) {
      return; // covered, hidden or scrolled away: loads when shown again
    }
    if (_initScheduled) return;
    _initScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _initScheduled = false;
      if (!mounted) return;
      _initMrec(context);
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  void _onCanRequestAdsChanged() {
    final mgr = AdManager();
    if (mgr.canRequestAds) {
      _goneByRouteAway = false;
      if (!_allowed.value &&
          !_initScheduled &&
          mgr.isInitialised &&
          !mgr.isVIPMember() &&
          widget.active != false &&
          !_pausedByController &&
          _subscribedRoute?.isCurrent != false &&
          _lastTickerMode != false &&
          !_awaitingRouteResume) {
        _initScheduled = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _initScheduled = false;
          if (!mounted) return;
          _initMrec(context);
        });
        // Fired from AdManager state, not build: schedule a frame or the
        // post-frame callback can sit queued and the reload never happens.
        WidgetsBinding.instance.scheduleFrame();
      }
      return;
    }
    if (_allowed.value) {
      SafeLogger.w(
          _tag, '🔒 consent gate closed — disposing mounted mrec instance');
      _closeFlightRecorderVisibilityForUnmount();
      mgr.disposeMrecInstance(this);
      _allowed.value = false;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route != _subscribedRoute) {
      if (_subscribedRoute != null) adRouteObserver.unsubscribe(this);
      _subscribedRoute = route;
      if (route != null) {
        adRouteObserver.subscribe(this, route);
        SafeLogger.d(_tag,
            'RouteAware subscribed: ${route.settings.name ?? route.runtimeType}');
      }
    }
    // See `_lastTickerMode` and BannerAdWidget's matching hook (incl. why this
    // stays on the deprecated `of`).
    // ignore: deprecated_member_use
    final tickerMode = TickerMode.of(context);
    final lastTickerMode = _lastTickerMode;
    _lastTickerMode = tickerMode;
    if (lastTickerMode != null && lastTickerMode != tickerMode) {
      if (!tickerMode) {
        didPushNext();
      } else {
        didPopNext();
      }
    }
    if (!_initStarted.value) {
      _initStarted.value = true;
      // Round-39 audit re-review (MAJOR) — mounting directly with
      // active: false must never load in the first place; see
      // BannerAdWidget's matching comment for the full reasoning.
      if (widget.active == false || _pausedByController) {
        _lastEffectiveVisible = false;
      } else if (!tickerMode) {
        // hidden: loads when TickerMode turns on
      } else {
        _initMrec(context);
      }
    }
  }

  void _initMrec(BuildContext ctx) {
    _mrecInitCalled = true;
    _initDeferredForFullscreen = false;
    final mgr = AdManager();
    if (!mgr.isInitialised) {
      SafeLogger.d(_tag, '_initMrec ⏭️ AdManager not initialised yet');
      return;
    }
    if (mgr.isVIPMember()) {
      SafeLogger.d(_tag, '_initMrec ⏭️ VIP');
      return;
    }
    if (!mgr.canRequestAds) {
      SafeLogger.d(_tag, '_initMrec ⏭️ consent not granted (UMP)');
      return;
    }
    if (!mgr.isConnected) {
      SafeLogger.d(_tag, '_initMrec ⏭️ offline');
      return;
    }
    if (mgr.isAdMobProvider && _fullscreenAdShowing) {
      SafeLogger.d(_tag, '_initMrec ⏭️ fullscreen ad showing, deferred');
      _initDeferredForFullscreen = true;
      return;
    }
    if (_goneByRouteAway) {
      final wait =
          5000 - (DateTime.now().millisecondsSinceEpoch - _lastRequestMs);
      if (wait > 0) {
        _returnReloadTimer?.cancel();
        _returnReloadTimer = Timer(Duration(milliseconds: wait), () {
          // Re-check what the callers check: covered/paused/hidden must win.
          if (!mounted ||
              !_admobIsTop.value ||
              widget.active == false ||
              _pausedByController ||
              _lastTickerMode == false ||
              _subscribedRoute?.isCurrent == false) {
            return;
          }
          _goneByRouteAway = false;
          _initMrec(context);
        });
        return;
      }
    }
    if (!mgr.canLoadMrec(this)) {
      SafeLogger.d(_tag, '_initMrec ⏭️ cooldown');
      return;
    }
    _goneByRouteAway = false;
    mgr.recordMrecLoad(this);
    _lastRequestMs = DateTime.now().millisecondsSinceEpoch;
    _allowed.value = true;

    if (mgr.isAdMobProvider) {
      final width = BoundedWidth.screenWidth(ctx);
      mgr.loadAdmobMrecIfNeeded(this, width);
    } else {
      // T65 (phase 3) — each MrecAdWidget instance now triggers its own
      // keyed preload on mount, mirroring BannerAdWidget.
      SafeLogger.d(_tag, '_initMrec [AppLovin] preloading own instance');
      mgr.preloadMrec(this);
    }
    // A reload swaps the isLoaded notifier; follow the new one next frame (the
    // adapter creates it lazily, and a fresh one must not appear mid-frame).
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        if (mounted) _subscribeIsLoaded();
      })
      ..scheduleFrame();
  }

  // ─── RouteAware hooks ────────────────────────────────────────────────────

  @override
  void didPush() {
    final mgr = AdManager();
    if (!mgr.isAdMobProvider) {
      // Round-32 QC — `setMrecRoutePaused` releases the route's hold through
      // the adapter's ownership bookkeeping; a direct write here once overrode
      // the `fullscreen` hold a launch App Open had just taken.
      mgr.setMrecRoutePaused(this, false);
    }
    // Also a widget mounted before initialize(): provider unknown then, so the
    // AdMob surface stayed blank. Same fix as BannerAdWidget.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _subscribedRoute?.isCurrent == false) return;
      _admobIsTop.value = true;
    });
    super.didPush();
  }

  @override
  void didPushNext() {
    final mgr = AdManager();
    if (!mgr.isAdMobProvider) {
      mgr.setMrecRoutePaused(this, true);
    } else if (_admobIsTop.value) {
      _admobIsTop.value = false;
      // No AdMob pause API: dispose; didPopNext requests a fresh one.
      _awaitingRouteResume = _allowed.value;
      mgr.disposeMrecInstance(this);
      _allowed.value = false;
      _goneByRouteAway = _subscribedRoute?.isCurrent == false;
    }
    super.didPushNext();
  }

  @override
  void didPopNext() {
    // T201 — see BannerAdWidget.didPopNext's matching comment: returning
    // to this route must not silently override a controller-driven pause.
    if (!_pausedByController) {
      final mgr = AdManager();
      if (!mgr.isAdMobProvider) {
        mgr.setMrecRoutePaused(this, false);
      } else if (!_admobIsTop.value) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          // See BannerAdWidget.didPopNext: stale queued resume must lose to
          // a later pause / active:false / covering route.
          if (_pausedByController ||
              widget.active == false ||
              _subscribedRoute?.isCurrent == false) {
            return;
          }
          _awaitingRouteResume = false;
          _admobIsTop.value = true;
          _initMrec(context);
        });
        // A post-frame callback alone does not request a frame; with nothing
        // else animating (no houseAd) the reload would wait for the next one.
        WidgetsBinding.instance.scheduleFrame();
      }
    }
    super.didPopNext();
  }

  @override
  void didPop() {
    if (_admobIsTop.value) _admobIsTop.value = false;
    super.didPop();
  }

  /// T241 — close the open flight-recorder `mrecHidden` interval before
  /// teardown (VisibilityDetector sends no final callback on disposal), using
  /// the last known bounds. Skipped while a house-ad fallback is on screen, and
  /// closed against [_lastFlightRecorderInstance], not the current recorder.
  void _closeFlightRecorderVisibilityForUnmount() {
    if (_lastFlightRecorderVisible != true) return;
    _lastFlightRecorderVisible = false;
    final recorder = _lastFlightRecorderInstance;
    if (recorder == null || _isShowingHouseAdFallback) return;
    unawaited(AdManager().closeFlightRecorderInterval(
      recorder,
      label: 'mrecHidden',
      type: AdSlotType.mrec,
      placement: widget.placement,
      screenX: _lastFlightRecorderOrigin.dx,
      screenY: _lastFlightRecorderOrigin.dy,
      widthPx: _lastFlightRecorderSize.width,
      heightPx: _lastFlightRecorderSize.height,
    ));
  }

  @override
  void dispose() {
    _closeFlightRecorderVisibilityForUnmount();
    _isLoadedSub?.removeListener(_recheckVisibilityAfterLoad);
    widget.controller?.detach(this);
    AdManager().canRequestAdsListenable.removeListener(_onCanRequestAdsChanged);
    AdManager()
        .personalisationRevision
        .removeListener(_onPersonalisationWithdrawn);
    AdManager().fullscreenBusy.removeListener(_onFullscreenBusyChanged);
    if (_subscribedRoute != null) adRouteObserver.unsubscribe(this);
    AdManager().disposeMrecInstance(this);
    _returnReloadTimer?.cancel();
    _admobIsTop.dispose();
    _initStarted.dispose();
    _allowed.dispose();
    super.dispose();
  }

  // ─── Build ───────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    // Round-39 — see `_onVisibilityChanged`. Keyed on this State object.
    return BoundedWidth(
      fallback: BoundedWidth.screenWidth(context),
      child: VisibilityDetector(
        key: ObjectKey(this),
        onVisibilityChanged: _onVisibilityChanged,
        child: _buildContent(context),
      ),
    );
  }

  Widget _buildContent(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: AdManager().initRevision,
      builder: (context, _, _) {
        // Round-39 audit re-review (MAJOR) — see BannerAdWidget's matching
        // comment: this destroy→reinit retry path is independent of the
        // active-param gate and must respect it too.
        if (!_allowed.value &&
            !_initScheduled &&
            AdManager().isInitialised &&
            widget.active != false &&
            !_pausedByController &&
            // Covered by another route: didPopNext reloads on return; a
            // rebuild while covered must not load under it.
            _subscribedRoute?.isCurrent != false &&
            _lastTickerMode != false &&
            !_awaitingRouteResume) {
          _initScheduled = true;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            _initScheduled = false;
            if (!mounted) return;
            _initMrec(context);
          });
        }
        final vip = AdManager().vip;
        final vipListenable = vip?.activeListenable ?? _kAlwaysFalse;
        return ValueListenableBuilder<bool>(
          valueListenable: vipListenable,
          builder: (context, isVip, _) {
            if (isVip) return const SizedBox.shrink();
            return ValueListenableBuilder<bool>(
              valueListenable: _allowed,
              builder: (context, allowed, _) {
                if (!allowed) {
                  // T306: a zero-area box never reports "visible" again, so keep
                  // a full-width frame while waiting to reload after a scroll-away.
                  if (_awaitingRouteResume &&
                      !_goneByRouteAway &&
                      widget.houseAd == null) {
                    return const SizedBox(width: double.infinity, height: 266);
                  }
                  return _buildHouseAdOrEmpty();
                }
                final mgr = AdManager();
                if (!mgr.isInitialised) return const SizedBox.shrink();
                return mgr.isAdMobProvider ? _buildAdmob() : _buildAppLovin();
              },
            );
          },
        );
      },
    );
  }

  /// Stub used when VipManager isn't available yet (before initialize).
  static final ValueNotifier<bool> _kAlwaysFalse = ValueNotifier<bool>(false);

  /// T240 — reuses `BannerAdWidget`'s [HouseAdSlot] verbatim (own timer/tap/
  /// teardown); the three blank-render sites this replaces are identical to
  /// BannerAdWidget's own (`!allowed`, AdMob `hasError`, AppLovin `hasError`).
  Widget _buildHouseAdOrEmpty() {
    final houseAd = widget.houseAd;
    if (houseAd == null) return const SizedBox.shrink();
    return HouseAdSlot(
      item: houseAd,
      delay: widget.houseAdDelay,
      logTag: 'MrecAdWidget',
    );
  }

  // ─── AdMob ───────────────────────────────────────────────────────────────

  Widget _buildAdmob() {
    return ValueListenableBuilder<bool>(
      valueListenable: _admobIsTop,
      builder: (context, isTop, _) {
        if (!isTop) {
          return ValueListenableBuilder<Size?>(
            valueListenable: AdManager().mrecAdSize(this),
            builder: (context, size, _) =>
                SizedBox(height: (size?.height ?? 250) + 16),
          );
        }
        return ValueListenableBuilder<bool>(
          valueListenable: AdManager().mrecHasError(this),
          builder: (context, hasError, _) {
            if (hasError) return _buildHouseAdOrEmpty();
            return ValueListenableBuilder<bool>(
              valueListenable: AdManager().mrecVisible(this),
              builder: (context, visible, _) {
                if (!visible) {
                  return ValueListenableBuilder<Size?>(
                    valueListenable: AdManager().mrecAdSize(this),
                    builder: (context, size, _) =>
                        SizedBox(height: (size?.height ?? 250) + 16),
                  );
                }
                return _MrecContainer(
                  isLoaded: AdManager().mrecIsLoaded(this),
                  adSize: AdManager().mrecAdSize(this),
                  active: widget.active ?? true,
                  child: () {
                    final view = AdManager().admobMrecView(this);
                    return view ?? const SizedBox.shrink();
                  },
                );
              },
            );
          },
        );
      },
    );
  }

  // ─── AppLovin ────────────────────────────────────────────────────────────

  Widget _buildAppLovin() {
    return ValueListenableBuilder<bool>(
      valueListenable: AdManager().mrecHasError(this),
      builder: (context, hasError, _) {
        if (hasError) return _buildHouseAdOrEmpty();
        return ValueListenableBuilder<Object?>(
          valueListenable: AdManager().mrecAdViewId(this),
          builder: (context, adViewId, _) {
            if (adViewId == null) {
              return _ShimmerOnlyMrecContainer(active: widget.active ?? true);
            }
            return _MrecContainer(
              isLoaded: AdManager().mrecIsLoaded(this),
              adSize: AdManager().mrecAdSize(this),
              active: widget.active ?? true,
              child: () => _AppLovinMaxMrecView(
                key: ValueKey(adViewId),
                adViewId: adViewId as AdViewId,
                ownerKey: this,
                mrecId: AdManager().appLovinMrecId,
                autoRefresh: AdManager().mrecAutoRefreshEnabled(this),
                placement: widget.placement,
              ),
            );
          },
        );
      },
    );
  }
}

class _MrecContainer extends StatelessWidget {
  const _MrecContainer({
    required this.isLoaded,
    required this.adSize,
    required this.child,
    this.active = true,
  });

  final bool active;

  final ValueListenable<bool> isLoaded;
  final ValueListenable<Size?> adSize;
  final Widget Function() child;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: isLoaded,
      builder: (context, loaded, _) {
        return ValueListenableBuilder<Size?>(
          valueListenable: adSize,
          builder: (context, size, _) {
            final h = size?.height ?? 250;
            return Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 8),
              alignment: Alignment.center,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    margin: const EdgeInsets.only(bottom: 4),
                    padding: loaded
                        ? const EdgeInsets.symmetric(horizontal: 4, vertical: 1)
                        : EdgeInsets.zero,
                    decoration: loaded
                        ? BoxDecoration(
                            color: const Color(0xFFFCCC3C),
                            borderRadius: BorderRadius.circular(2),
                          )
                        : null,
                    child: loaded
                        ? Semantics(
                            label: 'Advertisement',
                            excludeSemantics: true,
                            child: const Text(
                              'Ad',
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.bold,
                                color: Color(0xFF212121),
                                height: 1.1,
                              ),
                            ),
                          )
                        : ShimmerView(
                            cornerRadius: 2,
                            width: 20,
                            height: 13,
                            active: active,
                          ),
                  ),
                  SizedBox(
                    width: double.infinity,
                    height: h,
                    child: loaded
                        ? child()
                        : ShimmerView(
                            cornerRadius: 0,
                            width: double.infinity,
                            height: h,
                            active: active,
                          ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }
}

class _ShimmerOnlyMrecContainer extends StatelessWidget {
  const _ShimmerOnlyMrecContainer({this.active = true});

  final bool active;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 8),
      alignment: Alignment.center,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: ShimmerView(
                cornerRadius: 2, width: 20, height: 13, active: active),
          ),
          ShimmerView(
              cornerRadius: 0,
              width: double.infinity,
              height: 250,
              active: active),
        ],
      ),
    );
  }
}

/// AppLovin only — thin wrapper around `MaxAdView` sized for MREC.
class _AppLovinMaxMrecView extends StatelessWidget {
  const _AppLovinMaxMrecView({
    super.key,
    required this.adViewId,
    required this.ownerKey,
    required this.mrecId,
    required this.autoRefresh,
    required this.placement,
  });

  final AdViewId adViewId;

  /// The owning `_MrecAdWidgetState` (`this` from its build method) —
  /// round-33 (R33-03), same reasoning as `_AppLovinMaxAdView.ownerKey` in
  /// banner_ad_widget.dart.
  final Object ownerKey;
  final String mrecId;
  final ValueListenable<bool> autoRefresh;
  final AdPlacement placement;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: autoRefresh,
      builder: (context, refresh, _) {
        return MaxAdView(
          adUnitId: mrecId,
          adFormat: AdFormat.mrec,
          adViewId: adViewId,
          isAutoRefreshEnabled: refresh,
          listener: AdViewAdListener(
            onAdLoadedCallback: (ad) =>
                SafeLogger.d('MrecAdWidget', 'MaxAdView ✅ ${ad.networkName}'),
            onAdLoadFailedCallback: (id, err) =>
                SafeLogger.d('MrecAdWidget', 'MaxAdView ❌ ${err.code}'),
            onAdClickedCallback: (ad) {
              // Round-46 audit fix (R46-03) — see banner_ad_widget.dart's
              // identical guard: drop a late callback for an adViewId this
              // widget has since moved on from.
              if (isStaleAppLovinCallback(
                  AdManager().mrecAdViewId(ownerKey).value, adViewId)) {
                return;
              }
              SafeLogger.d('MrecAdWidget', 'MaxAdView 🎯 click');
              AdSafetyConfig.recordAdClick();
              AdManager().adapter?.eventSink?.call(AdClickEvent(
                    providerTag: '[AppLovin]',
                    type: AdSlotType.mrec,
                    placement: placement,
                  ));
            },
            // Round-32 audit fix (MAJOR) — see banner_ad_widget.dart's
            // identical fix for the full explanation; same bug, same fix,
            // for MREC's own onAdLoadedCallback/_handleWidgetAdLoaded path.
            onAdRevenuePaidCallback: (ad) {
              // Round-33 (R33-03) — see banner_ad_widget.dart's identical
              // guard: drop a late callback for an adViewId this widget has
              // since moved on from.
              if (isStaleAppLovinCallback(
                  AdManager().mrecAdViewId(ownerKey).value, adViewId)) {
                return;
              }
              SafeLogger.d('MrecAdWidget', 'MaxAdView 💰 impression');
              AdSafetyConfig.recordBannerImpression();
              final sink = AdManager().adapter?.eventSink;
              sink?.call(AdImpressionEvent(
                providerTag: '[AppLovin]',
                type: AdSlotType.mrec,
                placement: placement,
              ));
              final revenue = appLovinRevenueEvent(ad,
                  type: AdSlotType.mrec, placement: placement);
              if (revenue != null) sink?.call(revenue);
            },
            onAdExpandedCallback: (ad) =>
                SafeLogger.d('MrecAdWidget', 'MaxAdView expand'),
            onAdCollapsedCallback: (ad) =>
                SafeLogger.d('MrecAdWidget', 'MaxAdView collapse'),
          ),
        );
      },
    );
  }
}
