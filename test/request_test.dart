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

  test('body 非法 JSON 抛 FormatException（500）', () async {
    final app = ElServer()..post('/echo', (c) async => c.json(await c.req.json()));
    final res = await app.request('/echo', method: 'POST', body: '{not json');
    expect(res.statusCode, 500);
  });

  test('类型不匹配 cast 抛错（500）', () async {
    final app = ElServer()
      ..post('/echo', (c) async {
        final n = await c.req.jsonOf<int>();
        return c.json({'n': n});
      });
    final res = await app.request('/echo', method: 'POST', body: '"not-int"');
    expect(res.statusCode, 500);
  });
}
