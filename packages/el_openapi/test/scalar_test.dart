import 'package:el_openapi/el_openapi.dart';
import 'package:el_server/el_server.dart';
import 'package:test/test.dart';

void main() {
  final docs = ElOpenApi(title: '<品类> & API', version: '1');
  test('custom paths, escaped title and locally hosted assets', () async {
    final app = ElServer();
    docs.mount(app, jsonPath: '/v1/spec.json', uiPath: '/help', assets: '/vendor/scalar/');
    final res = await app.request('/help');
    expect(res.statusCode, 200);
    expect(res.headers['content-type'], startsWith('text/html'));
    final html = await res.readAsString();
    expect(html, contains('&lt;品类&gt; &amp; API'));
    expect(html, contains('href="/v1/spec.json"'));
    expect(html, contains('src="/vendor/scalar/standalone.js"'));
    expect(html, contains('Scalar.createApiReference'));
    expect(html, contains('withDefaultFonts: false'));
    expect(html, contains('telemetry: false'));
    expect(html, isNot(contains('cdn.jsdelivr.net')));
    expect((await app.request('/v1/spec.json')).statusCode, 200);
    expect((await app.request('/docs')).statusCode, 404);
  });

  test('same middleware protects both documentation endpoints', () async {
    final app = ElServer();
    docs.mount(
      app,
      middleware: [
        (c, next) async {
          if (c.headers['x-demo'] != 'yes') return c.text('no', statusCode: 403);
          return next();
        },
      ],
    );
    for (final path in ['/docs', '/openapi.json']) {
      expect((await app.request(path)).statusCode, 403);
      expect((await app.request(path, headers: {'x-demo': 'yes'})).statusCode, 200);
    }
  });

  test('JSON only and graceful rejection of invalid paths or conflicts', () async {
    final app = ElServer();
    for (final path in ['https://example.com/x', '//example.com', '/:id', '/a/../b', '/a?test']) {
      expect(() => docs.mount(app, jsonPath: path), throwsArgumentError);
    }
    expect(() => docs.mount(app, assets: 'http://example.com'), throwsArgumentError);
    app.get('/docs', (c) => c.text('existing'));
    expect(() => docs.mount(app), throwsStateError);
    expect((await app.request('/openapi.json')).statusCode, 404);
    docs.mount(app, uiPath: null);
    expect((await app.request('/openapi.json')).statusCode, 200);
    expect(await (await app.request('/docs')).readAsString(), 'existing');
  });
}
