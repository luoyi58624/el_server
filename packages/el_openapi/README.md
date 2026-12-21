# el_openapi

从 [el_server](../el_server) 的实际路由表生成 OpenAPI 3.1 文档，支持 Scalar 在线调试和离线导出。
可选用 [el_validator](../el_validator) 的规则同时描述并校验请求，不需要代码生成器。

## 安装与上手

当前使用工作区源码。在与仓库同级的 Dart 工程中执行：

```sh
dart pub add "el_server@{path: ../el_server/packages/el_server}" "el_validator@{path: ../el_server/packages/el_validator}" "el_openapi@{path: ../el_server/packages/el_openapi}"
```

```dart
import 'package:el_openapi/el_openapi.dart';
import 'package:el_server/el_server.dart';
import 'package:el_validator/el_validator.dart';

Future<void> main() async {
  final app = ElServer();
  app.get('/hello/:name', (c) => c.text('Hello ${c.param("name")}'));

  final product = v.object({
    'name': v.string().trim().min(2),
    'price': v.number().min(0),
  }, strict: true);
  app.post('/products', ElOpenApi.operation(
    summary: '预览商品',
    tags: ['商品'],
    json: product,
    responses: {
      200: ElApiResponse('预览成功', schema: product, example: {'name': '咖啡', 'price': 18}),
    },
    handler: (c, input) => c.json(input.body),
  ));

  final docs = ElOpenApi(title: '商品 API', version: '1.0.0');
  docs.mount(app);
  await app.serve(host: '127.0.0.1', port: 8081);
}
```

访问 [Scalar 接口文档](http://127.0.0.1:8081/docs) 或 [JSON 文档](http://127.0.0.1:8081/openapi.json)。
在 Scalar 中找到 POST，点击 **Test**，修改请求体后点击 **Send**。价格小于 0 时返回 422。

也可以直接在仓库的 `example` 下运行 `dart run bin/main.dart`，打开
[Dart 与 Fetch 演示](http://127.0.0.1:8080/#openApi) 或 [Scalar 接口文档](http://127.0.0.1:8080/docs)。

## 自动发现和校验

- `generate(router)` 读取当前路由表，不执行处理器。普通路由自动生成方法、路径和必填字符串路径参数；例如 `/hello/:name` 变为 `/hello/{name}`。未指定响应时以 200 作为占位。
- 无法从任意 Dart 函数体中反推 `c.validateJson()` 或响应结构。要生成字段级文档，将 `ElOpenApi.operation(...)` 直接传给路由注册方法。鉴权等中间件仍通过路由的 `middleware` 参数添加。
- 每次请求按顺序校验 `params`、`query`、`headers`、`json` 或 `form`。最后两者互斥，均通过 `input.body` 读取。只访问已声明的来源，不要再次消费请求体。
- `params`、`query`、`headers`、`form` 使用对象规则。支持 `map()` 转换为强类型结果，文档保留映射前的输入字段。自定义业务断言不自动转成 JSON Schema。
- 声明校验后自动描述 422；可用 `responses` 覆盖。响应规则仅用于文档，不校验、不修改处理器返回值。自定义 `onError` 时记得处理 `ElValidationException`。

```dart
final id = v.object({'id': v.int().min(1)}).map((row) => row['id'] as int);
app.get('/products/:id', ElOpenApi.operation(
  params: id,
  query: v.object({'detail': v.bool().optional()}),
  handler: (c, input) {
    final int productId = input.params;
    return c.json({'id': productId, 'detail': input.query['detail'] ?? false});
  },
));
```

## 公开范围和部署

```dart
final docs = ElOpenApi(
  title: '业务接口',
  version: '1.0.0',
  include: (route) => route.path.startsWith('/api/'),
);
docs.mount(app, jsonPath: '/spec.json', uiPath: '/reference');
```

- 默认收录全部普通端点，跳过中间件、文档入口和多段通配符。动态挂载和后续新增的路由会在下次读取时生效。WebSocket 升级端点在路由表中也是 GET，请通过 `include` 排除。
- 同一模板的参数名必须一致，如 GET 和 POST 应统一使用 `/users/:id`；显式填写的 `operationId` 必须唯一。多前缀复用处理器时可不填写。
- `bearer: true` 仅在文档中声明 Bearer 认证，不会验证令牌。请在业务路由上配置认证中间件。文档自身可用 `mount(..., middleware: [...])` 同时保护两个入口。
- `uiPath: null` 只提供 JSON。默认使用固定版本的 Scalar，关闭遥测和远程字体。离线环境可将 [standalone.js](https://cdn.jsdelivr.net/npm/@scalar/api-reference@1.89.0/dist/browser/standalone.js) 放到静态目录，设置 `assets: '/vendor/scalar'`。若之前使用自托管的 Swagger UI，请同步替换资源。
- 若不需要在线入口，无需调用 `mount`。在路由注册完成后用 `jsonEncode(docs.generate(app))` 导出即可（导入 `dart:convert`）。
