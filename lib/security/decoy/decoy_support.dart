import 'package:flutter/foundation.dart';

/// Whether Disguise mode (the Notes decoy) exists in this build.
///
/// Android only. The iOS build ships without it (App Store Review
/// Guideline 5.6): no menu entry, no Notes front screen, no secret unlock
/// and no alternate app icon. See `docs/DISGUISE.md`.
///
/// This is the one switch for that. The home menu, [DecoyGate]'s place in
/// the widget tree, the persisted config (`loadDecoyConfig`,
/// `DecoyNotifier`) and the emergency wipe all consult it, so a config
/// left behind by an older iOS build is never read and can never be
/// turned on again.
///
/// In release builds this is a compile-time constant per target (the
/// pragma below, same as on `defaultTargetPlatform` itself), so on iOS
/// everything behind the switch is unreachable code that never reaches the
/// AOT compiler: the iOS binary carries no Notes screen, no passcode sheet
/// and no disguise settings. Debug builds and tests keep it a normal getter
/// so `debugDefaultTargetPlatformOverride` works.
@pragma('vm:platform-const-if', !kDebugMode)
bool get disguiseSupported => defaultTargetPlatform != TargetPlatform.iOS;
