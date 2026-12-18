import 'dart:async';
import 'dart:io';

import 'tuya_codec.dart';
import 'tuya_link.dart';
import 'tuya_share.dart';

/// What [TuyaFinder.find] learned.
class TuyaFindResult {
  const TuyaFindResult({
    required this.found,
    required this.vpn,
    required this.searched,
  });

  /// The devices found, by device id, with the address and the version
  /// they answered on.
  final Map<String, TuyaAnnouncement> found;

  /// A VPN is on in this phone; it can keep the app from the home network.
  final bool vpn;

  /// The phone had a home network to look on.
  final bool searched;
}

/// The phone's IPv4 interfaces: name and addresses. Tests give their own.
typedef TuyaInterfaces =
    Future<List<({String name, List<String> addresses})>> Function();

Future<List<({String name, List<String> addresses})>> _listInterfaces() async {
  final list = await NetworkInterface.list(type: InternetAddressType.IPv4);
  return [
    for (final i in list)
      (name: i.name, addresses: [for (final a in i.addresses) a.address]),
  ];
}

/// Finds the addresses of devices whose key "Link Smart Life" read, when
/// they don't announce themselves (a router that drops broadcasts, or
/// another app holding the ports). Knocks on the Tuya port of every address
/// of the phone's home network, then asks each one that answers whether
/// one of the keys opens it: a device only answers to its own key, so a
/// match names the device. Nothing leaves the home network.
class TuyaFinder {
  TuyaFinder({
    TuyaConnector? connector,
    TuyaInterfaces? interfaces,
    this.port = TuyaLink.port,
    this.knockTimeout = const Duration(milliseconds: 800),
    this.checkTimeout = const Duration(seconds: 2),
    this.parallel = 48,
  }) : _custom = connector,
       _interfaces = interfaces ?? _interfacesOrNone;

  static Future<List<({String name, List<String> addresses})>>
  _interfacesOrNone() async {
    try {
      return await _listInterfaces();
    } on Object {
      return const [];
    }
  }

  Future<Socket> _connect(String host, int port) =>
      Socket.connect(host, port, timeout: checkTimeout);

  /// Connects within [limit]. An attempt given up on still runs, and may
  /// connect later: that socket is closed at once, so it holds none of the
  /// few connections a Tuya device takes.
  Future<Socket> _connectWithin(String host, int port, Duration limit) async {
    final attempt = _connector(host, port);
    try {
      return await attempt.timeout(limit);
    } on TimeoutException {
      unawaited(attempt.then((s) => s.destroy(), onError: (_) {}));
      rethrow;
    }
  }

  final TuyaConnector? _custom;
  TuyaConnector get _connector => _custom ?? _connect;
  final TuyaInterfaces _interfaces;
  final int port;
  final Duration knockTimeout;
  final Duration checkTimeout;

  /// Addresses knocked on at once.
  final int parallel;

  /// Interface names a VPN uses on Android and Linux.
  static final _vpnName = RegExp(r'^(tun|tap|ppp|wg|ipsec|utun)');

  /// Interfaces that aren't the home network: mobile data, and containers.
  static final _notHome = RegExp(
    r'^(rmnet|ccmni|pdp|clat|v4-|dummy|docker|veth|br-|lo)',
  );

  /// Looks for [devices] on the home network. [skip] holds addresses not
  /// to knock on, like those of devices already added: a Tuya device takes
  /// few connections at once, and the app may hold one.
  Future<TuyaFindResult> find(
    List<TuyaSharedDevice> devices, {
    Set<String> skip = const {},
  }) async {
    final interfaces = await _interfaces();
    final vpn = interfaces.any((i) => _vpnName.hasMatch(i.name));
    final subnets = <String>{
      for (final i in interfaces)
        if (!_vpnName.hasMatch(i.name) && !_notHome.hasMatch(i.name))
          for (final a in i.addresses)
            if (_isHome(a)) a.substring(0, a.lastIndexOf('.')),
    };
    final own = {for (final i in interfaces) ...i.addresses};
    final wanted = [
      for (final d in devices)
        if (!d.sub && tuyaParseLocalKey(d.localKey) != null) d,
    ];
    if (subnets.isEmpty || wanted.isEmpty) {
      return TuyaFindResult(
        found: const {},
        vpn: vpn,
        searched: subnets.isNotEmpty,
      );
    }

    final hosts = [
      for (final s in subnets)
        for (var i = 1; i < 255; i++)
          if (!own.contains('$s.$i') && !skip.contains('$s.$i')) '$s.$i',
    ];
    final open = <String>[];
    var next = 0;
    Future<void> knocker() async {
      while (next < hosts.length) {
        final host = hosts[next++];
        if (await _knock(host)) open.add(host);
      }
    }

    await Future.wait([for (var i = 0; i < parallel; i++) knocker()]);

    final found = <String, TuyaAnnouncement>{};
    await Future.wait([
      for (final host in open) _identify(host, wanted, found),
    ]);
    return TuyaFindResult(found: found, vpn: vpn, searched: true);
  }

  Future<bool> _knock(String host) async {
    try {
      final socket = await _connectWithin(host, port, knockTimeout);
      socket.destroy();
      return true;
    } on Object {
      return false;
    }
  }

  /// Tries the keys not yet matched on [host], one connection at a time.
  Future<void> _identify(
    String host,
    List<TuyaSharedDevice> wanted,
    Map<String, TuyaAnnouncement> found,
  ) async {
    for (final device in wanted) {
      if (found.containsKey(device.deviceId)) continue;
      final key = tuyaParseLocalKey(device.localKey)!;
      for (final version in const [
        TuyaVersion.v35,
        TuyaVersion.v34,
        TuyaVersion.v33,
      ]) {
        // Found meanwhile at another address.
        if (found.containsKey(device.deviceId)) break;
        TuyaLink? link;
        try {
          link = await TuyaLink.open(
            host: host,
            deviceId: device.deviceId,
            localKey: key,
            version: version,
            port: port,
            timeout: checkTimeout,
            connector: (host, port) => _connectWithin(host, port, checkTimeout),
          );
          // 3.3 agrees on nothing first: only an answer it can read shows
          // that the key is the device's.
          await link.query();
          found[device.deviceId] = TuyaAnnouncement(
            deviceId: device.deviceId,
            ip: host,
            versionText: version.text,
          );
          return;
        } on Object {
          // Another device, or another version: try the next.
        } finally {
          await link?.close();
        }
      }
    }
  }

  /// A private home network address (10/8, 172.16/12, 192.168/16).
  static bool _isHome(String address) {
    final parts = address.split('.').map(int.tryParse).toList();
    if (parts.length != 4 || parts.contains(null)) return false;
    final a = parts[0]!, b = parts[1]!;
    return a == 10 || (a == 172 && b >= 16 && b < 32) || (a == 192 && b == 168);
  }
}
