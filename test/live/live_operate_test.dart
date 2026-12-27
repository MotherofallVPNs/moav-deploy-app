@Tags(['live'])
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:moav_deploy/core/moav_controller.dart';
import 'package:moav_deploy/core/ssh_moav_controller.dart';
import 'package:moav_deploy/security/app_log.dart';

import '../support/live_env.dart';

/// Live checks against a real MoaV box. Read-only: services are never
/// started/stopped/restarted and users are never added or regenerated here.
///
///   MOAV_TEST_SSH_KEY=~/.ssh/key MOAV_TEST_HOST=h MOAV_TEST_USER=root \
///     flutter test test/live/live_operate_test.dart
void main() {
  final live = LiveEnv.fromEnvironment();
  final enabled = live != null;
  final skip = live == null ? LiveEnv.skipReason : null;

  late final SshMoavController controller;

  setUpAll(() {
    if (live == null) return;
    controller = live.controller();
  });

  tearDownAll(() {
    if (enabled) controller.dispose();
  });

  test('doctor reports per-check health', () async {
    final r = await controller.doctor();
    // ignore: avoid_print
    print(r.checks.map((c) => '${c.name}=${c.result.name}').join(' '));
    expect(r.checks.length, greaterThanOrEqualTo(8));
    final names = r.checks.map((c) => c.name).toSet();
    expect(names, containsAll(['docker', 'services', 'ports', 'config']));
    for (final c in r.checks) {
      expect(c.detail, isNotEmpty, reason: c.name);
    }
    expect(r.checks.firstWhere((c) => c.name == 'docker').result, CheckResult.pass);
  }, skip: skip, timeout: const Timeout(Duration(minutes: 4)));

  test('status parses the service table and dashboard URLs', () async {
    final s = await controller.status();
    // ignore: avoid_print
    print('v${s.version} running=${s.runningCount}/${s.services.length} '
        'grafana=${s.grafanaUrl} admin=${s.adminUrl}');
    expect(s.version, matches(RegExp(r'^\d+\.\d+')));
    expect(s.services.length, greaterThan(5));
    expect(s.runningCount, greaterThan(0));
    expect(s.services.map((x) => x.name), contains('sing-box'));
    expect(s.grafanaUrl, isNotNull);
    expect(s.grafanaUrl!.scheme, 'https');
    expect(s.adminUrl, isNotNull);
    expect(s.defaultProfiles, isNotEmpty);
    final running = s.services.firstWhere((x) => x.state == ServiceState.running);
    expect(running.uptime, isNotNull);
  }, skip: skip, timeout: const Timeout(Duration(minutes: 3)));

  test('status and user list take the --json path on MoaV 2.3+', () async {
    final version = (await controller.ping()).moavVersion ?? '';
    final lines = <String>[];
    final previous = AppLog.sink;
    AppLog.sink = lines.add;
    try {
      await controller.status();
      await controller.listUsers();
    } finally {
      AppLog.sink = previous;
    }
    final major = int.tryParse(version.split('.').first) ?? 0;
    final minor = int.tryParse(version.split('.').elementAtOrNull(1) ?? '') ?? 0;
    final expected = major > 2 || (major == 2 && minor >= 3) ? 'json' : 'text';
    // ignore: avoid_print
    print('moav v$version: ${lines.join(' | ')}');
    expect(lines, contains('[I] moav-cli: status via $expected'));
    expect(lines, contains('[I] moav-cli: user list via $expected'));
  }, skip: skip, timeout: const Timeout(Duration(minutes: 3)));

  test('monitoring: grafana health + headline metrics', () async {
    final m = await controller.monitoring();
    final s = await controller.status();
    final mgmt = s.management;
    // ignore: avoid_print
    print('mode=${s.mgmtMode.name} reachable-grafana=${mgmt.grafanaUrl} '
        'service-grafana=${m.grafanaUrl} healthy=${m.grafanaHealthy} '
        'v=${m.grafanaVersion} metrics=${m.metrics.map((x) => '${x.name}: ${x.value}${x.unit ?? ''}').join(', ')}');
    // monitoring() reports the legacy service address (PORT_GRAFANA); the URL a
    // browser can actually reach depends on the server's management mode, so
    // assert against the mode the server reports rather than a fixed port.
    expect(m.grafanaUrl, isNotNull);
    expect(m.adminUrl, isNotNull);
    switch (s.mgmtMode) {
      case MgmtMode.secretPath:
        // Dashboards consolidated behind the web front under the secret path.
        expect(mgmt.grafanaUrl, isNotNull);
        expect(mgmt.grafanaUrl!.scheme, 'https');
        expect(mgmt.grafanaUrl!.path, contains('/grafana/'));
      case MgmtMode.publicPorts:
      case MgmtMode.unknown:
        // Older/public server: Grafana is published on its own host:port, the
        // same address monitoring() reports.
        expect(mgmt.grafanaUrl, isNotNull);
        expect(mgmt.grafanaUrl!.port, m.grafanaUrl!.port);
      case MgmtMode.loopback:
        // No public URL; reached over the SSH tunnel the app already opens.
        expect(mgmt.grafanaUrl, isNull);
    }
    expect(m.grafanaHealthy, isTrue);
    expect(m.grafanaVersion, isNotNull);
    // Headline metrics come from metrics() (Prometheus via docker exec), not
    // monitoring(): a hardened server keeps Prometheus internal-only, so
    // monitoring()'s own metrics list is intentionally empty.
    final mx = await controller.metrics();
    // ignore: avoid_print
    print('metrics=${mx.metrics.map((x) => '${x.name}: ${x.value}${x.unit ?? ''}').join(', ')}');
    expect(mx.metrics.map((x) => x.name),
        containsAll(['Exporters up', 'Load (1m)', 'RAM available']));
  }, skip: skip, timeout: const Timeout(Duration(minutes: 3)));
}
