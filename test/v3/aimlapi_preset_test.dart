import 'dart:io';

import 'package:aidea_design/aidea_design.dart';
import 'package:askaide/v3/models/config.dart';
import 'package:askaide/v3/settings/store.dart';
import 'package:askaide/v3/ui/desktop.dart' show modelMark, provider;
import 'package:flutter_test/flutter_test.dart';

import 'fixture.dart';

ModelProviderConfig get _preset =>
    ModelProviderConfig.presets.firstWhere((p) => p.id == 'aimlapi');

void main() {
  test('AI/ML API preset is an OpenAI-compatible gateway on its own host', () {
    final ids = ModelProviderConfig.presets.map((p) => p.id).toList();
    expect(ids.indexOf('aimlapi'), ids.indexOf('openrouter') + 1);
    expect(_preset.baseUrl, 'https://api.aimlapi.com/v1');
    expect(_preset.protocol, Protocol.chat);
    expect(_preset.endpointPath, isNull);
    expect(ModelProviderConfig.highlights['aimlapi'], [
      'openai/gpt-4.1-mini',
      'google/gemini-2.5-flash',
    ]);
    expect(() => _preset.transport(), returnsNormally);
  });

  test('AI/ML API key slot is bound to the exact api.aimlapi.com origin', () {
    final slot = V3SettingsStore.providerSlot(_preset);
    expect(slot, 'byok.aimlapi.https://api.aimlapi.com');
    for (final other in [
      'https://api.aimlapi.com.example.test/v1',
      'https://aimlapi.com/v1',
      'http://api.aimlapi.com/v1',
      'https://api.aimlapi.com:8443/v1',
    ]) {
      expect(
        V3SettingsStore.providerSlot(ModelProviderConfig('aimlapi', other)),
        isNot(slot),
        reason: other,
      );
    }
  });

  test('AI/ML API has its own provider mark', () {
    expect(provider('aimlapi'), AideaProvider.aimlApi);
    expect(AideaProvider.aimlApi.label, 'AI/ML API');
    expect(AideaProvider.aimlApi.asset, isNull);
    expect(
      modelMark(const ModelDescriptor('aimlapi', 'openai/gpt-4.1-mini')),
      AideaProvider.aimlApi,
    );
    // Other presets keep their marks.
    expect(provider('openrouter'), AideaProvider.openRouter);
    expect(provider('unknown-gateway'), AideaProvider.custom);
  });

  group('AI/ML API credentials', () {
    late Fixture f;
    setUp(() async {
      f = Fixture();
      await f.start();
    });

    test(
      'a key saved for api.aimlapi.com is not sent to another host',
      () async {
        await f.app.models.credentials(_preset, key: 'mock-aiml-key');
        final elsewhere = ModelProviderConfig(_preset.id, f.url);
        final auth = <String?>[];
        f.server.listen((r) async {
          auth.add(r.headers.value('Authorization'));
          r.response.statusCode = 401;
          await r.response.close();
        });
        // A loopback endpoint may be called without a key, but never with the
        // key that belongs to api.aimlapi.com.
        await expectLater(
          f.app.models.discover(elsewhere, reuse: true),
          throwsStateError,
        );
        expect(auth, [null]);
      },
    );

    test(
      'model discovery does not follow a redirect to another host',
      () async {
        final target = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => target.close(force: true));
        var redirected = 0;
        target.listen((r) async {
          redirected++;
          await r.response.close();
        });
        final config = ModelProviderConfig(_preset.id, '${f.url}/v1');
        final seen = <List<String?>>[];
        f.server.listen((r) async {
          seen.add([
            r.uri.path,
            r.headers.value('Authorization'),
            r.headers.value('X-Title'),
            r.headers.value('HTTP-Referer'),
          ]);
          r.response
            ..statusCode = 302
            ..headers.set(
              'Location',
              'http://127.0.0.1:${target.port}/v1/models',
            );
          await r.response.close();
        });
        await expectLater(
          f.app.models.discover(config, key: 'mock-aiml-key'),
          throwsStateError,
        );
        expect(seen, [
          ['/v1/models', 'Bearer mock-aiml-key', null, null],
        ]);
        expect(redirected, 0);
      },
    );
  });
}
