import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:zero_trust_core/zero_trust_core.dart';

import '../../data/home_store.dart';
import '../../model/device.dart';
import 'tuya_adapter.dart';
import 'tuya_codec.dart';
import 'tuya_discovery.dart';
import 'tuya_finder.dart';
import 'tuya_share.dart';

/// Android drops broadcast packets for apps that don't hold a multicast
/// lock; MainActivity takes and releases it.
const _network = MethodChannel('dev.sagron.zerotrusthome/network');

/// The one Tuya adapter of the app, with its connections and discovery.
final tuyaAdapterProvider = Provider<TuyaAdapter>((ref) {
  final adapter = TuyaAdapter(
    discovery: TuyaDiscovery(
      onStart: () => _network.invokeMethod<void>('acquireMulticastLock'),
      onStop: () => _network.invokeMethod<void>('releaseMulticastLock'),
    ),
    // The router gave the device another address: save it on every tile of
    // the device (a power strip has several), so the other phones of the
    // account find it too.
    onMoved: (device, ip) {
      final tuyaId = device.address['deviceId'];
      final all = ref.read(devicesProvider).value ?? const <HomeDevice>[];
      final parts = [
        for (final d in all)
          if (d.adapter == TuyaAdapter.adapterId &&
              d.address['deviceId'] == tuyaId &&
              d.address['ip'] != ip)
            d,
      ];
      final known = all.any((d) => d.address['deviceId'] == tuyaId);
      final repository = ref.read(homeRepositoryProvider);
      for (final d in known ? parts : [device]) {
        repository
            .saveDevice(d.copyWith(address: {...d.address, 'ip': ip}))
            .ignore();
      }
    },
  );
  ref.onDispose(adapter.dispose);
  return adapter;
});

/// Tuya devices heard on the network, by device id, while watched.
final tuyaFoundProvider =
    StreamProvider.autoDispose<Map<String, TuyaAnnouncement>>(
      (ref) => ref.watch(tuyaAdapterProvider).discovery.watch(),
    );

/// The one-time sign-in to Tuya's cloud that reads local keys.
final tuyaShareProvider = Provider<TuyaShare>((ref) => TuyaShare());

/// Keys read by "Link Smart Life", by device id. Kept in memory only, until
/// the app closes: a key is saved (encrypted, with its device) once the
/// device is added.
/// Whose keys these are: the signed-in account, or 'local' when Home is
/// used without an account. Tests set their own.
final tuyaAccountProvider = Provider<String>(
  (ref) => ref.watch(ztSignedInUserIdProvider) ?? 'local',
);

final tuyaKeysProvider =
    NotifierProvider<TuyaKeys, Map<String, TuyaSharedDevice>>(TuyaKeys.new);

class TuyaKeys extends Notifier<Map<String, TuyaSharedDevice>> {
  @override
  Map<String, TuyaSharedDevice> build() {
    // Another account signing in starts with no keys.
    ref.watch(tuyaAccountProvider);
    return const {};
  }

  /// The account the keys are read for: pass it to [take], so keys read
  /// for an account that signed out meanwhile are dropped.
  String get account => ref.read(tuyaAccountProvider);

  /// Takes the account's devices, and gives saved devices whose key
  /// changed (removed and set up again in Smart Life) the new one. Returns
  /// how many saved devices were updated.
  Future<int> take(
    List<TuyaSharedDevice> devices, {
    required String? account,
  }) async {
    if (account != this.account) return 0;
    state = {for (final d in devices) d.deviceId: d};
    final repository = ref.read(homeRepositoryProvider);
    var updated = 0;
    final all = ref.read(devicesProvider).value ?? const <HomeDevice>[];
    for (final saved in all) {
      if (saved.adapter != TuyaAdapter.adapterId) continue;
      final fresh = state[saved.address['deviceId']];
      if (fresh == null || tuyaParseLocalKey(fresh.localKey) == null) continue;
      if (saved.address['localKey'] == fresh.localKey) continue;
      await repository.saveDevice(
        saved.copyWith(address: {...saved.address, 'localKey': fresh.localKey}),
      );
      updated++;
    }
    return updated;
  }
}

/// Looks up the addresses of linked devices on the home network.
final tuyaFinderProvider = Provider<TuyaFinder>((ref) => TuyaFinder());

/// Where the search for linked devices' addresses stands.
class TuyaLocated {
  const TuyaLocated({
    this.found = const {},
    this.searching = false,
    this.vpn = false,
    this.tried = const {},
  });

  /// Devices found by their key, by device id.
  final Map<String, TuyaAnnouncement> found;
  final bool searching;

  /// A VPN was on during the last search.
  final bool vpn;

  /// Device ids looked for already.
  final Set<String> tried;
}

final tuyaLocatedProvider =
    NotifierProvider.autoDispose<TuyaLocator, TuyaLocated>(TuyaLocator.new);

class TuyaLocator extends Notifier<TuyaLocated> {
  @override
  TuyaLocated build() => const TuyaLocated();

  /// Looks for [devices] once; [again] looks also for those tried before.
  Future<void> search(
    List<TuyaSharedDevice> devices, {
    Set<String> skip = const {},
    bool again = false,
  }) async {
    if (state.searching) return;
    final wanted = [
      for (final d in devices)
        if (again || !state.tried.contains(d.deviceId)) d,
    ];
    if (wanted.isEmpty) return;
    state = TuyaLocated(
      found: state.found,
      searching: true,
      vpn: state.vpn,
      tried: {...state.tried, for (final d in wanted) d.deviceId},
    );
    TuyaFindResult? result;
    try {
      result = await ref.read(tuyaFinderProvider).find(wanted, skip: skip);
    } on Object {
      // Nothing found this time.
    }
    if (!ref.mounted) return;
    state = TuyaLocated(
      found: {...state.found, ...?result?.found},
      vpn: result?.vpn ?? state.vpn,
      tried: state.tried,
    );
  }
}
