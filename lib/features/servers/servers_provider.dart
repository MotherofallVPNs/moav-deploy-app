import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/moav_controller.dart';
import '../../core/moav_controller_factory.dart';
import '../../core/server_profile.dart';
import '../../security/secure_cred_store.dart';

final secureCredStoreProvider = Provider<SecureCredStore>(
  (_) => SecureCredStore(),
);

final moavControllerFactoryProvider = Provider<MoavControllerFactory>((ref) {
  final store = ref.watch(secureCredStoreProvider);
  return MoavControllerFactory(
    secretResolver: (profile) => store.readSecret(profile.id),
    demoInstalls: store,
  );
});

/// One long-lived [MoavController] per saved server, so an SSH session opened
/// for a ping can be reused by the deploy screen. Keyed by profile id; the
/// profile itself is read (not watched) so list updates don't drop sessions.
final moavControllerProvider = Provider.family<MoavController, String>((
  ref,
  serverId,
) {
  final profiles = ref.read(serversProvider).value ?? const <ServerProfile>[];
  final profile = profiles.firstWhere(
    (p) => p.id == serverId,
    orElse: () => throw StateError('Unknown server $serverId'),
  );
  return ref.read(moavControllerFactoryProvider).forServer(profile);
});

/// Whether [serverId] is the built-in demo server (nothing is persisted for
/// it beyond the profile entry and whether its emulated install finished).
bool isDemoServer(Ref ref, String serverId) =>
    ref
        .read(serversProvider)
        .value
        ?.any((p) => p.id == serverId && p.isDemo) ??
    false;

/// Label of a saved server for activity entries; the id when unknown.
String serverLabelOf(Ref ref, String serverId) =>
    ref
        .read(serversProvider)
        .value
        ?.where((p) => p.id == serverId)
        .firstOrNull
        ?.label ??
    serverId;

/// The saved servers. Loaded from the secure store on first read.
class ServersNotifier extends AsyncNotifier<List<ServerProfile>> {
  SecureCredStore get _store => ref.read(secureCredStoreProvider);

  @override
  Future<List<ServerProfile>> build() => _store.loadProfiles();

  /// Persists a new server and its secret. The secret is written first so a
  /// listed profile never lacks its credential.
  Future<void> add(ServerProfile profile, {required String secret}) async {
    final current = state.value ?? const <ServerProfile>[];
    await _store.writeSecret(profile.id, secret);
    final next = [...current, profile];
    await _store.saveProfiles(next);
    state = AsyncData(next);
  }

  /// Adds the built-in demo server to the list, without any secret. A no-op
  /// when it is already there. Returns the saved profile.
  Future<ServerProfile> addDemo() async {
    final current = state.value ?? const <ServerProfile>[];
    final existing = current.where((p) => p.isDemo).firstOrNull;
    if (existing != null) return existing;
    final next = [...current, ServerProfile.demo];
    await _store.saveProfiles(next);
    state = AsyncData(next);
    return ServerProfile.demo;
  }

  Future<void> remove(String id) async {
    final current = state.value ?? const <ServerProfile>[];
    final next = current.where((p) => p.id != id).toList(growable: false);
    await _store.saveProfiles(next);
    await _store.deleteSecret(id);
    await _store.deleteInstallHandle(id);
    await _store.deleteMgmtUrls(id);
    // Removing the demo is the one way back to a fresh, uninstalled demo.
    if (id == ServerProfile.demoId) await _store.forgetDemoInstall();
    ref.invalidate(moavControllerProvider(id));
    state = AsyncData(next);
  }

  /// Updates connection details without touching the saved credential.
  Future<void> updateProfile(ServerProfile profile) async {
    final current = state.value ?? const <ServerProfile>[];
    if (!current.any((p) => p.id == profile.id)) {
      throw StateError('Unknown server ${profile.id}');
    }
    final next = [
      for (final p in current)
        if (p.id == profile.id) profile else p,
    ];
    await _store.saveProfiles(next);
    ref.invalidate(moavControllerProvider(profile.id));
    state = AsyncData(next);
  }
}

final serversProvider =
    AsyncNotifierProvider<ServersNotifier, List<ServerProfile>>(
      ServersNotifier.new,
    );
