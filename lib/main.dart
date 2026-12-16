import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:zero_trust_core/zero_trust_core.dart';

import 'app/app_gate.dart';
import 'app/home_config.dart';
import 'l10n/l10n.dart';

/// The core's start: `.env`, English or Hebrew as picked in Settings (from
/// the first frame), the account server, then the links in account emails
/// before the first screen.
Future<void> main() => ztRunApp(
      config: homeAppConfig,
      beforeStart: () => dotenv.load(fileName: '.env'),
      server: () => ZtServer.fromEnv(dotenv.env),
      app: const ZeroTrustHomeApp(),
    );

class ZeroTrustHomeApp extends StatelessWidget {
  const ZeroTrustHomeApp({super.key, this.home = const AppGate()});

  final Widget home;

  @override
  Widget build(BuildContext context) {
    // Theme, language, the sign-in hand-off around [home], and any touch on
    // any screen counting as activity for auto-lock.
    return ZtAppFrame(
      // On-device task switcher label; the store name is Zero-Trust Home.
      title: 'ZT Home',
      localizationsDelegates: const [AppL10n.delegate],
      home: home,
    );
  }
}
