import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moav_deploy/app.dart';
import 'package:moav_deploy/core/app_error.dart';
import 'package:moav_deploy/features/disguise/disguise_screen.dart';
import 'package:moav_deploy/features/notes/notes_app.dart';
import 'package:moav_deploy/features/notes/notes_store.dart';
import 'package:moav_deploy/features/servers/servers_home_screen.dart';
import 'package:moav_deploy/features/servers/servers_provider.dart';
import 'package:moav_deploy/security/app_lock.dart';
import 'package:moav_deploy/security/decoy/decoy_config.dart';
import 'package:moav_deploy/security/decoy/decoy_gate.dart';
import 'package:moav_deploy/security/decoy/decoy_identity.dart';
import 'package:moav_deploy/security/decoy/decoy_pin.dart';
import 'package:moav_deploy/security/decoy/decoy_provider.dart';
import 'package:moav_deploy/security/decoy/decoy_support.dart';
import 'package:moav_deploy/security/onboarding.dart';

import '../../support/fake_decoy_identity.dart';
import '../../support/fake_lock.dart';
import '../../support/memory_cred_store.dart';

/// App Store Review Guideline 5.6: the iOS build has no disguise mode.
/// Nothing reaches the Notes decoy on iOS, not even a config an older
/// build left in the Keychain, while Android keeps the whole feature.

const _fast = 1000;
const _pin = '2580';

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);
final _android = TargetPlatformVariant.only(TargetPlatform.android);

/// A disguise that was really turned on (by an older build, on iOS).
Future<DecoyConfig> _enabledConfig() async {
  final d = await DecoyPin.hash(_pin, iterations: _fast);
  return DecoyConfig(
    enabled: true,
    pinHash: d.hash,
    salt: d.salt,
    iterations: _fast,
  );
}

/// Counts reads so a test can prove the store was never consulted.
class _CountingStore extends MemoryCredStore {
  int decoyReads = 0;

  @override
  Future<Map<String, Object?>?> readDecoy() {
    decoyReads++;
    return super.readDecoy();
  }
}

Widget _app({
  required MemoryCredStore store,
  required FakeDecoyIdentity identity,
  DecoyConfig boot = DecoyConfig.off,
  GatedLock? lock,
}) =>
    ProviderScope(
      retry: noProviderRetry,
      overrides: [
        secureCredStoreProvider.overrideWithValue(store),
        onboardingStoreProvider.overrideWithValue(OnboardedStore()),
        if (lock != null) appLockServiceProvider.overrideWithValue(lock),
        decoyIdentityProvider.overrideWithValue(identity),
        decoyBootProvider.overrideWithValue(boot),
        decoyPinIterationsProvider.overrideWithValue(_fast),
        notesStoreProvider.overrideWithValue(MemoryNotesStore()),
      ],
      child: MoavDeployApp(lockEnabled: lock != null),
    );

ProviderContainer _container(
  MemoryCredStore store,
  FakeDecoyIdentity identity, {
  DecoyConfig boot = DecoyConfig.off,
}) {
  final c = ProviderContainer(overrides: [
    secureCredStoreProvider.overrideWithValue(store),
    decoyIdentityProvider.overrideWithValue(identity),
    decoyBootProvider.overrideWithValue(boot),
    decoyPinIterationsProvider.overrideWithValue(_fast),
  ]);
  addTearDown(c.dispose);
  return c;
}

