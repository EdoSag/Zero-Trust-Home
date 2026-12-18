import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zero_trust_core/zero_trust_core.dart';
import 'package:zerotrust_home/app/home_config.dart';

/// No links from the phone: the test hands the link in itself.
class _NoLinks implements ZtLinkSource {
  @override
  Future<String?> initialLink() async => null;

  @override
  Stream<String> get links => const Stream.empty();
}

void main() {
  tearDown(ZtEmailLinks.debugReset);

  ProviderContainer container() {
    final c = ProviderContainer(
      overrides: [
        ztSessionEventsProvider.overrideWith(
          (ref) => const Stream<AccountSessionEvent>.empty(),
        ),
      ],
    );
    addTearDown(c.dispose);
    return c;
  }

  test("Home's reset link address is unchanged", () {
    expect(
      ZtEmailLinks.passwordResetFor(homeAppConfig.appId),
      'https://zerotrust.bz/auth/home/',
    );
    expect(ZtEmailLinks.confirmed, 'https://zerotrust.bz/auth/confirmed/');
  });

  test('no reset link: not in recovery', () {
    expect(container().read(ztPasswordRecoveryProvider), isFalse);
  });

  test(
      'a reset link that signed in before the gate listened still opens '
      'the reset screen, until it is done', () async {
    final verified = <String>[];
    await ZtEmailLinks.listen(
      source: _NoLinks(),
      verifyRecovery: (token) async => verified.add(token),
      onWeb: false,
    );
    // The link that opened the app, signed in before any screen listened.
    await ZtEmailLinks.handle(
      'https://zerotrust.bz/auth/home/#token_hash=abc&type=recovery',
    );
    expect(verified, ['abc']);

    final c = container();
    expect(c.read(ztPasswordRecoveryProvider), isTrue);
    c.read(ztPasswordRecoveryProvider.notifier).done();
    expect(c.read(ztPasswordRecoveryProvider), isFalse);
    expect(ZtEmailLinks.recoveryPending, isFalse);
    // A later start of the gate doesn't reopen it.
    expect(container().read(ztPasswordRecoveryProvider), isFalse);
  });
}
