import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../adapters/tuya/tuya_adapter.dart';
import '../adapters/tuya/tuya_codec.dart';
import '../adapters/tuya/tuya_link.dart';
import '../adapters/tuya/tuya_providers.dart';
import '../adapters/tuya/tuya_share.dart';
import '../data/home_store.dart';
import '../model/device.dart';
import '../l10n/l10n.dart';
import 'common.dart';
import 'tuya_link_page.dart';

/// Adding a Tuya / Smart Life device: the ones heard on the Wi-Fi are
/// listed; picking one (or entering an address by hand) opens
/// [TuyaPairPage].
class TuyaAddPage extends ConsumerWidget {
  const TuyaAddPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final located = ref.watch(tuyaLocatedProvider);
    // Heard on the Wi-Fi, or found by its key: what a device announces
    // itself wins.
    final found = {
      ...located.found,
      ...?ref.watch(tuyaFoundProvider).value,
    }.values.toList()..sort((a, b) => a.ip.compareTo(b.ip));
    final saved = [
      for (final d in ref.watch(devicesProvider).value ?? const <HomeDevice>[])
        if (d.adapter == TuyaAdapter.adapterId) d,
    ];
    final added = {for (final d in saved) d.address['deviceId']};

    final keys = ref.watch(tuyaKeysProvider);
    final heard = {for (final d in found) d.deviceId};
    // Linked devices the phone hasn't heard: still listed, so the key and
    // the ID are ready and only the address is left to type. Devices behind
    // a hub aren't on the Wi-Fi themselves.
    final notHeard =
        keys.values
            .where(
              (d) =>
                  !d.sub &&
                  !heard.contains(d.deviceId) &&
                  !added.contains(d.deviceId),
            )
            .toList()
          ..sort((a, b) => a.name.compareTo(b.name));

    // Linked devices the Wi-Fi scan doesn't hear are looked up by their
    // key, so nobody has to find their addresses in the router.
    void locate({bool again = false}) => ref
        .read(tuyaLocatedProvider.notifier)
        .search(
          notHeard,
          skip: {for (final d in saved) ?d.address['ip']},
          again: again,
        );
    if (notHeard.any((d) => !located.tried.contains(d.deviceId)) &&
        !located.searching) {
      Future.microtask(locate);
    }

    void open(TuyaAnnouncement? device, {TuyaSharedDevice? linked}) {
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => TuyaPairPage(
            found: device,
            linked: linked ?? keys[device?.deviceId],
          ),
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(title: Text(l.connTuya)),
      body: ListView(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: Text(l.tuyaIntro),
          ),
          ListTile(
            leading: const Icon(Icons.link),
            title: Text('${l.tuyaLinkTitle} · ${l.tuyaLinkTitleTag}'),
            subtitle: Text(
              keys.isEmpty ? l.tuyaLinkBody : l.tuyaLinkLinked(keys.length),
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const TuyaLinkPage()),
            ),
          ),
          const Divider(),
          for (final device in found)
            _FoundRow(
              device: device,
              linked: keys[device.deviceId],
              added: added.contains(device.deviceId),
              onTap: () => open(device),
            ),
          for (final device in notHeard)
            ListTile(
              leading: const Icon(Icons.power_outlined),
              title: Text(
                device.name.isEmpty ? l.tuyaDefaultName : device.name,
              ),
              subtitle: Text(
                located.searching ? l.tuyaLocating : l.tuyaNotHeard,
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => open(null, linked: device),
            ),
          if (notHeard.isNotEmpty && !located.searching)
            ListTile(
              leading: Icon(
                located.vpn ? Icons.vpn_key_outlined : Icons.refresh,
              ),
              title: Text(l.tuyaLocateAgain),
              subtitle: located.vpn ? Text(l.tuyaVpnHint) : null,
              onTap: () => locate(again: true),
            ),
          _SearchingRow(heardAny: found.isNotEmpty),
          const Divider(),
          ListTile(
            leading: const Icon(Icons.edit_outlined),
            title: Text(l.tuyaManual),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => open(null),
          ),
        ],
      ),
    );
  }
}

/// "Looking for devices", and after a while with nothing heard, what may
/// be in the way and that the address can be entered by hand.
class _SearchingRow extends StatefulWidget {
  const _SearchingRow({required this.heardAny});
  final bool heardAny;

  /// How long before the hint says that nothing was heard.
  static const patience = Duration(seconds: 15);

  @override
  State<_SearchingRow> createState() => _SearchingRowState();
}

class _SearchingRowState extends State<_SearchingRow> {
  Timer? _timer;
  var _waited = false;

