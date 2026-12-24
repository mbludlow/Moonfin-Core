import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';
import 'package:mocktail/mocktail.dart';
import 'package:moonfin/auth/repositories/session_repository.dart';
import 'package:moonfin/data/services/plugin_sync_service.dart';
import 'package:moonfin/preference/seerr_preferences.dart';
import 'package:moonfin/preference/user_preferences.dart';
import 'package:server_core/server_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MockClient extends Mock implements MediaServerClient {}

class _MockSessionRepository extends Mock implements SessionRepository {}

class _AlphabetProfileServer implements HttpClientAdapter {
  Map<String, dynamic> profile = {};

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final path = options.uri.path;
    Object? body;
    if (path.endsWith('/Moonfin/Ping')) {
      body = {'installed': true, 'settingsSyncEnabled': true};
    } else if (path.contains('/Moonfin/Settings/Resolved/')) {
      body = Map.of(profile);
    } else if (path.contains('/Moonfin/Settings/Profile/') &&
        options.method == 'POST') {
      final sent =
          jsonDecode(
                utf8.decode(
                  await requestStream!.expand((chunk) => chunk).toList(),
                ),
              )
              as Map;
      profile = Map<String, dynamic>.from(sent['profile'] as Map);
      body = {};
    }
    return ResponseBody.fromString(
      jsonEncode(body ?? {}),
      body == null ? 404 : 200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _AlphabetProfileServer server;
  late UserPreferences prefs;
  late PluginSyncService service;
  late _MockClient client;

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      'pref_last_server_id': 'srv1',
      'pref_last_user_id': 'user1',
    });
    final store = PreferenceStore();
    await store.init();
    prefs = UserPreferences(store);
    final session = _MockSessionRepository();
    when(() => session.activeUserId).thenReturn('user1');
    GetIt.instance.registerSingleton<SeerrPreferences>(
      SeerrPreferences(store, session),
    );

    client = _MockClient();
    when(() => client.baseUrl).thenReturn('http://plugin.test');
    when(() => client.accessToken).thenReturn('token');
    when(() => client.serverType).thenReturn(ServerType.jellyfin);
    when(() => client.deviceInfo).thenReturn(
      const DeviceInfo(
        id: 'dev1',
        name: 'test',
        appName: 'moonfin',
        appVersion: '0.0.0',
      ),
    );

    server = _AlphabetProfileServer();
    service = PluginSyncService(
      prefs,
      store,
      dio: Dio()..httpClientAdapter = server,
    );
    await prefs.set(UserPreferences.pluginSyncEnabled, true);
    expect(await service.refreshAvailability(client), isTrue);
  });

  tearDown(() async {
    service.dispose();
    await GetIt.instance.reset();
  });

  test('applies showAlphabeticalFilters default pulled from Moonbase', () async {
    expect(prefs.get(UserPreferences.showAlphabeticalFilters), isFalse);
    server.profile = {'showAlphabeticalFilters': true};

    await service.pullLatestSettings(client);

    expect(prefs.get(UserPreferences.showAlphabeticalFilters), isTrue);
  });

  test('pushes showAlphabeticalFilters changes back to Moonbase', () async {
    await prefs.set(UserPreferences.showAlphabeticalFilters, true);

    await service.pushSettings(client, force: true);

    expect(server.profile['showAlphabeticalFilters'], isTrue);
  });

  test('adopts an existing unscoped alphabet preference into the active account', () async {
    SharedPreferences.setMockInitialValues({
      'pref_last_server_id': 'srv1',
      'pref_last_user_id': 'user1',
      'pref_show_alphabetical_filters': true,
    });
    final store = PreferenceStore();
    await store.init();

    final adopted = UserPreferences(store);

    expect(adopted.get(UserPreferences.showAlphabeticalFilters), isTrue);
    expect(store.getBool('pref_show_alphabetical_filters_srv1_user1'), isTrue);
    expect(store.containsKey('pref_show_alphabetical_filters'), isFalse);
  });
}
