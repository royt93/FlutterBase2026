import 'dart:async';

import 'package:applovin_max/applovin_max.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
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
import 'inline_ad_controller.dart';
import 'shimmer_view.dart';

/// Banner ad widget — provider-agnostic.
///
/// Place anywhere in your screen tree:
/// ```dart
/// Column(children: [buildBanner(), ...])     // inside an AdScreenState
/// // or directly:
/// const BannerAdWidget()
/// ```
///
/// Manages its own lifecycle:
/// - subscribes to [adRouteObserver] for route-aware pause/resume
/// - reacts to `TickerMode` (e.g. `Visibility(maintainState: true)`) so a
///   hidden-but-still-mounted instance also pauses/resumes
/// - auto-pauses when a [VisibilityDetector] reports it's scrolled off-screen
///   or obscured by another layer (round-39 audit fix) — but see [active]'s
///   doc comment for a real gap this does NOT cover
/// - delegates everything provider-specific to the active [AdProviderAdapter]
///
/// **`IndexedStack` still needs [active] wired manually.** A bottom-nav tab
/// built on a bare `IndexedStack` gives none of the signals above anything to
/// react to — worse, [VisibilityDetector] specifically *cannot* detect it
/// either: `RenderIndexedStack.paintStack` never calls `paint()` on a
/// non-current child at all, and `VisibilityDetector`'s own mechanism only
/// ever re-evaluates visibility from inside its `paint()` call. No paint call
/// ever happens for the hidden tab, so no "now invisible" signal ever fires —
/// this is a real limitation of the render pipeline, not something client
/// code can route around. Wrap each tab in `Visibility(maintainState: true)`
/// instead (works via `TickerMode`, see above) — or, if you must keep a bare
/// `IndexedStack`, pass `active: selectedIndex == myIndex` explicitly.
///
/// [active]: manual override — required for `IndexedStack` (see above), and
/// otherwise available for any other layout none of the automatic signals
/// can see through. Pass `false` while hidden and `true` (or omit — the
/// default, `null`, defers entirely to the automatic signals) once visible
/// again.
///
/// **AdMob sizing tracks its own container** — see [_resolveAdmobWidth] —
/// but only re-requests when the surrounding layout changes AND this
/// widget's Element actually reconciles. A `const BannerAdWidget()` inside a
/// container a host resizes is the one case that can miss this: Flutter
/// treats it as the identical instance across rebuilds and skips
/// reconciling it entirely, so it never learns the container resized.
/// Drop `const` if the surrounding container's size can change after
/// mount.
class BannerAdWidget extends StatefulWidget {
  const BannerAdWidget({
    super.key,
    this.collapseAnimationDuration = const Duration(milliseconds: 250),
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

  /// T91 — how long the banner takes to animate its height when it
  /// collapses (no-fill, cooldown, VIP) or expands (a real ad becomes
  /// ready), instead of an abrupt `SizedBox.shrink()` layout jump. Pass
  /// `Duration.zero` to disable and get the old instant-jump behavior.
  final Duration collapseAnimationDuration;

  /// T107 — tags this instance for analytics/per-placement caps, same as
  /// the `placement` param on `showInterstitialAd`/`showRewardedAd`. Every
  /// `AdLoadEvent`/`AdShowEvent` this banner emits carries it.
  final AdPlacement placement;

  /// Manual visibility override — see the class doc comment. `null` (the
  /// default) defers entirely to the automatic [VisibilityDetector] signal.
  final bool? active;

  /// T201 — imperative refresh/pause/resume/status handle for this ONE
  /// instance. Mutually exclusive with [active] (asserted in the
  /// constructor): once a controller is attached it owns pause/resume,
  /// same as [active] would, but callable without a rebuild.
  final InlineAdController? controller;

  /// T229 — host-configured local fallback shown instead of leaving this
  /// banner blank once it has been no-fill or offline for [houseAdDelay].
  /// `null` (the default) is a zero-behavior-change no-op — the banner
  /// collapses exactly as it always has.
  ///
  /// Not a real ad: never emits an [AdEvent] and is not counted by
  /// [AdSafetyConfig] or any revenue/safety path. It only renders local,
  /// host-supplied content and forwards taps to [HouseAdItem.onTap].
  final HouseAdItem? houseAd;

  /// T229 — how long the banner must stay in a blank (offline/no-fill/
  /// cooldown/pre-consent) state before [houseAd] renders. Ignored when
  /// [houseAd] is null.
  final Duration houseAdDelay;

  @override
  State<BannerAdWidget> createState() => _BannerAdWidgetState();
}

/// T229 — local, host-configured fallback content for [BannerAdWidget.houseAd].
/// Purely client-side: a local asset image, a title/subtitle, and a tap
/// handler for internal navigation (e.g. opening a VIP screen). Not a real
/// ad — rendering it never emits an [AdEvent].
@immutable
class HouseAdItem {
  const HouseAdItem({
    required this.assetPath,
    required this.title,
    this.subtitle,
    this.onTap,
  });

  /// Local asset image path, resolved against the HOST app's own
  /// `AssetBundle` (declared in the host's `pubspec.yaml`, not this SDK's).
  final String assetPath;

  final String title;
  final String? subtitle;

  /// Invoked on tap — e.g. `Navigator.pushNamed(context, '/vip')`.
  final VoidCallback? onTap;
}

class _BannerAdWidgetState extends State<BannerAdWidget>
    with RouteAware
    implements InlineAdControllerTarget {
  static const String _tag = 'BannerAdWidget';

  final ValueNotifier<bool> _initStarted = ValueNotifier<bool>(false);
  final ValueNotifier<bool> _allowed = ValueNotifier<bool>(false);

  /// Round-29 audit (MAJOR) — the AdMob branch of [_initBanner] computes its
  /// adaptive-banner width once, from whatever [MediaQuery] reports at first
  /// mount, and [loadBannerIfNeeded] never re-requests once a banner is
  /// cached for this key — so a rotation/resize/foldable-unfold kept the
  /// stale width forever. Tracks the width the currently-loaded AdMob
  /// banner was requested at, so [didChangeDependencies] (which already
  /// fires on every `MediaQuery` change, including rotation) can tell a
  /// real resize apart from an unrelated dependency change and reload.
  double? _admobWidthPx;

  /// T157 — collapses a burst of [_maybeCorrectAdmobWidth] triggers (e.g.
  /// every tick of an animating container) into a single reload once the
  /// width actually settles. See [_maybeCorrectAdmobWidth]'s doc comment.
  Timer? _widthCorrectionDebounce;
  static const _widthCorrectionDebounceDuration = Duration(milliseconds: 300);

  /// T157 — this widget's own rendered width, read from [context] (via
  /// `context.size`, only ever valid AFTER layout completes — see
  /// [_refreshLayoutWidth]) rather than `MediaQuery.of(...).size.width` (the
  /// previous, only, width source): that is the FULL SCREEN, correct only
  /// when the banner happens to span it, and silently wrong (requests a
  /// too-wide adaptive banner, which then overflows) whenever a host places
  /// it inside anything narrower (a popup, a sidebar, a split-screen pane).
  /// `null` means "not measured yet" (nothing has completed layout with
  /// this widget in the tree so far) — every reader of this field falls
  /// back to `MediaQuery` in that case, preserving the old full-screen
  /// behavior exactly.
  ///
  /// Deliberately NOT a [LayoutBuilder]: an earlier version used one, and
  /// it silently broke [VisibilityDetector]'s own scroll-visibility
  /// callback entirely (0 calls — confirmed via
  /// test/banner_ad_widget_test.dart's scroll-away coverage). Reading
  /// `context.size` off this State's own existing Element inserts no new
  /// RenderObject into the tree at all, unlike LayoutBuilder.
  double? _layoutWidth;

  void _refreshLayoutWidth() {
    // T157 — reads the INCOMING constraint this widget's own RenderObject
    // (VisibilityDetector's) was laid out within, not its rendered SIZE
    // (`context.size`/`RenderBox.size`): the content collapses to
    // `SizedBox.shrink()` (0-width) whenever nothing has loaded yet
    // (`_allowed == false`, true for the entire first load this exists to
    // fix), so `context.size` would always read 0 at exactly the moment
    // this needs a real answer. `RenderBox.constraints` is available on any
    // already-laid-out RenderBox — no LayoutBuilder (a SEPARATE RenderObject)
    // needed to obtain it.
    final ro = context.findRenderObject();
    if (ro is RenderBox && ro.hasSize) {
      final maxWidth = ro.constraints.maxWidth;
      _layoutWidth = maxWidth.isFinite ? maxWidth : null;
    }
  }

  /// Resolves the width an AdMob adaptive banner should actually request:
  /// this widget's own constrained space when known, the screen otherwise.
  double _resolveAdmobWidth(BuildContext ctx) =>
      _layoutWidth ?? MediaQuery.of(ctx).size.width;

  /// Round-29 audit (MAJOR), reworked for T157 — reloads the AdMob adaptive
  /// banner when its real available width changes after it loaded (rotation,
  /// split-screen, foldable, or a host resizing the container). AppLovin is
  /// exempt: its `MaxAdView` resizes natively.
  ///
  /// Called from a postFrameCallback triggered by [_AdmobWidthObserver] on
  /// every layout pass for any cause (even an `AnimatedContainer` ancestor
  /// ticking every frame). [_refreshLayoutWidth] has already captured this
  /// frame's post-layout size, so the comparison is never stale.
  ///
  /// Debounced (see [_widthCorrectionDebounce]): an animating container must
  /// not trigger a dispose+reload per tick, only once the resize settles.
  void _maybeCorrectAdmobWidth() {
    final mgr = AdManager();
    if (!_allowed.value || !mgr.isAdMobProvider) return;
    // codex re-review (P2) — resolved (fallback-aware), not raw
    // _layoutWidth: a loaded banner whose container BECOMES unbounded
    // (finite width -> null) must still be caught and reloaded at
    // MediaQuery's width, the same fallback _initBanner itself would use —
    // comparing the raw (now-null) _layoutWidth against _admobWidthPx
    // would short-circuit on `width == null` and leave it stale forever.
    if (_admobWidthPx == null || _resolveAdmobWidth(context) == _admobWidthPx) {
      return;
    }
    _widthCorrectionDebounce?.cancel();
    _widthCorrectionDebounce = Timer(_widthCorrectionDebounceDuration, () {
      if (!mounted) return;
      final mgr = AdManager();
      if (!_allowed.value || !mgr.isAdMobProvider) return;
      final width = _resolveAdmobWidth(context);
      if (_admobWidthPx == null || width == _admobWidthPx) return;
      SafeLogger.d(_tag,
          'width changed ($_admobWidthPx → $width) — reloading AdMob adaptive banner');
      mgr.disposeBannerInstance(this);
      _allowed.value = false;
      _initBanner(context);
    });
  }

  /// T14 — the [ModalRoute] this widget is currently subscribed to via
  /// [adRouteObserver]. Re-resolved every `didChangeDependencies` so a route
  /// change (e.g. this widget's subtree moves under a new route, or the
  /// enclosing route is replaced) unsubscribes the old route before
  /// subscribing the new one — otherwise RouteAware callbacks would keep
  /// firing for a route this widget no longer belongs to.
  ModalRoute<void>? _subscribedRoute;

  /// T12 — guards against stacking multiple post-frame `_initBanner` callbacks
  /// when `build` runs repeatedly (initRevision / parent rebuilds) while the
  /// banner hasn't been allowed yet. Only one callback may be pending.
  bool _initScheduled = false;

  /// AdMob only: true while this route is the top route.
  final ValueNotifier<bool> _admobIsTop = ValueNotifier<bool>(false);

  /// Round-31 audit fix (MAJOR) — [RouteAware] only fires for a real `Route`
  /// push/pop. A bottom-nav on `IndexedStack`/`PageView` keeps every tab
  /// mounted with no route change, so a banner on a hidden tab kept
  /// refreshing (AppLovin) or requesting ads (AdMob) in the background — the
  /// policy risk [didPushNext] exists to avoid. `TickerMode.of(context)`
  /// catches `Visibility(maintainState: true)` (what `CupertinoTabScaffold`
  /// uses); `Offstage` does NOT touch `TickerMode`, and a bare `IndexedStack`
  /// sets none, so that case still has no widget-tree signal. See this
  /// class's doc comment for the gap and the workaround.
  bool? _lastTickerMode;

  /// Round-39 audit fix (MAJOR) — mirrors [_lastTickerMode] but for the
  /// automatic [VisibilityDetector] signal (or [BannerAdWidget.active] when
  /// the host takes manual control), so a bare `IndexedStack` tab — which
  /// gives neither of the other two signals anything to react to — still
  /// gets paused/resumed via the same [didPushNext]/[didPopNext] path.
  bool? _lastEffectiveVisible;

  /// Round-39 audit re-review (MAJOR, independent Gemini pass) — whether
  /// [_initBanner] has ever actually been called. Needed to tell "never
  /// loaded at all" (mounted with `active: false` — the primary IndexedStack
  /// use case) apart from "loaded once, then paused" when [_applyVisibility]
  /// later sees `visible: true`: the former must call [_initBanner] itself
  /// (nothing to "resume" — [didPopNext] alone no-ops for AdMob when
  /// `_admobIsTop` is already true, which `didPush()` sets independently of
  /// `active` on every mount regardless), the latter must go through
  /// [didPopNext] as before.
  bool _bannerInitCalled = false;

  /// T231 — mirrors [_lastEffectiveVisible] but tracks the flight recorder's
  /// own dedup independently: evidence must reflect the widget's REAL
  /// on-screen state regardless of any manual `active`/[controller]
  /// override, so this is updated unconditionally in [_onVisibilityChanged],
  /// before the early-return those gates trigger below.
  bool? _lastFlightRecorderVisible;
  Offset _lastFlightRecorderOrigin = Offset.zero;
  Size _lastFlightRecorderSize = Size.zero;

  /// T241 audit follow-up (reviewer finding, HIGH) — the recorder instance
  /// that actually holds the open `bannerVisible` interval, captured at the
  /// moment it was written. [dispose] must close the interval against THIS
  /// instance, never against whatever `AdManager().flightRecorder` happens
  /// to be when the widget is torn down — a host can call
  /// `disableFlightRecorder()`/`enableFlightRecorder()` any time between the
  /// two, and writing into a newer recorder would fabricate a `bannerHidden`
  /// entry with no matching `bannerVisible` in ITS chain.
  AdFlightRecorder? _lastFlightRecorderInstance;

  /// Returns whether a house-ad fallback (T229/T237) is the content actually
  /// on screen right now — shared by [_recordFlightRecorderVisibility] and
  /// the dispose-time close below so both can never disagree about whether
  /// real-provider evidence is appropriate.
  bool get _isShowingHouseAdFallback =>
      widget.houseAd != null &&
      (!_allowed.value || AdManager().bannerHasError(this).value);

  /// T231 — no-ops in one line when the flight recorder is disabled (the
  /// common case), so this never touches [AdManager.flightRecorder]'s
  /// `IabStorage` read or does any work unless a host opted in.
  void _recordFlightRecorderVisibility(VisibilityInfo info) {
    final recorder = AdManager().flightRecorder;
    if (recorder == null) return;
    // T237 — a HouseAdItem fallback (T229) is local, non-provider content:
    // recording its visibility under the active adapter's `providerTag`
    // would let a fill-rate gap masquerade as a real AdMob/AppLovin
    // impression in the T231 compliance evidence chain. Skip recording
    // entirely whenever `_buildBanner` would actually render the house-ad
    // branch instead of a real ad — same `_allowed`/`bannerHasError` state
    // the render tree itself branches on, so this can never drift from
    // what's actually on screen.
    if (_isShowingHouseAdFallback) {
      return;
    }
    _lastVisibilityInfo = info;
    // L-01: a shimmer is not a shown ad (same rule as native, T236).
    final visible =
        info.visibleFraction > 0 && AdManager().bannerIsLoaded(this).value;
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
      label: visible ? 'bannerVisible' : 'bannerHidden',
      type: AdSlotType.banner,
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
    final n = AdManager().bannerIsLoaded(this);
    if (identical(n, _isLoadedSub)) return;
    _isLoadedSub?.removeListener(_recheckVisibilityAfterLoad);
    (_isLoadedSub = n).addListener(_recheckVisibilityAfterLoad);
  }

  void _onVisibilityChanged(VisibilityInfo info) {
    // VisibilityDetector's composition callback can fire on a post-frame
    // schedule that outlives this State's own dispose() (unlike RouteAware,
    // which Flutter guarantees stops before that point) — mounted must be
    // checked here explicitly, or this reaches into an already-disposed
    // `_allowed` ValueNotifier via didPushNext/didPopNext.
    if (!mounted) return;
    _subscribeIsLoaded();
    _recordFlightRecorderVisibility(info);
    // T201 — a controller owns pause/resume exactly like active would;
    // see this class's constructor assert (the two are mutually exclusive).
    if (widget.active != null || widget.controller != null) return;
    final visible = info.visibleFraction > 0;
    final mgr = AdManager();
    // T173 real-device root cause — an adapter (such as AdMob) no-fill sets
    // hasError=true, which deliberately collapses this widget's own AnimatedSize
    // to zero. That self-collapse then produces a VisibilityDetector fraction
    // of zero, but it does NOT mean the still-mounted host scrolled or navigated
    // away. Routing that callback through didPushNext() removed the key from
    // the adapter's registry, so the debug overlay lost the failed slot and
    // `needsRecovery` was discarded before the resume scanner could retry it.
    //
    // Keep only this internally-collapsed error registered when the active
    // adapter signals collapsesBannerOnError. There is no live native BannerAd
    // after onAdFailedToLoad, so retaining the bookkeeping cannot refresh
    // invisible inventory. Real route/TickerMode/manual pauses bypass this
    // callback and remain immediate; a genuinely off-screen widget is detected
    // again as soon as recovery clears the error and it expands.
    if (!visible &&
        _allowed.value &&
        mgr.collapsesBannerOnError &&
        mgr.bannerHasError(this).value) {
      return;
    }
    _applyVisibility(visible);
  }

  // ─── InlineAdControllerTarget (T201) ────────────────────────────────────

  @override
  void controllerRefresh() {
    if (!mounted) return;
    // Audit finding (self-review) — refresh() must not silently resume a
    // slot the controller has paused; every other reinit path already
    // gates on this, this one was missed.
    if (_pausedByController) {
      SafeLogger.d(_tag, 'controllerRefresh ⏭️ paused');
      return;
    }
    final mgr = AdManager();
    if (!mgr.canLoadBanner(this)) {
      SafeLogger.d(_tag, 'controllerRefresh ⏭️ cooldown');
      return;
    }
    SafeLogger.d(_tag, 'controllerRefresh — reloading');
    mgr.disposeBannerInstance(this);
    _allowed.value = false;
    _refreshLayoutWidth();
    _initBanner(context);
  }

  @override
  void controllerSetPaused(bool paused) {
    if (!mounted) return;
    _applyVisibility(!paused);
    // A host calls this from arbitrary code, not necessarily mid-build or
    // mid-route-transition — unlike the automatic paths that already
    // reuse _applyVisibility (VisibilityDetector's own paint cycle, a real
    // Navigator transition), nothing here otherwise guarantees a frame is
    // coming to actually run the addPostFrameCallback the AdMob branches
    // above may have just queued.
    WidgetsBinding.instance.scheduleFrame();
  }

  /// T201 — every `widget.active == false`/`!= false` gate below must also
  /// treat a controller-paused instance the same way an explicit
  /// `active: false` would; the two are mutually exclusive (see the
  /// constructor assert), so at most one of them is ever actually driving
  /// this at a time.
  bool get _pausedByController =>
      widget.controller?.status == InlineAdControllerStatus.paused;

  void _applyVisibility(bool visible) {
    final last = _lastEffectiveVisible;
    _lastEffectiveVisible = visible;
    if (last == visible) return;
    if (visible) {
      if (!_bannerInitCalled) {
        // Never loaded at all — e.g. mounted with active: false and this is
        // the first time it's become active. Nothing to "resume": start a
        // real load. didPopNext() alone would wrongly no-op here for AdMob
        // (didPush() already set `_admobIsTop` true independently of
        // `active` back at mount — see `_bannerInitCalled`'s doc comment).
        //
        // T157 (codex re-review) — deferred one frame, same reason as the
        // first-mount branch in didChangeDependencies: this runs
        // synchronously mid-update (didUpdateWidget, itself called from
        // this branch's caller), before this frame's own layout has run,
        // so an immediate call would still see whatever _layoutWidth this
        // widget had (possibly null, e.g. an IndexedStack tab activated on
        // its very first frame) and fall back to MediaQuery's full-screen
        // value — this widget was already laid out at least once while
        // collapsed (SizedBox.shrink() while inactive, but still within
        // whatever real container the host placed it in), so a fresh
        // read one frame later already has the right answer, no different
        // from a completely fresh first load.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          _refreshLayoutWidth();
          _initBanner(context);
        });
      } else if (last != null) {
        // A real resume — the very first callback ever (last == null) with
        // _bannerInitCalled already true (normal init already ran) must not
        // fire one before any pause has actually happened.
        didPopNext();
      }
    } else {
      // Unlike the visible branch above, this must fire even as the FIRST
      // callback (last == null): a bare `IndexedStack` tab that starts
      // hidden (any index other than the initially-selected one) needs its
      // very first, still-mounting frame suppressed just as much as a later
      // tab switch — that first frame is exactly the request this fix
      // exists to stop. Only meaningful once something has actually loaded.
      if (_bannerInitCalled) didPushNext();
    }
  }

