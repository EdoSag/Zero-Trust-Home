import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:zero_trust_core/zero_trust_core.dart';

import '../l10n/l10n.dart';
import '../quick/quick_store.dart';
import '../quick/quick_taps.dart';
import '../ui/home_page.dart';
import 'email_links.dart';

/// The shared account gate ([ZtAccountGate]) around Home.
///
/// With an account: sign in, unlock with the password or biometrics,
/// recovery key first. Without one ("Use without an account"): homes,
/// rooms and devices stay on this device under a key made on the device,
/// and unlock with the phone's screen lock or the app passcode. Signing in
/// later offers to move them into the account.
class AppGate extends ConsumerWidget {
  const AppGate({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => ZtAccountGate(
    emailRedirectTo: EmailLinks.confirmed,
    passwordResetRedirectTo: EmailLinks.passwordReset,
    // Signed out: nothing of the account stays for the controls panel.
    onSignedOut: () => ref.read(quickClearsProvider.notifier).clear().ignore(),
    home: (_) => const HomeShell(),
  );
}

/// [PasswordRecovery] that also sees a reset link which signed in before
/// anything listened: a link that starts the app can finish signing in
/// first ([EmailLinks.recoveryPending]).
class HomePasswordRecovery extends PasswordRecovery {
  @override
  bool build() {
    final listening = super.build();
    return listening || EmailLinks.recoveryPending;
  }

  @override
  void done() {
    EmailLinks.recoveryPending = false;
    super.done();
  }
}

/// Home once unlocked: keeps sync running under the pages, and carries out
/// a tap from the phone's controls panel that opened the app.
class HomeShell extends ConsumerStatefulWidget {
  const HomeShell({super.key});

  @override
  ConsumerState<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends ConsumerState<HomeShell> {
  StreamSubscription<void>? _taps;

  @override
  void initState() {
    super.initState();
    _taps = ref.read(quickVaultProvider).taps.listen((_) => _runTap());
    WidgetsBinding.instance.addPostFrameCallback((_) => _runTap());
  }

  @override
  void dispose() {
    _taps?.cancel();
    super.dispose();
  }

  Future<void> _runTap() async {
    if (!mounted) return;
    final l = context.l10n;
    final messenger = ScaffoldMessenger.of(context);
    String? said;
    try {
      said = await ref.read(quickTapsProvider).run(l);
    } on Object {
      said = null;
    }
    if (said == null || !mounted) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(said), duration: const Duration(seconds: 4)),
      );
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(ztSyncControllerProvider);
    ref.watch(quickSyncProvider);
    return const HomePage();
  }
}
