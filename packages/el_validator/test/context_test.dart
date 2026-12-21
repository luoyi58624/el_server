import 'dart:convert';

import 'package:el_server/el_server.dart';
import 'package:el_validator/el_validator.dart';
import 'package:test/test.dart';

void main() {
  final user = v.object({'email': v.string().email(), 'age': v.int().min(18).optional()});
  final app = ElServer();
  app.post('/', (c) async => c.json(await c.validateJson(user)));
  app.post('/ids', (c) async => c.json(await c.validateJson(v.list(v.int()), coerce: true)));

  test('default structured error with no input values', () async {
    final res = await app.request('/', method: 'POST', body: '{"email":"private","age":"20"}');
    expect(res.statusCode, 422);
    expect(res.headers['content-type'], startsWith('application/json'));
    final body = await res.readAsString();
    expect(body, isNot(contains('private')));
    final data = jsonDecode(body);
    expect(data['error'], 'validation_failed');
    expect(data['source'], 'json');
    expect(data['issues'], [
      containsPair('path', ['email']),
      containsPair('path', ['age']),
    ]);
  });

  test('JSON accepts arrays and supports opt-in conversion', () async {
    final res = await app.request(
      '/ids',
      method: 'POST',
      headers: {'content-type': 'application/problem+json'},
      body: '[1,"2"]',
    );
    expect(await res.readAsString(), '[1,2]');
    expect((await app.request('/', method: 'POST', body: '[]')).statusCode, 422);
    expect((await app.request('/', method: 'POST', body: 'null')).statusCode, 422);
  });

  test('body decoding, size and media type errors retain server status', () async {
    final small = ElServer(maxBodySize: 5);
    small.post('/', (c) async => c.json(await c.validateJson(user)));
    expect((await small.request('/', method: 'POST', body: 'oops')).statusCode, 400);
    expect((await small.request('/', method: 'POST', body: '123456')).statusCode, 413);
    expect(
      (await small.request('/', method: 'POST', body: '{}', headers: {'content-type': 'text/plain'})).statusCode,
      415,
    );
  });

  test('query lists preserve all values, repeated scalars are rejected', () async {
    final server = ElServer();
    final schema = v.object({'ids': v.list(v.int().min(1)), 'page': v.int().optional()});
    server.get('/', (c) => c.json(c.validateQuery(schema)));
    expect(await (await server.request('/?ids=4&ids=1&page=2')).readAsString(), '{"ids":[4,1],"page":2}');
    expect(await (await server.request('/?ids=3')).readAsString(), '{"ids":[3]}');
    final bad = await server.request('/?ids=0&page=2&page=3');
    expect(bad.statusCode, 422);
    final body = jsonDecode(await bad.readAsString());
    expect(body['source'], 'query');
    expect(body['issues'][0]['path'], ['ids', 0]);
    expect(body['issues'][1]['code'], 'multiple');
  });

  test('invalid query encoding is a client error', () async {
    final server = ElServer();
    server.get('/', (c) => c.json(c.validateQuery(v.object({'name': v.string()}))));
    expect((await server.request('/?name=%FF')).statusCode, 400);
  });

  test('mounted route parameters are typed and read-only', () async {
    final server = ElServer();
    final router = ElRouter();
    server.route('/api', router);
    final id = v.object({'id': v.int().min(1)}).map((row) => row['id'] as int);
    router.get('/users/:id', (c) {
      expect(() => c.pathParams.clear(), throwsUnsupportedError);
      final int value = c.validateParams(id);
      return c.json(value + 1);
    });
    expect(await (await server.request('/api/users/41')).readAsString(), '42');
    expect((await server.request('/api/users/x')).statusCode, 422);
  });

  test('case insensitive and repeated headers', () async {
    final server = ElServer();
    server.get('/', (c) => c.json(c.validateHeaders(v.object({'X-Id': v.list(v.int())}, strict: true))));
    final req = ElRequest('GET', Uri.parse('/'), headers: {'x-id': '1'});
    req.headers.add('X-ID', '2');
    expect(await (await server.handle(req)).readAsString(), '{"X-Id":[1,2]}');
  });

  test('form conversion and wrong media type', () async {
    final server = ElServer();
    server.post('/', (c) async => c.json(await c.validateForm(v.object({'ok': v.bool(), 'name': v.string()}))));
    final res = await server.request(
      '/',
      method: 'POST',
      headers: {'content-type': 'application/x-www-form-urlencoded'},
      body: 'name=A+B&ok=false',
    );
    expect(jsonDecode(await res.readAsString()), {'name': 'A B', 'ok': false});
    expect((await server.request('/', method: 'POST', body: '{}')).statusCode, 415);
  });

  test('custom error handler receives validation errors and can override status', () async {
    final server = ElServer();
    server.onError(
      (e, c) => e is ElValidationException ? c.json(e.issues, statusCode: 400) : c.text('error', statusCode: 500),
    );
    server.get('/', (c) => c.json(c.validateQuery(user)));
    final res = await server.request('/');
    expect(res.statusCode, 400);
    expect(jsonDecode(await res.readAsString())[0]['code'], 'required');
  });
}
