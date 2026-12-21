# el_server

基于 `dart:io` 的 Dart HTTP 框架，支持分段 Trie 路由、洋葱中间件、文件上传和不占用端口的请求测试。

```dart
import 'dart:io';

import 'package:el_server/el_server.dart';

Future<void> main() async {
  final app = ElServer();
  app.get('/hello', (c) => c.json({'message': 'Hello, el_server!'}));
  await app.serve(host: InternetAddress.loopbackIPv4, port: 8081);
}
```

启动后访问 [http://127.0.0.1:8081/hello](http://127.0.0.1:8081/hello)。

主入口包含通用中间件、表单上传、SSE 和路由。其他能力在同一个包内按需导入：

- `package:el_server/auth.dart`：Basic、Bearer、JWT 认证。
- `package:el_server/static.dart`：静态文件服务。
- `package:el_server/websocket.dart`：WebSocket 路由。

使用主入口即可调用 `csrf()`、`ipRestriction()`、`rateLimit()`、`etag()`、`serverTiming()` 和 `ElCookieSigner`。路由可通过 `ElRouteOptions` 覆盖请求体上限和超时；大文件可使用 `c.req.multipartStream()` 分块读取，业务通过 `c.cancelled` 接收取消通知。

完整安装步骤和 API 用法见[仓库文档](https://github.com/luoyi58624/el_server#readme)，也可运行[交互示例](https://github.com/luoyi58624/el_server/tree/main/example)。
