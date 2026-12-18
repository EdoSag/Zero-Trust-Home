import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:zerotrust_home/adapters/tuya/tuya_codec.dart';
import 'package:zerotrust_home/adapters/tuya/tuya_finder.dart';
import 'package:zerotrust_home/adapters/tuya/tuya_share.dart';

import '../support/fake_tuya_device.dart';

/// A home network of fake plugs: each address of 192.168.1.x that holds
/// a plug is routed to it, every other one refuses.
TuyaFinder finderFor(
  Map<String, FakeTuyaDevice> plugs, {
  List<({String name, List<String> addresses})>? interfaces,
  List<String>? knocked,
}) => TuyaFinder(
  interfaces: () async =>
      interfaces ??
      [
        (name: 'wlan0', addresses: ['192.168.1.20']),
        (name: 'rmnet0', addresses: ['10.64.3.9']),
      ],
  connector: (host, port) {
    knocked?.add(host);
    final plug = plugs[host];
    if (plug == null) {
      return Future.error(const SocketException('Connection refused'));
    }
    return Socket.connect(plug.host, plug.port);
  },
  knockTimeout: const Duration(milliseconds: 300),
  checkTimeout: const Duration(milliseconds: 300),
);

TuyaSharedDevice linked(FakeTuyaDevice plug, String name) => TuyaSharedDevice(
  deviceId: plug.deviceId,
  name: name,
  localKey: String.fromCharCodes(plug.localKey),
);

void main() {
  test('finds each linked device by its key, on its version', () async {
    final strip = await FakeTuyaDevice.start(
      version: TuyaVersion.v33,
      deviceId: 'strip0000000000000001',
      localKey: 'stripkeystripkey',
    );
    final plug = await FakeTuyaDevice.start(
      version: TuyaVersion.v35,
      deviceId: 'plug00000000000000002',
      localKey: 'plugkeyplugkey12',
    );
    final other = await FakeTuyaDevice.start(
      version: TuyaVersion.v34,
      deviceId: 'other000000000000003',
      localKey: 'otherkeyotherkey',
    );
    addTearDown(() async {
      await strip.stop();
      await plug.stop();
      await other.stop();
    });

    final result = await finderFor({
      '192.168.1.9': strip,
      '192.168.1.31': plug,
      // Someone else's plug: none of the keys opens it.
      '192.168.1.40': other,
    }).find([linked(strip, 'Strip'), linked(plug, 'Plug')]);

    expect(result.searched, isTrue);
    expect(result.vpn, isFalse);
    expect(result.found.keys, unorderedEquals([strip.deviceId, plug.deviceId]));
    expect(result.found[strip.deviceId]!.ip, '192.168.1.9');
    expect(result.found[strip.deviceId]!.version, TuyaVersion.v33);
    expect(result.found[plug.deviceId]!.ip, '192.168.1.31');
    expect(result.found[plug.deviceId]!.version, TuyaVersion.v35);
  });

  test('knocks only on the Wi-Fi network, skipping known addresses', () async {
    final knocked = <String>[];
    final result = await finderFor(const {}, knocked: knocked).find(
      [
        const TuyaSharedDevice(
          deviceId: 'abc',
          name: 'Plug',
          localKey: '0123456789abcdef',
        ),
      ],
      skip: {'192.168.1.5'},
    );

    expect(result.found, isEmpty);
    expect(knocked, hasLength(252));
    expect(knocked.every((h) => h.startsWith('192.168.1.')), isTrue);
    expect(knocked, isNot(contains('192.168.1.20')));
    expect(knocked, isNot(contains('192.168.1.5')));
  });

  test('says when a VPN is on, and when there is no home network', () async {
    final vpn =
        await finderFor(
          const {},
          interfaces: [
            (name: 'tun0', addresses: ['10.8.0.2']),
          ],
        ).find([
          const TuyaSharedDevice(
            deviceId: 'abc',
            name: 'Plug',
            localKey: '0123456789abcdef',
          ),
        ]);
    expect(vpn.vpn, isTrue);
    expect(vpn.searched, isFalse);
  });

  test('leaves devices behind a hub and bad keys out', () async {
    final knocked = <String>[];
    final result = await finderFor(const {}, knocked: knocked).find([
      const TuyaSharedDevice(
        deviceId: 'a',
        name: 'Sensor',
        localKey: '0123456789abcdef',
        sub: true,
      ),
      const TuyaSharedDevice(deviceId: 'b', name: 'Odd', localKey: 'short'),
    ]);
    expect(result.found, isEmpty);
    expect(knocked, isEmpty);
  });

  test('a connection that comes too late is closed, not kept', () async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    final accepted = <Socket>[];
    final closed = <Future<void>>[];
    server.listen((s) {
      accepted.add(s);
      closed.add(s.drain<void>().catchError((_) {}));
    });

    final result =
        await TuyaFinder(
          interfaces: () async => [
            (name: 'wlan0', addresses: ['192.168.1.20']),
          ],
          // The plug at .9 answers, but only after the knock gave up on it.
          connector: (host, port) async {
            if (host != '192.168.1.9') {
              throw const SocketException('Connection refused');
            }
            await Future<void>.delayed(const Duration(milliseconds: 200));
            return Socket.connect(server.address, server.port);
          },
          knockTimeout: const Duration(milliseconds: 50),
          checkTimeout: const Duration(milliseconds: 50),
        ).find([
          const TuyaSharedDevice(
            deviceId: 'abc',
            name: 'Plug',
            localKey: '0123456789abcdef',
          ),
        ]);

    expect(result.found, isEmpty);
    await Future<void>.delayed(const Duration(milliseconds: 400));
    expect(accepted, hasLength(1));
    // The app hung up: the plug's connection is free again.
    await Future.wait(closed).timeout(const Duration(seconds: 1));
  });
}
