// K-02: one wrong-typed field must not wipe the valid COPPA / CCPA flags that
// sit next to it in the same stored blob.

import 'package:applovin_admob_sdk/src/consent/consent_settings.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a wrong-typed country keeps the valid COPPA and do-not-sell flags', () {
    final s = ConsentSettings.decode(
      '{"hasUserConsent":true,"isAgeRestrictedUser":true,"doNotSell":true,'
      '"hasBeenAsked":true,"country":5}',
    );
    expect(s.isAgeRestrictedUser, isTrue);
    expect(s.doNotSell, isTrue);
    expect(s.hasUserConsent, isTrue);
    expect(s.hasBeenAsked, isTrue);
    expect(s.country, isNull);
  });

  test('a wrong-typed doNotSell does not drop a valid COPPA flag', () {
    final s = ConsentSettings.decode(
      '{"isAgeRestrictedUser":true,"doNotSell":"true","hasUserConsent":true}',
    );
    expect(s.isAgeRestrictedUser, isTrue);
    expect(s.hasUserConsent, isTrue);
    expect(s.doNotSell, isFalse, reason: 'a string is not a bool: not trusted');
  });

  test('a wrong-typed isAgeRestrictedUser does not drop a valid doNotSell', () {
    final s = ConsentSettings.decode(
      '{"isAgeRestrictedUser":1,"doNotSell":true}',
    );
    expect(s.doNotSell, isTrue);
    expect(s.isAgeRestrictedUser, isFalse);
  });

  test('a bad askedAt string is ignored without losing other fields', () {
    final s = ConsentSettings.decode(
      '{"doNotSell":true,"askedAt":"not-a-date"}',
    );
    expect(s.doNotSell, isTrue);
    expect(s.askedAt, isNull);
  });

  test(
    'existing behaviour: null, empty, non-object and truncated -> unset',
    () {
      expect(ConsentSettings.decode(null), ConsentSettings.unset);
      expect(ConsentSettings.decode(''), ConsentSettings.unset);
      expect(ConsentSettings.decode('[1,2]'), ConsentSettings.unset);
      expect(ConsentSettings.decode('{"doNotSell":tr'), ConsentSettings.unset);
    },
  );

  test('a well-formed blob round-trips', () {
    final a = ConsentSettings(
      hasUserConsent: true,
      isAgeRestrictedUser: true,
      doNotSell: true,
      hasBeenAsked: true,
      askedAt: DateTime.utc(2026, 12, 26),
      country: 'VN',
    );
    final b = ConsentSettings.decode(ConsentSettings.encode(a));
    expect(b.toJson(), a.toJson());
  });
}
