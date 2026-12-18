import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show User;
import 'package:zero_trust_core/zero_trust_core.dart';
import 'package:zerotrust_home/adapters/tuya/tuya_adapter.dart';
import 'package:zerotrust_home/adapters/tuya/tuya_codec.dart';
import 'package:zerotrust_home/adapters/tuya/tuya_finder.dart';
import 'package:zerotrust_home/adapters/tuya/tuya_link.dart';
import 'package:zerotrust_home/adapters/tuya/tuya_providers.dart';
import 'package:zerotrust_home/data/home_store.dart';
import 'package:zerotrust_home/model/device.dart';
import 'package:zerotrust_home/ui/add_device_page.dart';
import 'package:zerotrust_home/ui/home_page.dart';
import 'package:zerotrust_home/ui/tuya_add_page.dart';

import 'package:zerotrust_home/adapters/tuya/tuya_share.dart';
import 'package:zerotrust_home/ui/tuya_link_page.dart';

import '../support/app.dart';
import '../support/fake_tuya_cloud.dart';

/// Pairs without a network: answers the way a plug with power metering
/// would, or fails with [failure].
class FakePairing extends TuyaAdapter {
  TuyaFailure? failure;

  /// The only protocol the device speaks; the others go unanswered.
  TuyaVersion? speaks;

  /// Answers like a power strip with 4 outlets, USB and power metering.
  bool strip = false;
  final asked =
      <({String ip, String deviceId, String key, TuyaVersion version})>[];

  @override
  Future<List<HomeDevice>> pair({
    required String homeId,
    required String? roomId,
    required String name,
    required String deviceId,
    required String ip,
    required TuyaVersion version,
    required String localKey,
    required String Function() newId,
    TuyaPartNamer? partName,
  }) async {
    asked.add((ip: ip, deviceId: deviceId, key: localKey, version: version));
    if (failure != null) throw TuyaException(failure!);
    if (speaks != null && version != speaks) {
      throw const TuyaException(TuyaFailure.unreachable);
    }
    final dps = strip
        ? <String, dynamic>{
            '1': true,
            '2': true,
            '3': false,
            '4': true,
            '7': false,
            '19': 120,
          }
        : <String, dynamic>{'1': true, '19': 120};
    return [
      for (final p in tuyaParts(dps))
        () {
          final address = TuyaAddress(
            deviceId: deviceId,
            localKey: localKey,
            ip: ip,
            version: version,
            onOffDp: p.onOff,
            powerDp: p.power,
          );
          return HomeDevice(
            id: newId(),
            homeId: homeId,
            roomId: roomId,
            name: partName?.call(name, p.part, p.number) ?? name,
            type: p.type,
            adapter: TuyaAdapter.adapterId,
            address: address.toJson(),
            capabilities: address.capabilities,
          );
        }(),
    ];
  }
}

const kettle = TuyaAnnouncement(
  deviceId: 'bf1234567890abcdefghij',
  ip: '192.168.1.50',
  versionText: '3.4',
);
const old = TuyaAnnouncement(
  deviceId: 'old1234567890',
  ip: '192.168.1.60',
  versionText: '3.1',
);

late FakePairing pairing;
late FakeTuyaCloud cloud;
late FakeFinder finder;

/// Looks up linked devices' addresses without a network: answers [result].
class FakeFinder extends TuyaFinder {
  TuyaFindResult result = const TuyaFindResult(
    found: {},
    vpn: false,
    searched: true,
  );
  final asked = <List<String>>[];

  @override
  Future<TuyaFindResult> find(
    List<TuyaSharedDevice> devices, {
    Set<String> skip = const {},
  }) async {
    asked.add([for (final d in devices) d.deviceId]);
    return result;
  }
}

User account(String id) => User(
  id: id,
  appMetadata: const {},
  userMetadata: const {},
  aud: '',
  createdAt: '',
);

/// Who is signed in; tests change it to sign out or switch accounts.
final signedIn = NotifierProvider<SignedIn, User?>(SignedIn.new);