void main() {
  test('the switch is off on iOS only', () {
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    for (final platform in TargetPlatform.values) {
      debugDefaultTargetPlatformOverride = platform;
      expect(disguiseSupported, platform != TargetPlatform.iOS,
          reason: '$platform');
    }
  });

  group('home menu', () {
    testWidgets('iOS: no Disguise entry, the rest of the menu is intact',
        (tester) async {
      await tester.pumpWidget(
          _app(store: MemoryCredStore(), identity: FakeDecoyIdentity()));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Menu'));
      await tester.pumpAndSettle();

      expect(find.text('Disguise mode'), findsNothing);
      expect(find.textContaining('Disguise'), findsNothing);
      expect(find.byIcon(Icons.visibility_off_outlined), findsNothing);
      for (final entry in [
        'SSH keys',
        'Documentation',
        'Support us',
        'About',
        'Emergency wipe',
      ]) {
        expect(find.text(entry), findsOneWidget, reason: entry);
      }
      expect(find.byType(DisguiseScreen), findsNothing);
    }, variant: _ios);

    testWidgets('Android: the Disguise entry opens the settings screen',
        (tester) async {
      await tester.pumpWidget(
          _app(store: MemoryCredStore(), identity: FakeDecoyIdentity()));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Menu'));
      await tester.pumpAndSettle();

      expect(find.text('Disguise mode'), findsOneWidget);
      await tester.tap(find.text('Disguise mode'));
      await tester.pumpAndSettle();
      expect(find.byType(DisguiseScreen), findsOneWidget);
    }, variant: _android);
  });

  group('launch with a disguise config already on the device', () {
    testWidgets('iOS: straight to MoaV Deploy, no gate, no Notes',
        (tester) async {
      final boot = await tester.runAsync(_enabledConfig);
      final store = MemoryCredStore()..decoy = boot!.toJson();
      final identity = FakeDecoyIdentity();
      final lock = GatedLock();
      await tester.pumpWidget(
          _app(store: store, identity: identity, boot: boot, lock: lock));
      await tester.pump();
      await tester.pump();

      expect(find.byType(DecoyGate), findsNothing);
      expect(find.byType(NotesApp), findsNothing);
      expect(find.byType(NotesTitle), findsNothing);
      expect(find.byType(PasscodeSheet), findsNothing);
      expect(find.byType(DecoyCover), findsNothing);
      expect(find.text('Notes'), findsNothing);
      // The normal flow: the MoaV lock screen, prompting as MoaV Deploy.
      expect(find.byType(AppLockGate), findsOneWidget);
      expect(find.byType(PrivacyShield), findsOneWidget);
      expect(tester.widget<MaterialApp>(find.byType(MaterialApp)).title,
          'MoaV Deploy');
      expect(lock.reasons, [false]);
      // The launcher identity is never touched.
      expect(identity.applied, isEmpty);

      lock.gates.single.complete(true);
      await tester.pumpAndSettle();
      expect(find.byType(ServersHomeScreen), findsOneWidget);
      expect(find.byType(NotesApp), findsNothing);

      // Backgrounding and coming back never lands on a decoy either.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(find.byType(NotesApp), findsNothing);
      expect(find.byType(DecoyCover), findsNothing);
      expect(find.byType(PrivacyShield), findsOneWidget);
      expect(lock.reasons, [false, false]);
      lock.gates.last.complete(true);
      await tester.pumpAndSettle();
    }, variant: _ios);

    testWidgets('Android: the same config still boots into Notes',
        (tester) async {
      final boot = await tester.runAsync(_enabledConfig);
      final store = MemoryCredStore()..decoy = boot!.toJson();
      final identity = FakeDecoyIdentity();
      final lock = GatedLock();
      await tester.pumpWidget(
          _app(store: store, identity: identity, boot: boot, lock: lock));
      await tester.pumpAndSettle();

      expect(find.byType(DecoyGate), findsOneWidget);
      expect(find.byType(NotesApp), findsOneWidget);
      expect(find.byType(AppLockGate), findsNothing);
      expect(tester.widget<MaterialApp>(find.byType(MaterialApp)).title,
          'Notes');
      expect(identity.applied, [true]);
      expect(lock.gates, isEmpty);
    }, variant: _android);
  });

  group('provider on iOS', () {
    setUp(() => debugDefaultTargetPlatformOverride = TargetPlatform.iOS);
    tearDown(() => debugDefaultTargetPlatformOverride = null);

    test('a persisted config is not even read', () async {
      final store = _CountingStore()
        ..decoy = (await _enabledConfig()).toJson();
      expect(await loadDecoyConfig(store), DecoyConfig.off);
      expect(store.decoyReads, 0);
    });

    test('state is off whatever the app was booted with', () async {
      final boot = await _enabledConfig();
      final identity = FakeDecoyIdentity();
      final c = _container(MemoryCredStore(), identity, boot: boot);
      expect(c.read(decoyProvider), DecoyConfig.off);
      expect(c.read(decoyRevealedProvider), isFalse);
      // No passcode check can succeed, nothing is re-applied.
      expect(await c.read(decoyProvider.notifier).verifyPin(_pin),
          PinCheck.wrong);
      await c.read(decoyProvider.notifier).reconcileIdentity();
      expect(identity.applied, isEmpty);
      expect(c.read(decoyRevealedProvider), isFalse);
    });

    test('enable is refused and writes nothing', () async {
      final store = MemoryCredStore();
      final identity = FakeDecoyIdentity();
      final c = _container(store, identity);
      await expectLater(
        c.read(decoyProvider.notifier).enable(
              pin: _pin,
              gesture: DecoyGesture.longPressTitle,
            ),
        throwsUnsupportedError,
      );
      expect(c.read(decoyProvider), DecoyConfig.off);
      expect(store.decoy, isNull);
      expect(identity.applied, isEmpty);
    });

    test('the platform identity is the no-op one', () async {
      final id = DecoyIdentity.forPlatform();
      expect(id, isA<UnsupportedDecoyIdentity>());
      final caps = await id.capabilities();
      expect(caps.switchIcon, isFalse);
      expect(caps.renameLauncher, isFalse);
      expect(await id.isNotes(), isFalse);
      await id.apply(notes: true);
      expect(await id.isNotes(), isFalse);
    });
  });

  test('Android: the provider still boots, enables and persists', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final boot = await _enabledConfig();
    final counting = _CountingStore()..decoy = boot.toJson();
    expect((await loadDecoyConfig(counting)).enabled, isTrue);
    expect(counting.decoyReads, 1);
    expect(_container(MemoryCredStore(), FakeDecoyIdentity(), boot: boot)
        .read(decoyProvider)
        .enabled, isTrue);

    final store = MemoryCredStore();
    final identity = FakeDecoyIdentity();
    final c = _container(store, identity);
    await c.read(decoyProvider.notifier).enable(
          pin: _pin,
          gesture: DecoyGesture.longPressTitle,
        );
    expect(c.read(decoyProvider).enabled, isTrue);
    expect(store.decoy?['enabled'], true);
    expect(identity.applied, [true]);
    expect(DecoyIdentity.forPlatform(), isA<MethodChannelDecoyIdentity>());
  });
}
