import 'package:el_validator/el_validator.dart';
import 'package:test/test.dart';

void main() {
  final invalid = throwsA(isA<ElValidationException>());

  test('typed records and list mapping run after validation', () {
    final user = v
        .object({'name': v.string().trim().min(2), 'age': v.int().min(18)})
        .map((row) => (name: row['name'] as String, age: row['age'] as int));
    final List<({String name, int age})> users = v.list(user).parse([
      {'name': ' Ada ', 'age': 18, 'admin': true},
    ]);
    expect(users.single, (name: 'Ada', age: 18));
    expect(() => user.parse({'name': 1}), invalid);
  });

  test('missing, null, unknown and required fields are distinct', () {
    final schema = v.object({'note': v.string().optional(), 'name': v.string().nullable()});
    expect(schema.parse({'name': null, 'ignore': true}), {'name': null});
    expect(() => schema.parse({'note': 'Hello'}), invalid);
    expect(() => schema.parse({'name': 'Ada', 'note': null}), invalid);
    expect(() => v.object({}, strict: true).parse({'extra': true}), invalid);
    expect(() => v.object({}).parse({1: 2}), invalid);
    expect(() => schema.parse(null), invalid);
  });

  test('nested errors keep field paths and accumulate before conversion', () {
    final schema = v
        .object({
          'users': v.list(v.object({'age': v.int().min(18), 'email': v.string().email()})),
        })
        .map<String>((_) => fail('invalid models must not be built'));
    try {
      schema.parse({
        'users': [
          {'age': 3, 'email': 'oops'},
          null,
          {'age': 18},
        ],
      });
      fail('expected validation error');
    } on ElValidationException catch (e) {
      expect(e.issues.map((i) => i.code), ['minimum', 'email', 'type', 'required']);
      expect(e.issues.map((i) => i.path), [
        ['users', 0, 'age'],
        ['users', 0, 'email'],
        ['users', 1],
        ['users', 2, 'email'],
      ]);
      expect(e.source, isNull);
    }
  });

  test('strict scalars and explicit decimal conversion', () {
    expect(v.int().parse('-20', coerce: true), -20);
    expect(v.bool().parse('false', coerce: true), false);
    expect(v.number().parse('1.5e2', coerce: true), 150);
    expect(() => v.int().parse('1'), invalid);
    for (final input in [1.1, true, null, '1.0', '0xA', '', '1a']) {
      expect(() => v.int().parse(input, coerce: true), invalid);
    }
    for (final input in [double.nan, double.infinity, '1e999', '0x10', 'NaN']) {
      expect(() => v.number().parse(input, coerce: true), invalid);
    }
    expect(() => v.bool().parse(1, coerce: true), invalid);
    expect(() => v.string().parse(7, coerce: true), invalid);
  });

  test('immutable constraints, unicode, email, enum and list lengths', () {
    final base = v.string();
    final one = base.min(1).max(1);
    expect(one.parse('😀'), '😀');
    expect(base.parse(''), '');
    expect(() => one.parse('ab'), invalid);
    expect(base.email().parse('a+b@foo.com'), 'a+b@foo.com');
    expect(() => base.email().parse('a..b@foo.com'), invalid);
    expect(() => base.oneOf(['admin', 'user']).parse('guest'), invalid);
    final list = v.list(v.number().min(-1).max(2)).min(1).max(2);
    expect(list.parse([-1, 2]), [-1, 2]);
    expect(() => list.parse([]), invalid);
    expect(() => list.parse([1, 2, 3]), invalid);
    expect(() => list.parse([3]), invalid);
  });

  test('custom constraints do not mask programming errors', () {
    final even = v.int().refine((i) => i.isEven, message: '需要偶数');
    expect(even.parse(2), 2);
    expect(() => even.parse(3), invalid);
    expect(() => even.map((_) => throw StateError('broken')).parse(2), throwsStateError);
    expect(() => v.string().min(-1), throwsRangeError);
    expect(() => v.int().max(double.nan), throwsArgumentError);
  });

  test('schema describes the input, with independent snapshots', () {
    final fields = <String, ElSchema<Object?>>{
      'name': v.string().min(1).max(20),
      'roles': v.list(v.string().oneOf(['a', 'b'])).min(1).optional(),
      'age': v.int().min(0).nullable(),
    };
    final schema = v.object(fields, strict: true).map((data) => data['name']);
    fields.clear();
    final snapshot = schema.toJsonSchema();
    (snapshot['properties'] as Map).clear();
    expect(schema.toJsonSchema(), {
      'type': 'object',
      'additionalProperties': false,
      'required': ['name', 'age'],
      'properties': {
        'name': {'type': 'string', 'minLength': 1, 'maxLength': 20},
        'roles': {
          'type': 'array',
          'minItems': 1,
          'items': {
            'type': 'string',
            'enum': ['a', 'b'],
          },
        },
        'age': {
          'anyOf': [
            {'type': 'integer', 'minimum': 0},
            {'type': 'null'},
          ],
        },
      },
    });
  });

  test('chained limits keep both input constraints', () {
    final schema = v.int().min(5).min(1);
    expect(() => schema.parse(4), invalid);
    expect(schema.toJsonSchema()['allOf'], [
      {'type': 'integer', 'minimum': 5},
      {'minimum': 1},
    ]);
  });

  test('error collection is bounded', () {
    expect(
      () => v.list(v.int()).parse(List.filled(1000, false)),
      throwsA(isA<ElValidationException>().having((e) => e.issues.length, 'count', 32)),
    );
  });
}
