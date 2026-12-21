import 'package:el_annotation/el_annotation.dart';
import 'package:el_server/el_server.dart';
import 'package:test/test.dart';

class _User {
  _User(this.id, this.name);

  final int id;
  final String name;

  factory _User.fromJson(dynamic json) => _User(json['id'], json['name']);

  Map<String, dynamic> toJson() => {'id': id, 'name': name};
}

void main() {
  test('重复查询参数保持顺序、空值与编码，缺省值仅用于不存在的参数', () async {
    final app = ElServer()
      ..get('/', (c) {
        expect(c.queries('tag'), ['a b', '', '中', 'a b']);
        expect(c.queries('missing'), isEmpty);
        expect(c.queryParam('empty', 'fallback'), '');
        return c.text(c.queryParam('missing', 'fallback'));
      });
    final response = await app.request('/?tag=a+b&tag=&tag=%E4%B8%AD&tag=a+b&empty');
    expect(await response.readAsString(), 'fallback');
  });

  test('缺失必填查询参数返回 400，可由路由错误处理器接管', () async {
    final app = ElServer()..get('/', (c) => c.text(c.queryParam('id')));
    expect((await app.request('/')).statusCode, 400);
    app.onError((e, c) => c.text((e as ElHttpException).message, statusCode: 422));
    final error = await app.request('/');
    expect(error.statusCode, 422);
    expect(await error.readAsString(), contains('id'));
  });
  test('json 字段、路径和查询参数可直接转换，字段校验由业务决定', () async {
    final app = ElServer()
      ..post('/users/:id', (c) async {
        final data = await c.req.json();
        final age = data['age'].toIntOrNull();
        if (age == null) throw ElHttpException(400, 'age is required');
        return c.json({
          'id': c.param('id').toIntOrNull(),
          'age': age,
          'active': data['active'].toBoolOrNull(),
          'price': data['price'].toDoubleOrNull(),
          'page': c.query['page'].toIntOrNull() ?? 1,
        });
      });
    final res = await app.request('/users/42', method: 'POST', body: '{"age":"0","active":"false","price":"1.5"}');
    expect(await res.readAsString(), '{"id":42,"age":0,"active":false,"price":1.5,"page":1}');
    for (final body in ['{}', '{"age":null}', '{"age":"bad"}']) {
      final error = await app.request('/users/42', method: 'POST', body: body);
      expect(error.statusCode, 400);
      expect(await error.readAsString(), 'age is required');
    }
  });

  test('json 不隐式转换原始字段或嵌套数据', () async {
    final req = ElRequest('POST', Uri.parse('/'), bodyContent: '{"id":"42","extra":{"a":true},"items":[1,null]}');
    final data = await req.json();
    expect(data['id'], '42');
    expect(data['extra'], {'a': true});
    expect(data['items'], [1, null]);
    expect(data['items'].toIntOrNull(), isNull);
    expect(data['missing'].toIntOrNull(), isNull);
  });

  test('ElSerialize 允许可空类型返回 null', () async {
    final req = ElRequest('POST', Uri.parse('/'), bodyContent: '"invalid-time"');
    expect(await req.jsonOf<DateTime?>(serialize: const ElDateTimeSerialize()), isNull);
  });

  test('json<Map> 直接转换', () async {
    final app = ElServer()
      ..post('/echo', (c) async {
        final data = await c.req.jsonOf<Map<String, dynamic>>();
        return c.json({'name': data['name']});
      });
    final res = await app.request('/echo', method: 'POST', body: '{"name":"a"}');
    expect((await res.readAsString()), contains('"a"'));
  });

  test('json<List> 直接转换', () async {
    final app = ElServer()
      ..post('/echo', (c) async {
        final list = await c.req.jsonOf<List<dynamic>>();
        return c.json({'len': list.length});
      });
    final res = await app.request('/echo', method: 'POST', body: '[1,2,3]');
    expect(await res.readAsString(), contains('"len":3'));
  });

  test('fromJson 转换器', () async {
    final app = ElServer()
      ..post('/echo', (c) async {
        final user = await c.req.jsonOf<_User>(fromJson: _User.fromJson);
        return c.json(user.toJson());
      });
    final res = await app.request('/echo', method: 'POST', body: '{"id":1,"name":"a"}');
    expect(await res.readAsString(), contains('"id":1'));
  });

  test('ElSerialize 转换器（DateTime）', () async {
    final app = ElServer()
      ..post('/echo', (c) async {
        final time = await c.req.jsonOf<DateTime>(serialize: const ElDateTimeSerialize());
        return c.json({'ms': time.millisecondsSinceEpoch});
      });
    final res = await app.request('/echo', method: 'POST', body: '1000000');
    expect(await res.readAsString(), contains('1000000'));
  });

  test('ElSerialize 无法解析非空类型时返回 400，不暴露原始值', () async {
    final app = ElServer()
      ..post('/time', (c) async {
        final time = await c.req.jsonOf<DateTime>(serialize: const ElDateTimeSerialize());
        return c.text(time.toIso8601String());
      });
    final res = await app.request('/time', method: 'POST', body: '"invalid-time"');
    expect(res.statusCode, 400);
    expect(await res.readAsString(), isNot(contains('invalid-time')));
  });

  test('body 非法 JSON 返回 400', () async {
    final app = ElServer()..post('/echo', (c) async => c.json(await c.req.json()));
    final res = await app.request('/echo', method: 'POST', body: '{not json');
    expect(res.statusCode, 400);
  });

  test('JSON 顶层类型不匹配返回 400', () async {
    final app = ElServer()
      ..post('/echo', (c) async {
        final n = await c.req.jsonOf<int>();
        return c.json({'n': n});
      });
    final res = await app.request('/echo', method: 'POST', body: '"not-int"');
    expect(res.statusCode, 400);
  });
}
