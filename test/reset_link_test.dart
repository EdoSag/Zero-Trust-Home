import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zero_trust_core/zero_trust_core.dart';
import 'package:zerotrust_home/app/app_gate.dart';
import 'package:zerotrust_home/app/email_links.dart';

void main() {
  tearDown(() => EmailLinks.recoveryPending = false);

  ProviderContainer container() {
    final c = ProviderContainer(
      overrides: [
        ztSessionEventsProvider.overrideWith(
          (ref) => const Stream<AccountSessionEvent>.empty(),
        ),
        ztPasswordRecoveryProvider.overrideWith(HomePasswordRecovery.new),
      ],
    );
    addTearDown(c.dispose);
    return c;
  }

  test('no reset link: not in recovery', () {
    expect(container().read(ztPasswordRecoveryProvider), isFalse);
  });

  test('a reset link that signed in before the gate listened still opens '
      'the reset screen, until it is done', () {
    // What the link handler sets once the link's sign-in succeeded.
    EmailLinks.recoveryPending = true;
    final c = container();
    expect(c.read(ztPasswordRecoveryProvider), isTrue);
    c.read(ztPasswordRecoveryProvider.notifier).done();
    expect(c.read(ztPasswordRecoveryProvider), isFalse);
    expect(EmailLinks.recoveryPending, isFalse);
    // A later start of the gate doesn't reopen it.
    expect(container().read(ztPasswordRecoveryProvider), isFalse);
  });
}
