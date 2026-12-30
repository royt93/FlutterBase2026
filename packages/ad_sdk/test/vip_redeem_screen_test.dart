// Widget tests for the shared VipRedeemScreen (used identically by the host and
// the SDK example). Verifies it renders the inactive state, and that redeeming
// a valid signed key via the UI flips the hero to the active state.

import 'dart:convert';

import 'package:applovin_admob_sdk/applovin_admob_sdk.dart';
import 'package:applovin_admob_sdk/src/utils/ad_preferences.dart';
import 'package:applovin_admob_sdk/src/vip/_vip_entries_store.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

final _ed = Ed25519();

/// In-memory fake so VIP tests don't hit the real (unavailable-in-test)
/// flutter_secure_storage platform channel.
class _FakeVipEntriesStore extends VipEntriesStore {
  _FakeVipEntriesStore(super.prefs);
  String? _raw;
  @override
  Future<String?> getRaw() async => _raw;
  @override
  Future<void> setRaw(String json) async => _raw = json;
}

Future<String> _pubB64(SimpleKeyPair kp) async =>
    base64Url.encode((await kp.extractPublicKey()).bytes);

// AVP2, not AVP1 — round 72 gated AVP1 behind `allowLegacyV1` (default
// false); this file tests the redeem screen widget flow, not key-format
// legacy support, so it mints the currently-accepted-by-default format.
Future<String> _mint(SimpleKeyPair kp,
    {required int seconds, required String kid}) async {
  final farFuture = DateTime.now().add(const Duration(days: 3650));
  final payload = utf8
      .encode('$seconds|$kid|${farFuture.millisecondsSinceEpoch ~/ 1000}|');
  final sig = await _ed.sign(payload, keyPair: kp);
  return 'AVP2.${base64Url.encode(payload)}.${base64Url.encode(sig.bytes)}';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late SimpleKeyPair keyPair;
  late String pub;
  late VipManager vip;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    // The clock high-water mark set by one test must not leak into the next.
    AdPreferences.resetForTest();
    final prefs = await AdPreferences.getInstance();
    final store = _FakeVipEntriesStore(prefs);
    await VipManager(prefs, vipEntriesStore: store).revokeAll();
    keyPair = await _ed.newKeyPair();
    pub = await _pubB64(keyPair);
    vip = VipManager(prefs, vipEntriesStore: store);
    await vip.load();
    AdManager().debugVipManager = vip;
  });

  tearDown(() {
    AdManager().debugVipManager = null;
    vip.dispose();
  });

  // Tall surface so the whole ListView (hero → redeem → watch-ad → buy) is
  // built and tappable (default 800×600 leaves lower sections unbuilt).
  void useTallSurface(WidgetTester tester) {
    tester.view.physicalSize = const Size(1080, 4200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  testWidgets('renders inactive state with redeem + watch-ad + buy sections',
      (tester) async {
    useTallSurface(tester);
    await tester.pumpWidget(MaterialApp(
        home: VipRedeemScreen(publicKeyBase64: pub, showBuySection: true)));
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('VIP NOT ACTIVE'), findsOneWidget);
    expect(find.text('Enter VIP key'), findsOneWidget);
    expect(find.text('Watch ad → free VIP'), findsOneWidget);
    expect(find.text('Buy VIP'), findsOneWidget);
    expect(find.byType(TextField), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  // T307: the buy table shows fixed USD prices with no store behind them, so it
  // must be opt-in.
  testWidgets('the buy section is hidden unless the host asks for it',
      (tester) async {
    useTallSurface(tester);
    await tester
        .pumpWidget(MaterialApp(home: VipRedeemScreen(publicKeyBase64: pub)));
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('Buy VIP'), findsNothing);
    expect(find.text('Enter VIP key'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  // V-04: under an hour left must not read "0 hours left".
  testWidgets('less than an hour left never shows "0 hours left"',
      (tester) async {
    useTallSurface(tester);
    await vip.addVip(key: 'PROMO-SHORT', duration: const Duration(minutes: 30));
    await tester
        .pumpWidget(MaterialApp(home: VipRedeemScreen(publicKeyBase64: pub)));
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('0 hours left'), findsNothing);
    expect(find.text('1 hours left'), findsOneWidget);
    // The entry row joins the label with the date in ONE string, so an exact
    // match above cannot see it.
    expect(find.textContaining('0 hours left'), findsNothing);
    expect(find.textContaining('1 hours left'), findsNWidgets(2));
    await tester.pumpWidget(const SizedBox());
    await vip.revokeAll();
  });

  // V-04: a long key must not render hundreds of asterisks.
  // V-03: the clocks (30 s refresh, 1 s countdown) must not run for the whole
  // screen lifetime, only while an entry is active.
  testWidgets('clocks run only while a VIP entry is active', (tester) async {
    useTallSurface(tester);
    await tester
        .pumpWidget(MaterialApp(home: VipRedeemScreen(publicKeyBase64: pub)));
    await tester.pump(const Duration(milliseconds: 50));
    final state = tester.state(find.byType(VipRedeemScreen)) as dynamic;
    expect(state.debugTimersRunning, isFalse,
        reason: 'no active entry: nothing to count down');

    await vip.addVip(key: 'PROMO-CLOCK', duration: const Duration(hours: 2));
    await tester.pump(const Duration(milliseconds: 50));
    expect(state.debugTimersRunning, isTrue,
        reason: 'an entry became active while the screen was open');

    await vip.revokeAll();
    await tester.pump(const Duration(milliseconds: 50));
    expect(state.debugTimersRunning, isFalse,
        reason: 'the last active entry is gone: clocks stop');
    await tester.pumpWidget(const SizedBox());
  });

  // Review finding F1: a countdown clock restarted after a long idle period
  // must not show the time of the previous tick for its first second.
  testWidgets('countdown clock is reset when it restarts', (tester) async {
    useTallSurface(tester);
    await tester
        .pumpWidget(MaterialApp(home: VipRedeemScreen(publicKeyBase64: pub)));
    await tester.pump(const Duration(milliseconds: 50));
    final state = tester.state(find.byType(VipRedeemScreen)) as dynamic;
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)));
    final before = DateTime.now();
    await vip.addVip(key: 'PROMO-RESET', duration: const Duration(hours: 2));
    await tester.pump(const Duration(milliseconds: 50));
    expect((state.debugNow as DateTime).isBefore(before), isFalse,
        reason: 'the clock value is refreshed when the timers start');
    await tester.pumpWidget(const SizedBox());
    await vip.revokeAll();
  });

  // Review finding F2 was checked and disproved: with no vip manager the screen
  // is the static "SDK not ready" page (build returns before any listener), so
  // polling could never update it. Pin that no timer is wasted on that page.
  testWidgets('the SDK-not-ready page runs no clocks', (tester) async {
    useTallSurface(tester);
    AdManager().debugVipManager = null;
    await tester
        .pumpWidget(MaterialApp(home: VipRedeemScreen(publicKeyBase64: pub)));
    await tester.pump(const Duration(milliseconds: 50));
    final state = tester.state(find.byType(VipRedeemScreen)) as dynamic;
    expect(find.text('VIP is not ready yet. Please try again in a moment.'),
        findsOneWidget);
    expect(state.debugTimersRunning, isFalse);
    await tester.pumpWidget(const SizedBox());
  });

  // Review: VipManager answers from a protected clock and accepts a grant
  // stamped slightly ahead of the raw device clock; the raw VipEntry.isActive is
  // false until the raw clock catches up. The screen must follow the manager.
  Future<void> grantStampedAhead(Duration ahead) async {
    final prefs = await AdPreferences.getInstance();
    await prefs.setVipMaxObservedClockMs(
        DateTime.now().add(ahead).millisecondsSinceEpoch);
    await vip.addVip(key: 'PROMO-AHEAD', duration: const Duration(hours: 3));
    expect(vip.isActive, isTrue);
    expect(vip.entries.single.isActive, isFalse,
        reason: 'precondition: raw clock still before grantedAt');
  }

  testWidgets('clocks keep running while the manager is active but the raw '
      'entry clock lags', (tester) async {
    useTallSurface(tester);
    await tester
        .pumpWidget(MaterialApp(home: VipRedeemScreen(publicKeyBase64: pub)));
    await tester.pump(const Duration(milliseconds: 50));
    final state = tester.state(find.byType(VipRedeemScreen)) as dynamic;
    await grantStampedAhead(const Duration(seconds: 2));
    await tester.pump(const Duration(milliseconds: 50));
    expect(state.debugTimersRunning, isTrue,
        reason: 'VipManager says active: the refresh clock must not stop');
    await tester.pumpWidget(const SizedBox());
    await vip.revokeAll();
  });

  testWidgets('the screen recovers once the raw clock reaches grantedAt',
      (tester) async {
    useTallSurface(tester);
    await tester
        .pumpWidget(MaterialApp(home: VipRedeemScreen(publicKeyBase64: pub)));
    await tester.pump(const Duration(milliseconds: 50));
    await grantStampedAhead(const Duration(seconds: 2));
    await tester.pump(const Duration(milliseconds: 50));
    // Live for the manager, so shown at once with the real time left.
    expect(find.textContaining('hours left'), findsWidgets);
    expect(find.textContaining('1 hours left'), findsNothing);
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 2300)));
    await tester.pump(const Duration(seconds: 31));
    expect(find.textContaining('hours left'), findsWidgets,
        reason: 'the 30 s refresh picked the entry up once it became active');
    await tester.pumpWidget(const SizedBox());
    await vip.revokeAll();
  });

  testWidgets('a grant 30 minutes ahead of the clock is listed like any other',
      (tester) async {
    useTallSurface(tester);
    await grantStampedAhead(const Duration(minutes: 30));
    await tester
        .pumpWidget(MaterialApp(home: VipRedeemScreen(publicKeyBase64: pub)));
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('VIP ACTIVE'), findsOneWidget);
    expect(find.text('3 hours left'), findsOneWidget, reason: 'hero badge');
    expect(find.textContaining('3 hours left'), findsNWidgets(2),
        reason: 'badge and entry row');
    await tester.pumpWidget(const SizedBox());
    await vip.revokeAll();
  });

  testWidgets('a screen opened before the SDK has a VIP manager recovers',
      (tester) async {
    useTallSurface(tester);
    await vip.addVip(key: 'PROMO-LATE', duration: const Duration(hours: 3));
    AdManager().debugVipManager = null;
    await tester
        .pumpWidget(MaterialApp(home: VipRedeemScreen(publicKeyBase64: pub)));
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('VIP ACTIVE'), findsNothing);

    // What initialize() does: assign the manager, then bump initRevision.
    AdManager().debugVipManager = vip;
    AdManager().initRevision.value++;
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('VIP ACTIVE'), findsOneWidget);
    expect(find.textContaining('hours left'), findsWidgets);

    await vip.revokeAll();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('VIP NOT ACTIVE'), findsOneWidget,
        reason: 'it also subscribed to the manager that arrived late');
    await tester.pumpWidget(const SizedBox());
  });

  // Review: the SDK-not-ready page renders no animation, so no ticker may run.
  testWidgets('the SDK-not-ready page schedules no animation frames',
      (tester) async {
    useTallSurface(tester);
    AdManager().debugVipManager = null;
    await tester
        .pumpWidget(MaterialApp(home: VipRedeemScreen(publicKeyBase64: pub)));
    await tester.pump(const Duration(seconds: 2));
    expect(tester.binding.transientCallbackCount, 0);
    await tester.pumpWidget(const SizedBox());
    expect(tester.binding.transientCallbackCount, 0);
  });

  testWidgets('shimmer only runs while VIP is active; pulse while the redeem '
      'page is shown', (tester) async {
    useTallSurface(tester);
    await tester
        .pumpWidget(MaterialApp(home: VipRedeemScreen(publicKeyBase64: pub)));
    await tester.pump(const Duration(seconds: 2));
    final inactive = tester.binding.transientCallbackCount;
    expect(inactive, 1, reason: 'inactive: only the redeem-button pulse');

    await vip.addVip(key: 'PROMO-ANIM', duration: const Duration(hours: 2));
    await tester.pump(const Duration(seconds: 2));
    final active = tester.binding.transientCallbackCount;
    expect(active, greaterThan(inactive),
        reason: 'active: the crown/backdrop shimmer runs too');

    await vip.revokeAll();
    await tester.pump(const Duration(seconds: 2));
    expect(tester.binding.transientCallbackCount, lessThan(active),
        reason: 'revoked: shimmer stops again');

    await tester.pumpWidget(const SizedBox());
    expect(tester.binding.transientCallbackCount, 0);
  });

  testWidgets('the remaining badge follows the clock every second',
      (tester) async {
    useTallSurface(tester);
    await vip.addVip(key: 'PROMO-BADGE', duration: const Duration(hours: 5));
    var badgeBuilds = 0;
    await tester.pumpWidget(MaterialApp(
        home: VipRedeemScreen(
      publicKeyBase64: pub,
      strings: VipRedeemStrings(remainingHours: (h) {
        badgeBuilds++;
        return '$h hours left';
      }),
    )));
    await tester.pump(const Duration(milliseconds: 50));
    final before = badgeBuilds;
    await tester.pump(const Duration(seconds: 2));
    expect(badgeBuilds, greaterThan(before),
        reason: 'the badge is rebuilt by the 1 s clock, not only the 30 s one');
    await tester.pumpWidget(const SizedBox());
    await vip.revokeAll();
  });

  testWidgets('a long key is masked with a bounded number of asterisks',
      (tester) async {
    useTallSurface(tester);
    await vip.addVip(
        key: 'PROMO-${'A' * 60}', duration: const Duration(days: 3));
    await tester
        .pumpWidget(MaterialApp(home: VipRedeemScreen(publicKeyBase64: pub)));
    await tester.pump(const Duration(milliseconds: 50));

    final masked = find.byWidgetPredicate((w) =>
        w is Text &&
        (w.data ?? '').startsWith('PRO') &&
        (w.data ?? '').contains('*'));
    expect(masked, findsOneWidget);
    final text = (tester.widget(masked) as Text).data!;
    expect('*'.allMatches(text).length, lessThanOrEqualTo(12));
    await tester.pumpWidget(const SizedBox());
    await vip.revokeAll();
  });

  testWidgets(
      'entering a valid signed key and tapping Activate flips the hero '
      'to VIP ACTIVE', (tester) async {
    useTallSurface(tester);
    final code = await _mint(keyPair, seconds: 1, kid: 'k1');

    await tester
        .pumpWidget(MaterialApp(home: VipRedeemScreen(publicKeyBase64: pub)));
    await tester.pump(const Duration(milliseconds: 1200));

    await tester.enterText(find.byType(TextField), code);
    await tester.pump();
    await tester.tap(find.text('ACTIVATE'));
    // `onPressed` awaits a real SharedPreferences write (VipManager._save).
    // Under AutomatedTestWidgetsFlutterBinding that Future never resolves
    // from inside a tap-dispatched callback — flutter_test's documented
    // escape hatch is runAsync(), which runs a real event-loop turn outside
    // the test's synthetic time so the platform-channel reply is delivered.
    await tester.runAsync(() => Future<void>.delayed(
          const Duration(milliseconds: 50),
        ));
    await tester.pump();

    expect(find.text('VIP ACTIVE'), findsOneWidget);
    expect(find.text('VIP NOT ACTIVE'), findsNothing);

    // VipManager.isActive/expiresAt is checked against real DateTime.now(),
    // not the fake_async clock pump() advances — so pump() alone lets the
    // expiry Timer *fire* without the entry actually being real-time expired
    // yet, which just re-arms another Timer (leaked at teardown). runAsync()
    // genuinely sleeps past the 1s grant so the entry is really expired by
    // the time the Timer's virtual delay elapses below.
    await tester.runAsync(() => Future<void>.delayed(
          const Duration(milliseconds: 1100),
        ));
    await tester.pump(const Duration(seconds: 1, milliseconds: 200));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'entering a garbage key shows the invalid-key SnackBar and keeps the '
      'field populated (only the success branch clears it)', (tester) async {
    useTallSurface(tester);
    await tester
        .pumpWidget(MaterialApp(home: VipRedeemScreen(publicKeyBase64: pub)));
    await tester.pump(const Duration(milliseconds: 50));

    await tester.enterText(find.byType(TextField), 'not-a-real-key');
    await tester.pump();
    await tester.tap(find.text('ACTIVATE'));
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();

    expect(find.text('The VIP key you entered is invalid or expired.'),
        findsOneWidget);
    expect(find.text('VIP ACTIVE'), findsNothing);
    expect(find.text('not-a-real-key'), findsOneWidget,
        reason: 'field only clears on the success branch');
    expect(tester.takeException(), isNull);
  });

  // V-01: Enter on the keyboard calls `_onActivate` directly, bypassing the
  // button's disabled state, so Enter after re-focusing the field ran a second
  // redeem and answered "already used" even though the first had succeeded.
  testWidgets('pressing Enter twice while a redeem runs redeems once and shows '
      'no already-used message', (tester) async {
    useTallSurface(tester);
    final code = await _mint(keyPair, seconds: 2, kid: 'enter-twice-k1');

    await tester
        .pumpWidget(MaterialApp(home: VipRedeemScreen(publicKeyBase64: pub)));
    await tester.pump(const Duration(milliseconds: 1200));

    await tester.enterText(find.byType(TextField), code);
    await tester.pump();
    await tester.testTextInput.receiveAction(TextInputAction.done);
    // `_onActivate` unfocuses the field, so a second Enter needs the user to
    // tap the field again while the first redeem is still running.
    await tester.tap(find.byType(TextField));
    await tester.pump();
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await tester.pump();

    expect(find.text('This key has already been used on this device.'),
        findsNothing,
        reason: 'the second Enter must be ignored while the first redeems');
    expect(find.text('VIP ACTIVE'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // Let the 2 s grant expire so its timer is not left pending.
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(seconds: 3)));
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets(
      'redeeming the same signed key twice shows the already-used SnackBar '
      'on the second attempt and leaves the first activation intact',
      (tester) async {
    useTallSurface(tester);
    final code = await _mint(keyPair, seconds: 2, kid: 'reuse-k1');

    await tester
        .pumpWidget(MaterialApp(home: VipRedeemScreen(publicKeyBase64: pub)));
    await tester.pump(const Duration(milliseconds: 1200));

    // First redeem succeeds.
    await tester.enterText(find.byType(TextField), code);
    await tester.pump();
    await tester.tap(find.text('ACTIVATE'));
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();
    expect(find.text('VIP ACTIVE'), findsOneWidget);
    // Clear the first SnackBar ("VIP activated") outright — Scaffold-
    // Messenger otherwise queues the second showSnackBar call behind it,
    // and its dismiss animation timing is brittle to fake-clock pumping.
    ScaffoldMessenger.of(tester.element(find.byType(VipRedeemScreen)))
        .clearSnackBars();
    await tester.pump();

    // Second redeem of the identical key is rejected — ledger (T30) already
    // recorded its kid.
    await tester.enterText(find.byType(TextField), code);
    await tester.pump();
    await tester.tap(find.text('ACTIVATE'));
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();

    expect(find.text('This key has already been used on this device.'),
        findsOneWidget);
    expect(find.text('VIP ACTIVE'), findsOneWidget,
        reason: 'the first, successful activation must still stand');
    expect(find.text(code), findsOneWidget,
        reason: 'alreadyUsed branch does not clear the field');
    expect(tester.takeException(), isNull);

    // Let the short-lived grant actually expire in real time so VipManager's
    // expiry Timer fires and clears itself — otherwise flutter_test's
    // end-of-test invariant check flags it as a leaked pending Timer.
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(seconds: 3)));
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('privacy footer hidden when no onPrivacyPolicyTap',
      (tester) async {
    useTallSurface(tester);
    await tester
        .pumpWidget(MaterialApp(home: VipRedeemScreen(publicKeyBase64: pub)));
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('Privacy Policy'), findsNothing);

    await tester.pumpWidget(MaterialApp(
        home:
            VipRedeemScreen(publicKeyBase64: pub, onPrivacyPolicyTap: () {})));
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('Privacy Policy'), findsOneWidget);
  });

  testWidgets('privacy-options footer hidden when no onPrivacyOptionsTap',
      (tester) async {
    useTallSurface(tester);
    await tester
        .pumpWidget(MaterialApp(home: VipRedeemScreen(publicKeyBase64: pub)));
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('Privacy Options'), findsNothing);

    await tester.pumpWidget(MaterialApp(
        home:
            VipRedeemScreen(publicKeyBase64: pub, onPrivacyOptionsTap: () {})));
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('Privacy Options'), findsOneWidget);
  });

  testWidgets('tapping privacy-options footer invokes onPrivacyOptionsTap',
      (tester) async {
    useTallSurface(tester);
    var tapped = false;
    await tester.pumpWidget(MaterialApp(
        home: VipRedeemScreen(
            publicKeyBase64: pub, onPrivacyOptionsTap: () => tapped = true)));
    // Entry stagger animation is 1100ms; a repeating pulse controller means
    // pumpAndSettle never quiesces, so advance a fixed duration instead.
    await tester.pump(const Duration(milliseconds: 1200));

    await tester.tap(find.text('Privacy Options'));
    await tester.pump();

    expect(tapped, isTrue);
  });

  testWidgets(
      'round-29 audit (MINOR): the redeem key field rejects a huge paste '
      'instead of running Ed25519 verify on it unbounded', (tester) async {
    useTallSurface(tester);
    await tester
        .pumpWidget(MaterialApp(home: VipRedeemScreen(publicKeyBase64: pub)));
    await tester.pump(const Duration(milliseconds: 50));

    await tester.enterText(find.byType(TextField), 'A' * 5000);
    await tester.pump();

    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.controller!.text.length, lessThanOrEqualTo(512),
        reason: 'a multi-KB paste must be truncated at the input boundary, '
            'not passed whole into verifySignedVipKey (pure-Dart Ed25519/'
            'SHA-512, cost scales with input length, runs on the UI isolate)');
  });
}