  @override
  void didUpdateWidget(BannerAdWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    final active = widget.active;
    if (active != null) _applyVisibility(active);
    // T201 — a host swapping in a different controller instance mid-life
    // (rare, but not a usage error) must move the attachment, not leave
    // the old controller pointing at a widget it can no longer command.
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

  /// Audit fix — consent revoke used to leave an already-loaded banner
  /// mounted and refreshing with no verified consent basis; the gate was
  /// only ever checked once, in [_initBanner], on first mount. Disposes the
  /// live instance the moment the gate closes, and re-runs [_initBanner]
  /// once it reopens.
  /// M1 — drop the live instance so the next load carries the new consent,
  /// then re-run init. Mirrors the gate-closed path below, which is the only
  /// mechanism in this widget that reliably replaces a mounted ad.
  void _onPersonalisationWithdrawn() {
    if (!mounted) return;
    final mgr = AdManager();
    SafeLogger.w(_tag,
        '🔒 personalisation withdrawn — replacing mounted banner instance');
    mgr.disposeBannerInstance(this);
    _allowed.value = false;
    if (!mgr.canRequestAds || !mgr.isInitialised || mgr.isVIPMember()) return;
    // Round-39 audit re-review (MAJOR) — same active-param gate as the
    // build-time reinit path above; this consent-driven one is independent
    // of it and knew nothing about it either.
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
      _initBanner(context);
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  void _onCanRequestAdsChanged() {
    final mgr = AdManager();
    if (mgr.canRequestAds) {
      _goneByRouteAway = false; // consent reopened: reload at once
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
          _initBanner(context);
        });
        // This listener fires from AdManager's own state change, not from
        // this widget's build phase, so nothing else is guaranteed to have
        // a frame scheduled — without this, addPostFrameCallback's callback
        // can sit queued forever and the reload silently never happens.
        WidgetsBinding.instance.scheduleFrame();
      }
      return;
    }
    if (_allowed.value) {
      SafeLogger.w(
          _tag, '🔒 consent gate closed — disposing mounted banner instance');
      mgr.disposeBannerInstance(this);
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
    // Round-31 audit fix (MAJOR) — see `_lastTickerMode`'s doc comment.
    // Routed through the existing didPushNext/didPopNext handlers so this
    // shares their exact pause/dispose and resume/reload logic rather than
    // duplicating it.
    // Round-31 audit fix (MAJOR) — see `_lastTickerMode`'s doc comment.
    // Routed through the existing didPushNext/didPopNext handlers so this
    // shares their exact pause/dispose and resume/reload logic rather than
    // duplicating it.
    // T170 (T221 updated) — TickerMode.of was deprecated after Flutter
    // v3.35.0-0.0.pre in favor of valuesOf; this package declares
    // `flutter: '>=3.38.1'` in pubspec.yaml (floor moves past 3.35 made
    // switching safe), but the ignore is kept because valuesOf remains
    // optional: same workaround Flutter's own deprecation doc comment on
    // `of` recommends (codex review caught this).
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
      // active: false (e.g. an IndexedStack tab that isn't the initially-
      // selected one) must never load in the first place; see
      // _bannerInitCalled's doc comment for how the eventual active:true
      // flip recovers from this without going through _initBanner twice.
      if (widget.active == false || _pausedByController) {
        _lastEffectiveVisible = false;
      } else if (!tickerMode) {
        // Mounted already hidden (Visibility(maintainState: true)): no request
        // for an ad nobody can see; the TickerMode flip above loads it.
      } else {
        // T157 — deferred one frame: this FIRST-ever call happens before
        // this widget has ever completed layout (didChangeDependencies
        // always precedes the first build), so an immediate call here
        // would have no measured width yet and fall back to MediaQuery's
        // full-screen value — wasting a real AdMob request at the wrong
        // size for any constrained banner, exactly the bug this task
        // fixes. By the time a postFrameCallback fires, this same frame's
        // layout has already completed, so context.size is valid.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          _refreshLayoutWidth();
          _initBanner(context);
        });
      }
      return;
    }
    // Round-29 audit (MAJOR) — reload the AdMob adaptive banner when the
    // available width actually changed (rotation, split-screen, foldable
    // unfold, or a host resizing the container it placed this widget in).
    //
    // T157 — the actual correction runs from [_AdmobWidthObserver] (see
    // its doc comment), a plain RenderProxyBox wired into build() below
    // whose performLayout fires on EVERY real layout pass this widget's
    // RenderObject goes through — independent of whether this Element
    // ever rebuilds at all (an ancestor like AnimatedContainer can
    // relayout its child every tick without rebuilding it), so this
    // method no longer needs its own copy of that check.
  }

  /// A fullscreen ad is on screen (its slot is `showing`).
  bool get _fullscreenAdShowing {
    final a = AdManager().adapter;
    return a != null &&
        (a.appOpenSlot.isShowing ||
            a.interstitialSlot.isShowing ||
            a.rewardedSlot.isShowing ||
            a.rewardedInterstitialSlot.isShowing);
  }

  bool _initDeferredForFullscreen = false;

  // Route-away disposes the banner and clears the manager's load cooldown, so
  // every dialog over it meant a new request. Keep our own stamp and delay the
  // reload after a route-away until 5 s after the last request.
  int _lastRequestMs = 0;
  bool _goneByRouteAway = false;

  /// The hide path disposed a LIVE AdMob ad (no pause API); only `didPopNext`
  /// reloads it. A host rebuild or consent signal must not. Set only when the
  /// ad was live: a widget collapsed to 0x0 by consent is reported hidden too,
  /// but VisibilityDetector can never report it visible again, so it must
  /// still reload on its own signals.
  bool _awaitingRouteResume = false;
  Timer? _returnReloadTimer;

  /// Retries the load that [_initBanner] deferred once the fullscreen ad is
  /// over. Measured on a real device: the banner was requested while the
  /// interstitial it sat under was showing.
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
      if (mounted) _initBanner(context);
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  void _initBanner(BuildContext ctx) {
    _bannerInitCalled = true;
    _initDeferredForFullscreen = false;
    final mgr = AdManager();
    if (!mgr.isInitialised) {
      SafeLogger.d(_tag, '_initBanner ⏭️ AdManager not initialised yet');
      return;
    }
    if (mgr.isVIPMember()) {
      SafeLogger.d(_tag, '_initBanner ⏭️ VIP');
      return;
    }
    if (!mgr.canRequestAds) {
      SafeLogger.d(_tag, '_initBanner ⏭️ consent not granted (UMP)');
      return;
    }
    if (!mgr.isConnected) {
      SafeLogger.d(_tag, '_initBanner ⏭️ offline');
      return;
    }
    // AdMob only (measured there). AppLovin holds its banner through the
    // adapter's own fullscreen hold and recovers via setBannerRoutePaused.
    if (mgr.isAdMobProvider && _fullscreenAdShowing) {
      SafeLogger.d(_tag, '_initBanner ⏭️ fullscreen ad showing, deferred');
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
          _initBanner(context);
        });
        return;
      }
    }
    if (!mgr.canLoadBanner(this)) {
      SafeLogger.d(_tag, '_initBanner ⏭️ cooldown');
      return;
    }
    _goneByRouteAway = false;
    mgr.recordBannerLoad(this);
    _lastRequestMs = DateTime.now().millisecondsSinceEpoch;
    _allowed.value = true;

    if (mgr.isAdMobProvider) {
      // T157 — the widget's own constrained space, not the full screen;
      // see _resolveAdmobWidth's doc comment.
      final width = _resolveAdmobWidth(ctx);
      _admobWidthPx = width;
      mgr.loadAdmobBannerIfNeeded(this, width);
    } else {
      // T65 (phase 2) — each BannerAdWidget instance now triggers its own
      // keyed preload on mount (mirrors NativeAdWidget), instead of relying
      // on a global pre-warmed view that no longer has a single owner once
      // banner supports multiple simultaneous instances.
      SafeLogger.d(_tag, '_initBanner [AppLovin] preloading own instance');
      mgr.preloadBanner(this);
    }
  }

  // ─── RouteAware hooks ────────────────────────────────────────────────────

  @override
  void didPush() {
    final mgr = AdManager();
    if (!mgr.isAdMobProvider) {
      // Round-32 QC (reviewer B, BLOCKER) — `setBannerRoutePaused` already
      // releases the route's own hold by name, through the adapter's ownership
      // bookkeeping. The direct write that used to sit here ran one frame after
      // EVERY mount (`RouteObserver.subscribe` calls `didPush` unconditionally)
      // and set `autoRefreshEnabled = true` over whatever else was holding it —
      // most damagingly the `fullscreen` hold a launch App Open had just taken,
      // so a MAX banner auto-refreshed underneath the fullscreen ad. The
      // adapter was rebuilt around ownership in rounds 30–31; the widget kept
      // writing the flag directly, and the widget wins because it writes last.
      mgr.setBannerRoutePaused(this, false);
    }
    // Also for a widget mounted before initialize() finished: the provider is
    // unknown then (isAdMobProvider is false with no config), and the AdMob
    // surface stayed a blank placeholder forever because `_admobIsTop` was
    // never raised. It is only read on the AdMob path, so raising it under
    // AppLovin is harmless.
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
      mgr.setBannerRoutePaused(this, true);
    } else if (_admobIsTop.value) {
      _admobIsTop.value = false;
      // Round-29 audit (MAJOR) — this used to only flip `_admobIsTop`,
      // swapping the rendered native view for a same-height placeholder.
      // Google Mobile Ads' Flutter plugin exposes no runtime "pause
      // auto-refresh" API for an already-loaded `BannerAd`, unlike
      // AppLovin's `setBannerRoutePaused` above — so the cached AdMob ad
      // object kept ticking its own refresh timer, and requesting ads that
      // aren't visible is exactly the policy risk the class this mirrors
      // (`setBannerRoutePaused`) exists to avoid. Tearing the instance down
      // is the only way to actually stop that: no native object, no
      // refresh calls. `didPopNext` below requests a fresh one on return.
      SafeLogger.d(
          _tag, '📦 AdMob route away — disposing banner (no pause API)');
      // Only a real covering route; TickerMode/visibility flips reload at once.
      _goneByRouteAway = _subscribedRoute?.isCurrent == false;
      _awaitingRouteResume = _allowed.value;
      mgr.disposeBannerInstance(this);
      _allowed.value = false;
    }
    super.didPushNext();
  }

  @override
  void didPopNext() {
    // T201 — returning to this route must not silently override a
    // controller-driven pause; controllerSetPaused(false) already re-runs
    // this exact reactivation itself (via _applyVisibility) once the host
    // actually resumes.
    if (!_pausedByController) {
      final mgr = AdManager();
      if (!mgr.isAdMobProvider) {
        mgr.setBannerRoutePaused(this, false);
      } else if (!_admobIsTop.value) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          // The state that queued this may be stale by the time the frame
          // runs: a pause()/active:false or another route pushed over this
          // one in between must win, and _admobIsTop must stay false.
          if (_pausedByController ||
              widget.active == false ||
              _subscribedRoute?.isCurrent == false) {
            return;
          }
          _awaitingRouteResume = false;
          _admobIsTop.value = true;
          _initBanner(context);
        });
        // A post-frame callback does not request a frame: with nothing else
        // drawing, the reload would wait for the next one (see MREC, T306).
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

  /// T241 — close the open flight-recorder `bannerHidden` interval before
  /// teardown (VisibilityDetector sends no final callback on disposal), using
  /// the last known bounds. Skipped while a house-ad fallback is on screen (an
  /// omission, never a misattribution of house-ad content to the real
  /// provider), and closed against [_lastFlightRecorderInstance], the recorder
  /// captured when `bannerVisible` was written, not the current one.
  void _closeFlightRecorderVisibilityForUnmount() {
    if (_lastFlightRecorderVisible != true) return;
    _lastFlightRecorderVisible = false;
    final recorder = _lastFlightRecorderInstance;
    if (recorder == null || _isShowingHouseAdFallback) return;
    unawaited(AdManager().closeFlightRecorderInterval(
      recorder,
      label: 'bannerHidden',
      type: AdSlotType.banner,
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
    _widthCorrectionDebounce?.cancel();
    _returnReloadTimer?.cancel();
    AdManager().canRequestAdsListenable.removeListener(_onCanRequestAdsChanged);
    AdManager()
        .personalisationRevision
        .removeListener(_onPersonalisationWithdrawn);
    AdManager().fullscreenBusy.removeListener(_onFullscreenBusyChanged);
    if (_subscribedRoute != null) adRouteObserver.unsubscribe(this);
    AdManager().disposeBannerInstance(this);
    _admobIsTop.dispose();
    _initStarted.dispose();
    _allowed.dispose();
    super.dispose();
  }

  // ─── Build ───────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    // T91 — one AnimatedSize around the whole subtree covers every
    // collapse/expand transition below (VIP, gate, no-fill, cooldown, a real
    // ad becoming ready) without needing to touch each individual
    // SizedBox.shrink() site — whatever the child's intrinsic height was
    // before vs. after a rebuild, this animates the difference.
    //
    // Duration.zero skips AnimatedSize entirely rather than passing it a
    // zero-length AnimationController — the latter can complete within the
    // same layout pass and re-dirty the RenderAnimatedSize while Flutter is
    // still laying it out (a genuine framework-level re-entrant-layout
    // assertion, not something callers can work around from outside).
    //
    final child = widget.collapseAnimationDuration == Duration.zero
        ? _buildBanner(context)
        : AnimatedSize(
            duration: widget.collapseAnimationDuration,
            alignment: Alignment.topCenter,
            child: _buildBanner(context),
          );
    // Round-39 audit fix (MAJOR) — see this widget's class doc comment and
    // _onVisibilityChanged. Keyed on the State object itself: stable across
    // rebuilds of this same instance, unique across every other banner.
    return VisibilityDetector(
      key: ObjectKey(this),
      onVisibilityChanged: _onVisibilityChanged,
      // T157 (codex re-review) — see _AdmobWidthObserver's doc comment:
      // catches a real resize even when nothing about this widget's own
      // Element ever rebuilds (e.g. an AnimatedContainer ancestor
      // relayouting its child every animation tick).
      child: _AdmobWidthObserver(
        onWidthChanged: () {
          if (!mounted) return;
          _refreshLayoutWidth();
          _maybeCorrectAdmobWidth();
        },
        child: child,
      ),
    );
  }

  // Outer subscription: initRevision — destroy → re-init (e.g. fresh init
  // completing AFTER this widget mounted) forces a retry of _initBanner
  // against the new adapter.
  Widget _buildBanner(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: AdManager().initRevision,
      builder: (context, _, _) {
        // Round-39 audit re-review (MAJOR) — this destroy→reinit retry path
        // is independent of the active-param gate above and knew nothing
        // about it: mounting with active: false still hit this on every
        // rebuild (initRevision listener fires unconditionally) and loaded
        // anyway. widget.active == false must suppress this exactly like it
        // suppresses the initial didChangeDependencies call.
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
            _initBanner(context);
          });
        }
        // Inner subscription: live VIP gate. Without this, a banner mounted
        // before VIP redemption keeps painting impressions for a paying user.
        // VipManager's notifier is recreated on destroy/reinit — re-resolve
        // each rebuild so we follow the live instance.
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
                  final houseAd = widget.houseAd;
                  if (houseAd != null) {
                    return HouseAdSlot(
                        item: houseAd, delay: widget.houseAdDelay);
                  }
                  // A zero-area box never reports "visible" again, so keep a
                  // full-width frame while waiting to reload after a scroll-away.
                  if (_awaitingRouteResume && !_goneByRouteAway) {
                    return const SizedBox(width: double.infinity, height: 66);
                  }
                  return const SizedBox.shrink();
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
  /// Fixed `false` — banner shows normally.
  static final ValueNotifier<bool> _kAlwaysFalse = ValueNotifier<bool>(false);

  // ─── AdMob ───────────────────────────────────────────────────────────────

  Widget _buildAdmob() {
    return ValueListenableBuilder<bool>(
      valueListenable: _admobIsTop,
      builder: (context, isTop, _) {
        if (!isTop) {
          return ValueListenableBuilder<Size?>(
            valueListenable: AdManager().bannerAdSize(this),
            builder: (context, size, _) =>
                SizedBox(height: (size?.height ?? 50) + 16),
          );
        }
        return ValueListenableBuilder<bool>(
          valueListenable: AdManager().bannerHasError(this),
          builder: (context, hasError, _) {
            if (hasError) {
              final houseAd = widget.houseAd;
              if (houseAd != null) {
                return HouseAdSlot(item: houseAd, delay: widget.houseAdDelay);
              }
              return const SizedBox.shrink();
            }
            return ValueListenableBuilder<bool>(
              valueListenable: AdManager().bannerVisible(this),
              builder: (context, visible, _) {
                if (!visible) {
                  return ValueListenableBuilder<Size?>(
                    valueListenable: AdManager().bannerAdSize(this),
                    builder: (context, size, _) =>
                        SizedBox(height: (size?.height ?? 50) + 16),
                  );
                }
                return _BannerContainer(
                  isLoaded: AdManager().bannerIsLoaded(this),
                  adSize: AdManager().bannerAdSize(this),
                  active: widget.active ?? true,
                  child: () {
                    final view = AdManager().admobBannerView(this);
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
      valueListenable: AdManager().bannerHasError(this),
      builder: (context, hasError, _) {
        if (hasError) {
          final houseAd = widget.houseAd;
          if (houseAd != null) {
            return HouseAdSlot(item: houseAd, delay: widget.houseAdDelay);
          }
          return const SizedBox.shrink();
        }
        return ValueListenableBuilder<Object?>(
          valueListenable: AdManager().bannerAdViewId(this),
          builder: (context, adViewId, _) {
            if (adViewId == null) {
              return _ShimmerOnlyContainer(active: widget.active ?? true);
            }
            return _BannerContainer(
              isLoaded: AdManager().bannerIsLoaded(this),
              adSize: AdManager().bannerAdSize(this),
              active: widget.active ?? true,
              child: () => _AppLovinMaxAdView(
                key: ValueKey(adViewId),
                adViewId: adViewId as AdViewId,
                ownerKey: this,
                bannerId: AdManager().appLovinBannerId,
                autoRefresh: AdManager().bannerAutoRefreshEnabled(this),
                placement: widget.placement,
              ),
            );
          },
        );
      },
    );
  }
}

class _BannerContainer extends StatelessWidget {
  const _BannerContainer({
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
            final h = size?.height ?? 50;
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

class _ShimmerOnlyContainer extends StatelessWidget {
  const _ShimmerOnlyContainer({this.active = true});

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
              height: 50,
              active: active),
        ],
      ),
    );
  }
}

/// T229 — renders [BannerAdWidget.houseAd] after [delay], as long as this
/// widget stays mounted that whole time. Deliberately self-contained: it is
/// only ever inserted at a spot that already renders `SizedBox.shrink()`
/// (offline/no-fill), so the real ad recovering unmounts it (cancelling the
/// pending [Timer] in [dispose]) before it ever gets to show anything —
/// "ad recovers before the delay" and "dispose while pending" both fall out
/// of ordinary widget lifecycle, no extra bookkeeping needed.
class HouseAdSlot extends StatefulWidget {
  const HouseAdSlot({
    super.key,
    required this.item,
    required this.delay,
    this.logTag = 'BannerAdWidget',
  });

  final HouseAdItem item;
  final Duration delay;

  /// T240 — [MrecAdWidget] reuses this widget verbatim and only overrides
  /// this for its own debug-log lines; everything else (timer, tap, teardown)
  /// is identical between the two hosts.
  final String logTag;

  @override
  State<HouseAdSlot> createState() => HouseAdSlotState();
}

class HouseAdSlotState extends State<HouseAdSlot> {
  Timer? _timer;
  bool _show = false;

  @override
  void initState() {
    super.initState();
    _timer = Timer(widget.delay, () {
      if (!mounted) return;
      SafeLogger.d(widget.logTag,
          '🏠 house ad shown (blank > ${widget.delay.inSeconds}s)');
      setState(() => _show = true);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    if (_show) {
      SafeLogger.d(
          widget.logTag, '🏠 house ad reverted (real ad available again)');
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_show) return const SizedBox.shrink();
    final item = widget.item;
    return GestureDetector(
      onTap: item.onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Row(
          children: [
            Image.asset(
              item.assetPath,
              width: 48,
              height: 48,
              fit: BoxFit.cover,
              // A missing/invalid host asset must never crash the banner —
              // this is best-effort local content, not a real ad.
              errorBuilder: (context, error, stackTrace) =>
                  const SizedBox(width: 48, height: 48),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(item.title,
                      style: const TextStyle(fontWeight: FontWeight.bold)),
                  if (item.subtitle != null)
                    Text(item.subtitle!,
                        style: const TextStyle(fontSize: 12)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// AppLovin only — thin wrapper around `MaxAdView`. Rebuilds when
/// `autoRefresh` changes; AppLovin SDK diffs the prop without recreating
/// the native view.
class _AppLovinMaxAdView extends StatelessWidget {
  const _AppLovinMaxAdView({
    super.key,
    required this.adViewId,
    required this.ownerKey,
    required this.bannerId,
    required this.autoRefresh,
    required this.placement,
  });

  final AdViewId adViewId;

  /// The owning [_BannerAdWidgetState] (`this` from its build method) —
  /// round-33 (R33-03): lets the revenue callback re-check, at fire time,
  /// whether [adViewId] is still the one `AdManager` considers live for
  /// this widget before recording anything from it.
  final Object ownerKey;
  final String bannerId;
  final ValueListenable<bool> autoRefresh;
  final AdPlacement placement;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: autoRefresh,
      builder: (context, refresh, _) {
        return MaxAdView(
          adUnitId: bannerId,
          adFormat: AdFormat.banner,
          adViewId: adViewId,
          isAdaptiveBannerEnabled: true,
          isAutoRefreshEnabled: refresh,
          listener: AdViewAdListener(
            onAdLoadedCallback: (ad) =>
                SafeLogger.d('BannerAdWidget', 'MaxAdView ✅ ${ad.networkName}'),
            onAdLoadFailedCallback: (id, err) =>
                SafeLogger.d('BannerAdWidget', 'MaxAdView ❌ ${err.code}'),
            onAdClickedCallback: (ad) {
              // Round-46 audit fix (R46-03) — same reasoning as the
              // onAdRevenuePaidCallback guard below (added round 33 for
              // revenue, missed for click until this round): a click
              // delivered for an adViewId this widget has since moved on
              // from — a reload, a dispose, or even a destroy()+re-init
              // that replaced the whole adapter (bannerAdViewId then
              // resolves against a fresh, unrelated registry and won't
              // match the captured id either) — must not be recorded.
              if (isStaleAppLovinCallback(
                  AdManager().bannerAdViewId(ownerKey).value, adViewId)) {
                return;
              }
              SafeLogger.d('BannerAdWidget', 'MaxAdView 🎯 click');
              AdSafetyConfig.recordAdClick();
              // Forward to the SDK event stream via the active adapter's sink.
              AdManager().adapter?.eventSink?.call(AdClickEvent(
                    providerTag: '[AppLovin]',
                    type: AdSlotType.banner,
                    placement: placement,
                  ));
            },
            // Round-32 audit fix (MAJOR) — AppLovin's real per-impression
            // signal for this ad-view API (there is no separate pure
            // "displayed" callback here, unlike AdMob's onAdImpression).
            // Previously the adapter recorded the impression + emitted
            // revenue from onAdLoadedCallback (fill time) instead, over-
            // counting anything that filled but was never actually seen —
            // see applovin_adapter.dart's `_handleWidgetAdLoaded`.
            onAdRevenuePaidCallback: (ad) {
              // Round-33 (R33-03) — drop a late callback for an adViewId
              // this widget has since moved on from (a reload handed out a
              // new one) instead of double-counting it as current revenue.
              if (isStaleAppLovinCallback(
                  AdManager().bannerAdViewId(ownerKey).value, adViewId)) {
                return;
              }
              SafeLogger.d('BannerAdWidget', 'MaxAdView 💰 impression');
              AdSafetyConfig.recordBannerImpression();
              final sink = AdManager().adapter?.eventSink;
              sink?.call(AdImpressionEvent(
                providerTag: '[AppLovin]',
                type: AdSlotType.banner,
                placement: placement,
              ));
              final revenue = appLovinRevenueEvent(ad,
                  type: AdSlotType.banner, placement: placement);
              if (revenue != null) sink?.call(revenue);
            },
            onAdExpandedCallback: (ad) =>
                SafeLogger.d('BannerAdWidget', 'MaxAdView expand'),
            onAdCollapsedCallback: (ad) =>
                SafeLogger.d('BannerAdWidget', 'MaxAdView collapse'),
          ),
        );
      },
    );
  }
}

/// T157 — notifies on every LAYOUT pass where this subtree's incoming width
/// changes, even when no Element rebuilds (e.g. an animating ancestor).
///
/// Deliberately NOT a [LayoutBuilder]: its reentrant layout callback silently
/// broke [VisibilityDetector]'s scroll callback (0 calls). This plain
/// [RenderProxyBox] builds its child eagerly, like [Padding]. It reports no
/// width; callers re-read the current one once notified.
class _AdmobWidthObserver extends SingleChildRenderObjectWidget {
  const _AdmobWidthObserver({required this.onWidthChanged, super.child});

  final VoidCallback onWidthChanged;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderAdmobWidthObserver(onWidthChanged);

  @override
  void updateRenderObject(
      BuildContext context, _RenderAdmobWidthObserver renderObject) {
    renderObject.onWidthChanged = onWidthChanged;
  }
}

class _RenderAdmobWidthObserver extends RenderProxyBox {
  _RenderAdmobWidthObserver(this.onWidthChanged);

  VoidCallback onWidthChanged;
  double? _lastWidth;
  bool _pendingReport = false;

  @override
  void performLayout() {
    super.performLayout();
    final maxWidth = constraints.maxWidth;
    final width = maxWidth.isFinite ? maxWidth : null;
    if (width == _lastWidth) return;
    _lastWidth = width;
    // Calling back into widget/element code (setState, etc.) synchronously
    // from inside performLayout — while Flutter is still laying THIS frame
    // out — is unsafe; deferring to a postFrameCallback is the same
    // pattern this file already uses everywhere else for exactly this
    // reason (see e.g. didPush, _onCanRequestAdsChanged).
    if (_pendingReport) return;
    _pendingReport = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _pendingReport = false;
      onWidthChanged();
    });
  }
}
