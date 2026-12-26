import 'package:flutter_test/flutter_test.dart';
import 'package:moav_deploy/core/grafana_login.dart';
import 'package:moav_deploy/core/moav_controller.dart';

void main() {
  group('MgmtMode.parse', () {
    test('maps the reported strings, unknown otherwise', () {
      expect(MgmtMode.parse('secret-path'), MgmtMode.secretPath);
      expect(MgmtMode.parse('loopback'), MgmtMode.loopback);
      expect(MgmtMode.parse('public'), MgmtMode.publicPorts);
      expect(MgmtMode.parse(null), MgmtMode.unknown);
      expect(MgmtMode.parse('nonsense'), MgmtMode.unknown);
    });
  });

  group('ManagementAccess browser URLs', () {
    final secret = Uri.parse('https://h:2053/slug/admin/');

    test('secret-path uses the reported URL, ignores host/port fallback', () {
      const m = ManagementAccess(mode: MgmtMode.secretPath);
      final withUrl = ManagementAccess(mode: MgmtMode.secretPath, adminUrl: secret);
      expect(withUrl.browserAdminUrl(host: 'h', port: 9443), secret);
      // No slug yet: no reachable URL, even with a host/port fallback.
      expect(m.browserAdminUrl(host: 'h', port: 9443), isNull);
    });

    test('loopback never has a browser URL', () {
      const m = ManagementAccess(mode: MgmtMode.loopback);
      expect(m.browserAdminUrl(host: 'h', port: 9443), isNull);
      expect(m.browserGrafanaUrl(host: 'h', port: 9444), isNull);
      expect(m.hasBrowserUrl, isFalse);
    });

    test('public/unknown fall back to the published host:port', () {
      for (final mode in [MgmtMode.publicPorts, MgmtMode.unknown]) {
        final m = ManagementAccess(mode: mode);
        expect(m.browserAdminUrl(host: 'h', port: 9443).toString(),
            'https://h:9443');
        // A reported URL wins over the fallback.
        final reported = ManagementAccess(
            mode: mode, grafanaUrl: Uri.parse('https://h:9444'));
        expect(reported.browserGrafanaUrl(host: 'h', port: 1).toString(),
            'https://h:9444');
      }
    });
  });

  group('ManagementAccess secrecy', () {
    test('toString never prints the URLs', () {
      final m = ManagementAccess(
        mode: MgmtMode.secretPath,
        adminUrl: Uri.parse('https://h:2053/supersecretslug/admin/'),
        grafanaUrl: Uri.parse('https://h:2053/supersecretslug/grafana/'),
      );
      expect(m.toString(), isNot(contains('supersecretslug')));
      expect(m.toString(), contains('present'));
    });

    test('round-trips through JSON for the secure store', () {
      final m = ManagementAccess(
        mode: MgmtMode.secretPath,
        adminUrl: Uri.parse('https://h:2053/slug/admin/'),
        grafanaUrl: Uri.parse('https://h:2053/slug/grafana/'),
      );
      final back = ManagementAccess.fromJson(m.toJson());
      expect(back.mode, MgmtMode.secretPath);
      expect(back.adminUrl, m.adminUrl);
      expect(back.grafanaUrl, m.grafanaUrl);
    });
  });

  group('GrafanaLogin.loginPathFor', () {
    test('root origin posts to /login', () {
      expect(GrafanaLogin.loginPathFor(Uri.parse('https://127.0.0.1:45001/')),
          '/login');
    });

    test('secret sub-path origin posts under the prefix', () {
      expect(
        GrafanaLogin.loginPathFor(
            Uri.parse('https://127.0.0.1:45001/slug/grafana/')),
        '/slug/grafana/login',
      );
    });
  });
}