class SignedIn extends Notifier<User?> {
  @override
  User? build() => account('u1');
  void set(User? user) => state = user;
}

Widget tuyaApp(
  Widget home, {
  List<TuyaAnnouncement> found = const [kettle, old],
  List<HomeDevice> devices = const [],
  Locale locale = ZtLanguages.english,
}) {
  pairing = FakePairing();
  cloud = FakeTuyaCloud();
  finder = FakeFinder();
  return app(
    home,
    homes: const [flat],
    rooms: const [living, kitchen],
    devices: devices,
    adapters: [FakeAdapter(id: 'tuya')],
    locale: locale,
    overrides: [
      tuyaAccountProvider.overrideWith(
        (ref) => ref.watch(signedIn)?.id ?? 'local',
      ),
      tuyaAdapterProvider.overrideWithValue(pairing),
      tuyaFinderProvider.overrideWithValue(finder),
      tuyaShareProvider.overrideWithValue(TuyaShare(send: cloud.send)),
      tuyaFoundProvider.overrideWith(
        (ref) => Stream.value({for (final f in found) f.deviceId: f}),
      ),
    ],
  );
}

/// The search spinner never rests, so `pumpAndSettle` would not return.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 4; i++) {
    await tester.pump(const Duration(milliseconds: 200));
  }
}