  @override
  void initState() {
    super.initState();
    _timer = Timer(_SearchingRow.patience, () {
      if (mounted) setState(() => _waited = true);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final quiet = _waited && !widget.heardAny;
    return ListTile(
      leading: const SizedBox.square(
        dimension: 24,
        child: Padding(
          padding: EdgeInsets.all(2),
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
      ),
      title: Text(quiet ? l.tuyaNothingHeard : l.tuyaSearching),
      subtitle: Text(
        quiet ? l.tuyaNothingHeardHint : l.tuyaSearchHint,
        style: Theme.of(context).textTheme.bodySmall,
      ),
    );
  }
}

class _FoundRow extends StatelessWidget {
  const _FoundRow({
    required this.device,
    required this.added,
    required this.onTap,
    this.linked,
  });
  final TuyaAnnouncement device;

  /// What "Link Smart Life" knows about this device: its name and key.
  final TuyaSharedDevice? linked;
  final bool added;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final supported = device.version != null;
    final id = device.deviceId;
    final tail = id.length > 4 ? id.substring(id.length - 4) : id;
    final String details;
    if (added) {
      details = l.tuyaAlreadyAdded;
    } else if (!supported) {
      details = l.tuyaTooOld(device.versionText);
    } else if (linked != null) {
      details = l.tuyaFoundLinked(device.ip);
    } else {
      details = l.tuyaFoundDetails(tail, device.versionText);
    }
    final name = linked?.name ?? '';
    return ListTile(
      enabled: supported && !added,
      leading: const Icon(Icons.power_outlined),
      title: Text(name.isEmpty ? l.tuyaFound(device.ip) : name),
      subtitle: Text(details),
      trailing: supported && !added ? const Icon(Icons.chevron_right) : null,
      onTap: onTap,
    );
  }
}

/// Name, room and local key of one device, then "Connect": the device is
/// reached with the key, asked what it can do, and saved.
class TuyaPairPage extends ConsumerStatefulWidget {
  const TuyaPairPage({super.key, this.found, this.linked});

  /// The device picked from the list. Null to enter everything by hand.
  final TuyaAnnouncement? found;

  /// The device's name and key from "Link Smart Life", when it gave them.
  final TuyaSharedDevice? linked;

  @override
  ConsumerState<TuyaPairPage> createState() => _TuyaPairPageState();
}

class _TuyaPairPageState extends ConsumerState<TuyaPairPage> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _ip = TextEditingController();
  final _deviceId = TextEditingController();
  final _key = TextEditingController();

  /// Null: try 3.5, 3.4 and 3.3 in turn.
  TuyaVersion? _version;
  String? _roomId;
  var _showKey = false;
  var _busy = false;
  String? _error;
  var _named = false;

  @override
  void initState() {
    super.initState();
    final found = widget.found;
    if (found != null) {
      _ip.text = found.ip;
      _deviceId.text = found.deviceId;
      _version = found.version;
    }
    final linked = widget.linked;
    if (linked != null) {
      if (_deviceId.text.isEmpty) _deviceId.text = linked.deviceId;
      _key.text = linked.localKey;
      if (linked.name.isNotEmpty) {
        _name.text = linked.name;
        _named = true;
      }
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_named) {
      _named = true;
      _name.text = context.l10n.tuyaDefaultName;
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _ip.dispose();
    _deviceId.dispose();
    _key.dispose();
    super.dispose();
  }

  Future<void> _connect() async {
    final l = context.l10n;
    final home = ref.read(currentHomeProvider);
    if (_busy || home == null || !_form.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    final ip = _ip.text.trim();
    final name = _name.text.trim();
    try {
      final adapter = ref.read(tuyaAdapterProvider);
      final versions = switch (_version) {
        final v? => [v],
        null => const [TuyaVersion.v35, TuyaVersion.v34, TuyaVersion.v33],
      };
      List<HomeDevice>? devices;
      TuyaException? failure;
      for (final version in versions) {
        try {
          devices = await adapter.pair(
            homeId: home.id,
            roomId: _roomId,
            name: name,
            deviceId: _deviceId.text.trim(),
            ip: ip,
            version: version,
            localKey: _key.text,
            newId: HomeRepository.newId,
            partName: (name, part, number) => switch (part) {
              TuyaPart.whole => name,
              TuyaPart.outlet => l.tuyaOutletName(name, number),
              TuyaPart.usb => l.tuyaUsbName(name),
            },
          );
          break;
        } on TuyaException catch (e) {
          // A device on another version can look like a wrong key or like
          // silence; a refused key says the most, so it's the one reported.
          if (failure?.failure != TuyaFailure.keyRejected) failure = e;
        }
      }
      if (devices == null) throw failure!;
      final repository = ref.read(homeRepositoryProvider);
      for (final device in devices) {
        await repository.saveDevice(device);
      }
      if (!mounted) return;
      showSnack(
        context,
        devices.length > 1
            ? l.tuyaStripAdded(name, devices.length)
            : l.deviceAdded(name),
      );
      // Back to where "Add a device" was opened from: past this page, the
      // list of found devices and the list of ways to connect.
      var pages = 0;
      Navigator.of(context).popUntil((route) => pages++ >= 3 || route.isFirst);
    } on TuyaException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = switch (e.failure) {
          TuyaFailure.unreachable => l.tuyaErrUnreachable(ip),
          TuyaFailure.keyRejected => l.tuyaErrKey,
        };
      });
    } on Object {
      if (!mounted) return;
      setState(() => _error = l.tuyaErrUnreachable(ip));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final manual = widget.found == null;
    final rooms = ref.watch(currentRoomsProvider);
    String? required(String? v) =>
        (v ?? '').trim().isEmpty ? l.fieldRequired : null;

    return Scaffold(
      appBar: AppBar(title: Text(l.tuyaPairTitle)),
      body: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            TextFormField(
              controller: _name,
              decoration: InputDecoration(labelText: l.name),
              textCapitalization: TextCapitalization.sentences,
              validator: required,
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String?>(
              initialValue: _roomId,
              decoration: InputDecoration(labelText: l.deviceRoom),
              items: [
                DropdownMenuItem(value: null, child: Text(l.noRoom)),
                for (final r in rooms)
                  DropdownMenuItem(value: r.id, child: Text(r.name)),
              ],
              onChanged: (id) => _roomId = id,
            ),
            const SizedBox(height: 12),
            if (manual) ...[
              TextFormField(
                controller: _ip,
                decoration: InputDecoration(
                  labelText: l.tuyaIp,
                  hintText: '192.168.1.50',
                ),
                keyboardType: TextInputType.url,
                autocorrect: false,
                validator: required,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _deviceId,
                decoration: InputDecoration(labelText: l.tuyaDeviceId),
                autocorrect: false,
                enableSuggestions: false,
                validator: required,
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<TuyaVersion?>(
                initialValue: _version,
                decoration: InputDecoration(labelText: l.tuyaVersion),
                items: [
                  DropdownMenuItem(value: null, child: Text(l.tuyaVersionAuto)),
                  for (final v in TuyaVersion.values)
                    DropdownMenuItem(value: v, child: Text(v.text)),
                ],
                onChanged: (v) => _version = v,
              ),
              const SizedBox(height: 12),
            ],
            TextFormField(
              controller: _key,
              decoration: InputDecoration(
                labelText: l.tuyaLocalKey,
                suffixIcon: IconButton(
                  tooltip: _showKey ? l.hideKey : l.showKey,
                  icon: Icon(
                    _showKey
                        ? Icons.visibility_off_outlined
                        : Icons.visibility_outlined,
                  ),
                  onPressed: () => setState(() => _showKey = !_showKey),
                ),
              ),
              obscureText: !_showKey,
              autocorrect: false,
              enableSuggestions: false,
              validator: (v) =>
                  tuyaParseLocalKey(v ?? '') == null ? l.tuyaKeyLength : null,
              onFieldSubmitted: (_) => _connect(),
            ),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton(
                onPressed: () =>
                    showTuyaKeyHelp(context, deviceId: _deviceId.text.trim()),
                child: Text(l.tuyaLocalKeyHelp),
              ),
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(_error!, style: TextStyle(color: scheme.error)),
              ),
            FilledButton(
              onPressed: _busy ? null : _connect,
              child: _busy
                  ? const SizedBox.square(
                      dimension: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Text(l.tuyaConnect),
            ),
          ],
        ),
      ),
    );
  }
}

/// How to get a device's local key, with its Device ID ready to copy.
Future<void> showTuyaKeyHelp(BuildContext context, {required String deviceId}) {
  final l = context.l10n;
  return showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(l.tuyaKeyHelpTitle),
      content: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(l.tuyaKeyHelpBody),
            if (deviceId.isNotEmpty) ...[
              const SizedBox(height: 16),
              Text(l.tuyaDeviceId, style: Theme.of(ctx).textTheme.labelMedium),
              Row(
                children: [
                  Expanded(
                    child: SelectableText(
                      deviceId,
                      textDirection: TextDirection.ltr,
                    ),
                  ),
                  IconButton(
                    tooltip: l.copy,
                    icon: const Icon(Icons.copy_outlined),
                    onPressed: () async {
                      await Clipboard.setData(ClipboardData(text: deviceId));
                      if (ctx.mounted) showSnack(ctx, l.copied);
                    },
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: Text(l.close)),
      ],
    ),
  );
}
