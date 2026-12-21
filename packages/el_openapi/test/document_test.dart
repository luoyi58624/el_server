import 'dart:async';
import 'dart:convert';

import 'package:el_openapi/el_openapi.dart';
import 'package:el_server/el_server.dart';
import 'package:el_validator/el_validator.dart';
import 'package:test/test.dart';

void main() {
  final docs = ElOpenApi(title: 'Example', version: '1.2', description: 'demo', servers: ['/']);
  dynamic spec(ElRouter app) => jsonDecode(jsonEncode(docs.generate(app)));

  test('reads the live route table without invoking handlers or middleware', () async {
    final app = ElServer();
    app.use((c, next) => next());
    app.get('/', (c) => throw StateError('not called'));
    app.get('/assets/*file', (c) => c.text('asset'));
    final child = ElRouter();
    app.route('/v1', child);
    docs.mount(app);
    child.get('/users/:id/', (c) => c.text('ok'));
    child.delete('/users/:id', (c) => c.text('ok'));
    final res = await app.request('/openapi.json');
    expect(res.statusCode, 200);
    expect(res.headers['content-type'], startsWith('application/json'));
    final json = jsonDecode(await res.readAsString());
    expect(json['openapi'], '3.1.0');
    expect(json['info'], {'title': 'Example', 'version': '1.2', 'description': 'demo'});
    expect(json['servers'], [
      {'url': '/'},
    ]);
    final paths = json['paths'] as Map;
    expect(paths.keys, ['/', '/v1/users/{id}']);
    expect(paths['/v1/users/{id}'].keys, ['get', 'delete']);
    expect(paths['/v1/users/{id}']['get']['parameters'], [
      {
        'in': 'path',
        'name': 'id',
        'required': true,
        'schema': {'type': 'string'},
      },
    ]);
    expect(json, spec(app));
  });

  test('uses the same schemas for runtime validation and the mounted operation', () async {
    final app = ElServer();
    final child = ElRouter();
    final id = v.object({'id': v.int().min(1)}).map((data) => data['id'] as int);
    final search = v
        .object({'page': v.int().min(1), 'tag': v.list(v.string()).optional()})
        .map((row) => (page: row['page'] as int, tags: row['tag'] as List<String>?));
    final input = v.object({'name': v.string().trim().min(2)}, strict: true);
    var calls = 0;
    child.post(
      '/users/:id',
      ElOpenApi.operation(
        params: id,
        query: search,
        json: input,
        summary: 'Add',
        description: 'desc',
        tags: ['users'],
        operationId: 'add',
        bearer: true,
        deprecated: true,
        responses: {
          201: ElApiResponse('Added', schema: input, example: {'name': 'Jo'}),
          409: const ElApiResponse('Conflict'),
        },
        handler: (c, data) {
          calls++;
          final int result = data.params + data.query.page;
          return c.json({'sum': result, 'name': data.body['name'], 'tags': data.query.tags}, statusCode: 201);
        },
      ),
    );
    app.route('/org/:org', child);
    final doc = spec(app);
    final op = doc['paths']['/org/{org}/users/{id}']['post'];
    expect(op['operationId'], 'add');
    expect(op['tags'], ['users']);
    expect(op['deprecated'], true);
    expect(op['parameters'][1]['schema'], {'type': 'integer', 'minimum': 1});
    expect(op['parameters'][2]['name'], 'page');
    expect(op['parameters'][3]['required'], false);
    expect(op['requestBody']['content']['application/json']['schema'], input.toJsonSchema());
    expect(op['responses'].keys, ['201', '409', '422']);
    expect(op['responses']['201']['content']['application/json']['example'], {'name': 'Jo'});
    expect(
      op['responses']['422']['content']['application/json']['schema'][r'$ref'],
      '#/components/schemas/ValidationError',
    );
    expect(doc['components']['securitySchemes']['bearerAuth']['scheme'], 'bearer');
    expect(op['security'], [
      {'bearerAuth': []},
    ]);
    expect(calls, 0);
    final valid = await app.request('/org/a/users/5?page=3&tag=a&tag=b', method: 'POST', body: '{"name":" Jo "}');
    expect(valid.statusCode, 201);
    expect(jsonDecode(await valid.readAsString()), {
      'sum': 8,
      'name': 'Jo',
      'tags': ['a', 'b'],
    });
    final invalid = await app.request('/org/a/users/5?page=2', method: 'POST', body: '{"name":"A"}');
    expect(invalid.statusCode, 422);
    expect(calls, 1);
    final badPath = await app.request('/org/a/users/no', method: 'POST', body: '{');
    expect(jsonDecode(await badPath.readAsString())['source'], 'params');
    expect(calls, 1);
  });

  test('a timed out body must not start a late business handler', () async {
    final app = ElServer(requestTimeout: const Duration(milliseconds: 20));
    final body = StreamController<List<int>>();
    var called = false;
    app.post(
      '/save',
      ElOpenApi.operation(
        json: v.int(),
        handler: (c, input) {
          called = true;
          return c.json(input.body);
        },
      ),
    );
    final res = await app.request('/save', method: 'POST', body: body.stream);
    expect(res.statusCode, 503);
    body.add(utf8.encode('42'));
    await body.close();
    await Future<void>.delayed(Duration.zero);
    expect(called, isFalse);
  });

  test('form, header, response content type and custom 422', () async {
    final app = ElServer();
    app.post(
      '/form',
      ElOpenApi.operation(
        headers: v.object({'X-Client': v.string(), 'Authorization': v.string().optional()}),
        form: v.object({'qty': v.int()}),
        responses: {
          200: ElApiResponse('OK', contentType: 'text/plain', schema: v.string()),
          422: const ElApiResponse('Rejected'),
        },
        handler: (c, data) => c.text('${data.headers['X-Client']}:${data.body['qty']}'),
      ),
    );
    final doc = spec(app);
    final op = doc['paths']['/form']['post'];
    expect(op['parameters'].single['name'], 'X-Client');
    expect(op['requestBody']['content'].keys, ['application/x-www-form-urlencoded']);
    expect(op['responses']['200']['content']['text/plain']['schema']['type'], 'string');
    expect(op['responses']['422'], {'description': 'Rejected'});
    expect(doc['components'], isNull);
    final response = await app.request(
      '/form',
      method: 'POST',
      body: 'qty=3',
      headers: {'content-type': 'application/x-www-form-urlencoded', 'x-client': 'app'},
    );
    expect(await response.readAsString(), 'app:3');
  });

  test('filter applies to ordinary and documented routes; excludes other doc mounts', () {
    final app = ElServer();
    final visible = ElOpenApi(title: 'Public', version: '1', include: (route) => route.path.startsWith('/public/'));
    app.get('/private', (c) => c.text('hidden'));
    app.get('/public/a', ElOpenApi.operation(summary: 'Public', handler: (c, _) => c.text('ok')));
    visible.mount(app, uiPath: null);
    docs.mount(app, jsonPath: '/spec.json');
    expect((visible.generate(app)['paths'] as Map).keys, ['/public/a']);
    expect(spec(app)['paths'].keys, ['/private', '/public/a']);
  });

  test('rejects conflicting definitions without overwriting operations', () {
    ElResponse handler(ElContext c) => c.text('ok');
    final app = ElServer()
      ..get('/users/:id', handler)
      ..post('/users/:name', handler);
    expect(() => docs.generate(app), throwsStateError);
    final other = ElServer();
    final shared = ElOpenApi.operation(operationId: 'same', handler: (c, _) => handler(c));
    other.get('/a', shared);
    other.get('/b', shared);
    expect(() => docs.generate(other), throwsStateError);
    expect(
      () => ElOpenApi.operation(form: v.object({}), json: v.string(), handler: (c, _) => handler(c)),
      throwsArgumentError,
    );
    final missing = ElServer()
      ..get('/test', ElOpenApi.operation(params: v.object({'id': v.int()}), handler: (c, _) => handler(c)));
    expect(() => docs.mount(missing), throwsArgumentError);
    expect(missing.routes.length, 1);
  });
}