void phone(WidgetTester tester) {
  tester.view.physicalSize = const Size(360, 720);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

ListTile rowOf(WidgetTester tester, String title) => tester.widget<ListTile>(
  find.ancestor(of: find.text(title), matching: find.byType(ListTile)),
);

/// Opens "Link Smart Life" from the list of found devices, enters the user
/// code and asks for the QR code.
Future<void> startLink(WidgetTester tester, {String code = 'Ab12Cd'}) async {
  await tester.tap(find.text('Link Smart Life · Experimental'));
  await settle(tester);
  expect(find.byType(TuyaLinkPage), findsOneWidget);
  expect(find.textContaining('Experimental: Tuya may'), findsOneWidget);
  await tester.enterText(find.byType(TextFormField), code);
  await tester.tap(find.text('Show the code to scan'));
  await settle(tester);
}

void main() {
  testWidgets('linking Smart Life fills in names and keys', (tester) async {
    phone(tester);
    await tester.pumpWidget(tuyaApp(const TuyaAddPage()));
    await settle(tester);
    // The link is offered above the found devices, on screen without
    // scrolling.
    final link = tester.getRect(find.text('Link Smart Life · Experimental'));
    final first = tester.getRect(find.text('Device at 192.168.1.50'));
    expect(link.bottom, lessThan(first.top));
    expect(link.bottom, lessThan(720));

    await startLink(tester);
    // The code is shown whole, dark on white, and the page waits.
    final qr = tester.getRect(find.byKey(const Key('tuya-link-qr')));
    expect(qr.width, greaterThanOrEqualTo(240));
    expect(qr.left, greaterThanOrEqualTo(0));
    expect(qr.right, lessThanOrEqualTo(360));
    expect(qr.bottom, lessThan(720));
    expect(find.textContaining('Waiting for you to approve'), findsOneWidget);
    expect(find.byType(TuyaLinkPage), findsOneWidget);

    cloud.approved = true;
    await tester.pump(const Duration(seconds: 2));
    await settle(tester);

    // Signed out again, and back on the list, which now knows the plug.
    expect(cloud.signedOut, hasLength(1));
    expect(cloud.badRequests, isEmpty);
    expect(find.byType(TuyaLinkPage), findsNothing);
    expect(find.text('2 device keys read'), findsOneWidget);
    expect(find.text('2 keys ready. Tap to link again.'), findsOneWidget);
    expect(rowOf(tester, 'Kettle').enabled, isTrue);
    expect(find.text('At 192.168.1.50 · key ready'), findsOneWidget);

    await tester.tap(find.text('Kettle'));
    await settle(tester);
    expect(find.byType(TuyaPairPage), findsOneWidget);
    expect(find.widgetWithText(TextFormField, 'Kettle'), findsOneWidget);
    await tester.tap(find.text('Connect'));
    await settle(tester);
    expect(pairing.asked.single.key, 'abcdefghijklmnop');
    expect(pairing.asked.single.deviceId, kettle.deviceId);
  });

  testWidgets('linking gives a saved device its new key', (tester) async {
    phone(tester);
    await tester.pumpWidget(
      tuyaApp(
        const TuyaAddPage(),
        devices: [
          HomeDevice(
            id: 'd9',
            homeId: 'h1',
            name: 'My kettle',
            adapter: 'tuya',
            address: {
              'deviceId': kettle.deviceId,
              'localKey': 'old-key-old-key-',
              'ip': '192.168.1.50',
              'version': '3.4',
            },
          ),
        ],
      ),
    );
    await settle(tester);
    cloud.approved = true;
    await startLink(tester);
    await settle(tester);

    expect(
      find.text('2 device keys read, 1 saved device got its new key'),
      findsOneWidget,
    );
    final container = ProviderScope.containerOf(
      tester.element(find.byType(TuyaAddPage)),
    );
    final saved = container.read(devicesProvider).value!.single;
    expect(saved.address['localKey'], 'abcdefghijklmnop');
    expect(saved.name, 'My kettle');
    expect(saved.address['ip'], '192.168.1.50');
  });

  testWidgets('keys don\'t pass to the next account', (tester) async {
    phone(tester);
    await tester.pumpWidget(tuyaApp(const TuyaAddPage()));
    await settle(tester);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(TuyaAddPage)),
    );
    cloud.approved = true;
    await startLink(tester);
    await settle(tester);
    expect(rowOf(tester, 'Kettle').enabled, isTrue);

    // Signing out forgets the keys, and so does another account signing in.
    container.read(signedIn.notifier).set(null);
    await settle(tester);
    expect(container.read(tuyaKeysProvider), isEmpty);
    container.read(signedIn.notifier).set(account('u2'));
    await settle(tester);
    expect(find.text('Kettle'), findsNothing);
    expect(find.text('Device at 192.168.1.50'), findsOneWidget);

    // Keys that arrive for an account that has left are dropped.
    await container.read(tuyaKeysProvider.notifier).take(const [
      TuyaSharedDevice(
        deviceId: 'bf1234567890abcdefghij',
        name: 'Kettle',
        localKey: 'abcdefghijklmnop',
      ),
    ], account: 'u1');
    expect(container.read(tuyaKeysProvider), isEmpty);
  });

  testWidgets('a wrong user code is explained and can be retried', (
    tester,
  ) async {
    phone(tester);
    await tester.pumpWidget(tuyaApp(const TuyaAddPage()));
    await settle(tester);
    await startLink(tester, code: 'wrong');
    expect(find.textContaining("Tuya doesn't know this user code"), findsOne);
    expect(find.byKey(const Key('tuya-link-qr')), findsNothing);
    // The message pushes the button down on a small phone: still reachable.
    await tester.scrollUntilVisible(
      find.text('Show the code to scan'),
      100,
      scrollable: find
          .descendant(
            of: find.byType(TuyaLinkPage),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    final button = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'Show the code to scan'),
    );
    expect(button.onPressed, isNotNull);
  });

  testWidgets('leaving the page stops asking Tuya', (tester) async {
    phone(tester);
    await tester.pumpWidget(tuyaApp(const TuyaAddPage()));
    await settle(tester);
    await startLink(tester);
    await tester.pageBack();
    await settle(tester);
    await tester.pump(const Duration(seconds: 2));
    final asked = cloud.asked;
    await tester.pump(const Duration(seconds: 10));
    expect(cloud.asked, asked);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the link page reads right to left in Hebrew', (tester) async {
    phone(tester);
    await tester.pumpWidget(
      tuyaApp(const TuyaAddPage(), locale: ZtLanguages.hebrew),
    );
    await settle(tester);
    await tester.tap(find.text('קישור Smart Life · ניסיוני'));
    await settle(tester);
    expect(find.text('קוד משתמש'), findsOneWidget);
    expect(find.text('הצגת הקוד לסריקה'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Tuya is a way to add a device, and lists what it found', (
    tester,
  ) async {
    phone(tester);
    await tester.pumpWidget(tuyaApp(const AddDevicePage()));
    await settle(tester);
    await tester.scrollUntilVisible(find.text('Tuya / Smart Life'), 200);
    expect(rowOf(tester, 'Tuya / Smart Life').enabled, isTrue);
    await tester.tap(find.text('Tuya / Smart Life'));
    await settle(tester);

    expect(find.byType(TuyaAddPage), findsOneWidget);
    expect(rowOf(tester, 'Device at 192.168.1.50').enabled, isTrue);
    expect(find.text('ID ending in ghij · protocol 3.4'), findsOneWidget);
    // A device this version can't talk to is listed, greyed out.
    expect(rowOf(tester, 'Device at 192.168.1.60').enabled, isFalse);
    expect(find.text("Protocol 3.1 isn't supported yet"), findsOneWidget);
    expect(find.text('Looking for devices on your Wi-Fi…'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a device that is already added can\'t be added twice', (
    tester,
  ) async {
    phone(tester);
    await tester.pumpWidget(
      tuyaApp(
        const TuyaAddPage(),
        devices: [
          HomeDevice(
            id: 'd9',
            homeId: 'h1',
            name: 'Kettle',
            adapter: 'tuya',
            address: {'deviceId': kettle.deviceId},
          ),
        ],
      ),
    );
    await settle(tester);
    expect(rowOf(tester, 'Device at 192.168.1.50').enabled, isFalse);
    expect(find.text('Already added'), findsOneWidget);
  });

  testWidgets('pairing a found plug saves it and returns to the home', (
    tester,
  ) async {
    phone(tester);
    await tester.pumpWidget(tuyaApp(const HomePage()));
    await settle(tester);
    await tester.tap(find.text('Add a device').first);
    await settle(tester);
    await tester.scrollUntilVisible(find.text('Tuya / Smart Life'), 200);
    await tester.tap(find.text('Tuya / Smart Life'));
    await settle(tester);
    await tester.tap(find.text('Device at 192.168.1.50'));
    await settle(tester);

    expect(find.byType(TuyaPairPage), findsOneWidget);
    // Found on the network: nothing to type but the name and the key.
    expect(find.text('IP address'), findsNothing);
    expect(find.text('Device ID'), findsNothing);

    await tester.enterText(find.byType(TextFormField).first, 'Kettle');
    await tester.tap(find.text('Connect'));
    await settle(tester);
    expect(find.text('A local key has 16 characters.'), findsOneWidget);
    expect(pairing.asked, isEmpty);

    await tester.tap(find.text('Not in a room'));
    await settle(tester);
    await tester.tap(find.text('Kitchen').last);
    await settle(tester);
    await tester.enterText(find.byType(TextFormField).last, '0123456789abcdef');
    await tester.tap(find.text('Connect'));
    await settle(tester);

    expect(pairing.asked.single, (
      ip: '192.168.1.50',
      deviceId: kettle.deviceId,
      key: '0123456789abcdef',
      version: TuyaVersion.v34,
    ));
    final saved = repo.devices.single;
    expect(saved.name, 'Kettle');
    expect(saved.roomId, 'r2');
    expect(saved.adapter, 'tuya');
    expect(saved.capabilities, {Capability.onOff, Capability.power});
    expect(TuyaAddress.parse(saved.address)!.localKey, '0123456789abcdef');

    // Back on the home, with the new device on it.
    expect(find.byType(HomePage), findsOneWidget);
    expect(find.byType(TuyaPairPage), findsNothing);
    expect(find.byType(AddDevicePage), findsNothing);
    expect(find.text('Kettle added'), findsOneWidget);
    expect(find.text('Kettle'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a power strip becomes a tile per outlet, USB and power', (
    tester,
  ) async {
    phone(tester);
    await tester.pumpWidget(tuyaApp(const HomePage()));
    await settle(tester);
    pairing.strip = true;
    await tester.tap(find.text('Add a device').first);
    await settle(tester);
    await tester.scrollUntilVisible(find.text('Tuya / Smart Life'), 200);
    await tester.tap(find.text('Tuya / Smart Life'));
    await settle(tester);
    await tester.tap(find.text('Device at 192.168.1.50'));
    await settle(tester);
    await tester.enterText(find.byType(TextFormField).first, 'Desk strip');
    await tester.enterText(find.byType(TextFormField).last, '0123456789abcdef');
    await tester.tap(find.text('Connect'));
    await settle(tester);

    final saved = repo.devices;
    expect(saved.map((d) => d.name), [
      'Desk strip',
      'Desk strip · outlet 1',
      'Desk strip · outlet 2',
      'Desk strip · outlet 3',
      'Desk strip · outlet 4',
      'Desk strip · USB',
    ]);
    // One saved device per tile, each with its own id, all one strip.
    expect(saved.map((d) => d.id).toSet(), hasLength(6));
    expect(saved.map((d) => d.address['deviceId']).toSet(), {kettle.deviceId});
    expect(saved.first.capabilities, {Capability.power});
    expect(saved[2].capabilities, {Capability.onOff});
    expect(TuyaAddress.parse(saved[2].address)!.onOffDp, '2');
    expect(TuyaAddress.parse(saved.last.address)!.onOffDp, '7');
    expect(find.text('Desk strip added (6 tiles)'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a wrong key and a silent device get their own message', (
    tester,
  ) async {
    phone(tester);
    await tester.pumpWidget(tuyaApp(const TuyaPairPage(found: kettle)));
    await settle(tester);
    await tester.enterText(find.byType(TextFormField).last, 'ffffffffffffffff');

    pairing.failure = TuyaFailure.keyRejected;
    await tester.tap(find.text('Connect'));
    await settle(tester);
    expect(find.textContaining("didn't accept this key"), findsOneWidget);
    expect(repo.devices, isEmpty);

    pairing.failure = TuyaFailure.unreachable;
    await tester.tap(find.text('Connect'));
    await settle(tester);
    expect(find.textContaining('No answer from 192.168.1.50'), findsOneWidget);
    expect(find.textContaining("didn't accept this key"), findsNothing);
    expect(repo.devices, isEmpty);
    // Still on the page, ready for another try.
    expect(find.byType(TuyaPairPage), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('by hand: address, id and version are asked for', (tester) async {
    phone(tester);
    await tester.pumpWidget(tuyaApp(const TuyaAddPage(), found: const []));
    await settle(tester);
    await tester.tap(find.text('Enter the address by hand'));
    await settle(tester);

    await tester.enterText(find.byType(TextFormField).last, '0123456789abcdef');
    await tester.ensureVisible(find.text('Connect'));
    await tester.tap(find.text('Connect'));
    await settle(tester);
    expect(find.text('Required'), findsNWidgets(2));
    expect(pairing.asked, isEmpty);

    await tester.enterText(
      find.widgetWithText(TextFormField, 'IP address'),
      ' 10.0.0.8 ',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Device ID'),
      'abc123',
    );
    await tester.ensureVisible(find.text('Connect'));
    await tester.tap(find.text('Connect'));
    await settle(tester);
    expect(pairing.asked.single.ip, '10.0.0.8');
    expect(pairing.asked.single.deviceId, 'abc123');
    expect(repo.devices.single.name, 'Smart plug');
    expect(tester.takeException(), isNull);
  });

  testWidgets('a linked device that isn\'t heard is added by its address', (
    tester,
  ) async {
    phone(tester);
    await tester.pumpWidget(tuyaApp(const TuyaAddPage(), found: const []));
    await settle(tester);
    await startLink(tester);
    cloud.approved = true;
    await tester.pump(const Duration(seconds: 2));
    await settle(tester);

    // The plug is listed though nothing was heard; the door sensor sits
    // behind a hub and isn't.
    expect(find.text('Kettle'), findsOneWidget);
    expect(
      find.text("Its address wasn't found. Tap to enter it."),
      findsOneWidget,
    );
    expect(find.text('Door sensor'), findsNothing);
    // It was looked for by its key, once; the hub's sensor wasn't.
    expect(finder.asked, [
      [kettle.deviceId],
    ]);

    await tester.tap(find.text('Kettle'));
    await settle(tester);
    expect(find.byType(TuyaPairPage), findsOneWidget);
    expect(find.text(kettle.deviceId), findsOneWidget);
    expect(find.text('Automatic'), findsOneWidget);

    pairing.speaks = TuyaVersion.v34;
    await tester.enterText(
      find.widgetWithText(TextFormField, 'IP address'),
      '192.168.1.77',
    );
    await tester.ensureVisible(find.text('Connect'));
    await tester.tap(find.text('Connect'));
    await settle(tester);
    expect(pairing.asked.map((a) => a.version), [
      TuyaVersion.v35,
      TuyaVersion.v34,
    ]);
    expect(pairing.asked.last.key, 'abcdefghijklmnop');
    expect(pairing.asked.last.ip, '192.168.1.77');
    final saved = repo.devices.single;
    expect(saved.name, 'Kettle');
    expect(saved.address['version'], '3.4');
    expect(tester.takeException(), isNull);
  });

  testWidgets('a linked device that isn\'t heard is found by its key', (
    tester,
  ) async {
    phone(tester);
    await tester.pumpWidget(tuyaApp(const TuyaAddPage(), found: const []));
    await settle(tester);
    finder.result = TuyaFindResult(
      found: {
        kettle.deviceId: TuyaAnnouncement(
          deviceId: kettle.deviceId,
          ip: '192.168.1.77',
          versionText: '3.4',
        ),
      },
      vpn: false,
      searched: true,
    );
    await startLink(tester);
    cloud.approved = true;
    await tester.pump(const Duration(seconds: 2));
    await settle(tester);

    // Listed with the address it was found at: nothing to type.
    expect(find.text('Kettle'), findsOneWidget);
    expect(
      find.text("Its address wasn't found. Tap to enter it."),
      findsNothing,
    );
    await tester.tap(find.text('Kettle'));
    await settle(tester);
    expect(find.byType(TuyaPairPage), findsOneWidget);

    pairing.speaks = TuyaVersion.v34;
    await tester.ensureVisible(find.text('Connect'));
    await tester.tap(find.text('Connect'));
    await settle(tester);
    expect(pairing.asked.map((a) => a.version), [TuyaVersion.v34]);
    expect(pairing.asked.single.ip, '192.168.1.77');
    expect(repo.devices.single.name, 'Kettle');
    expect(tester.takeException(), isNull);
  });

  testWidgets('with a VPN on, the search says so and can look again', (
    tester,
  ) async {
    phone(tester);
    await tester.pumpWidget(tuyaApp(const TuyaAddPage(), found: const []));
    await settle(tester);
    finder.result = const TuyaFindResult(found: {}, vpn: true, searched: true);
    await startLink(tester);
    cloud.approved = true;
    await tester.pump(const Duration(seconds: 2));
    await settle(tester);

    expect(find.textContaining('A VPN is on in this phone'), findsOneWidget);
    await tester.tap(find.text('Look for their addresses again'));
    await settle(tester);
    expect(finder.asked, hasLength(2));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a device that answers on no version is reported once', (
    tester,
  ) async {
    phone(tester);
    await tester.pumpWidget(tuyaApp(const TuyaPairPage()));
    await settle(tester);
    pairing.failure = TuyaFailure.unreachable;
    await tester.enterText(
      find.widgetWithText(TextFormField, 'IP address'),
      '10.0.0.8',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Device ID'),
      'abc123',
    );
    await tester.enterText(find.byType(TextFormField).last, '0123456789abcdef');
    await tester.ensureVisible(find.text('Connect'));
    await tester.tap(find.text('Connect'));
    await settle(tester);
    expect(pairing.asked, hasLength(3));
    expect(find.textContaining('No answer from 10.0.0.8'), findsOneWidget);
    expect(repo.devices, isEmpty);
  });

  testWidgets('with nothing heard, the search says what may be in the way', (
    tester,
  ) async {
    phone(tester);
    await tester.pumpWidget(tuyaApp(const TuyaAddPage(), found: const []));
    await settle(tester);
    expect(find.text('Looking for devices on your Wi-Fi…'), findsOneWidget);
    await tester.pump(const Duration(seconds: 16));
    expect(find.text('Nothing heard on your Wi-Fi yet'), findsOneWidget);
    expect(find.textContaining('client isolation'), findsOneWidget);
  });

  testWidgets('the search keeps its usual words once something is heard', (
    tester,
  ) async {
    phone(tester);
    await tester.pumpWidget(tuyaApp(const TuyaAddPage()));
    await settle(tester);
    await tester.pump(const Duration(seconds: 16));
    expect(find.text('Looking for devices on your Wi-Fi…'), findsOneWidget);
  });

  testWidgets('the key help shows the Device ID to look up', (tester) async {
    phone(tester);
    await tester.pumpWidget(tuyaApp(const TuyaPairPage(found: kettle)));
    await settle(tester);
    await tester.tap(find.text('Where do I find the local key?'));
    await settle(tester);
    expect(find.text('Finding the local key'), findsOneWidget);
    expect(find.text(kettle.deviceId), findsOneWidget);
    expect(find.textContaining('iot.tuya.com'), findsOneWidget);
    await tester.tap(find.text('Close'));
    await settle(tester);
    expect(find.text('Finding the local key'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Hebrew: the pages fit a phone and read right to left', (
    tester,
  ) async {
    phone(tester);
    await tester.pumpWidget(
      tuyaApp(const TuyaAddPage(), locale: ZtLanguages.hebrew),
    );
    await settle(tester);
    expect(find.text('מכשיר בכתובת 192.168.1.50'), findsOneWidget);
    // Right to left: the row's icon is to the right of its title.
    final icon = tester.getCenter(find.byIcon(Icons.power_outlined).first);
    final title = tester.getCenter(find.text('מכשיר בכתובת 192.168.1.50'));
    expect(icon.dx, greaterThan(title.dx));
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('מכשיר בכתובת 192.168.1.50'));
    await settle(tester);
    expect(find.text('חיבור המכשיר'), findsOneWidget);
    expect(find.text('שקע חכם'), findsOneWidget);
    await tester.tap(find.text('איפה מוצאים את המפתח המקומי?'));
    await settle(tester);
    expect(find.text('איך מוצאים את המפתח המקומי'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a plug shows what it draws while it is on', (tester) async {
    phone(tester);
    final adapter = FakeAdapter()
      ..set(
        'd1',
        const DeviceState(
          values: {Capability.onOff: true, Capability.power: 12.34},
        ),
      );
    await tester.pumpWidget(
      app(
        const HomePage(),
        homes: const [flat],
        rooms: const [living],
        devices: [plug()],
        adapters: [adapter],
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('On · 12.3 W'), findsOneWidget);

    await tester.longPress(find.text('Heater plug'));
    await tester.pumpAndSettle();
    expect(find.text('Power now'), findsOneWidget);
    expect(find.text('12.3 W'), findsOneWidget);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();

    adapter.set(
      'd1',
      const DeviceState(values: {Capability.onOff: false, Capability.power: 0}),
    );
    await tester.pumpAndSettle();
    expect(find.text('Off'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
