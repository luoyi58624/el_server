## Unreleased

- 通过 `c.pathParams` 只读访问路径参数，支持插件使用 `ElResponseException` 定义默认错误响应。

- 新增 CSRF、签名 Cookie、动态 ETag、IP/CIDR 限制、内存限流与 Server-Timing。
- 支持路由级请求体和超时配置、取消通知及流式 multipart 上传。每个 multipart 部分的头部限制为 16 KiB。

- **破坏性变更**：上下文改用 `ElKey<T>` 与 `c.write/read`，替换字符串键。内置认证改用 `c.basicUsername`、`c.jwtPayload`，自定义 JWT 键改用 `ElKey<Map<String, dynamic>>`。
- 增加可选的 Zone 请求上下文、应用资源、启动钩子及逆序清理。

- **破坏性变更**：认证与静态文件分别改用 `auth.dart`、`static.dart` 导入。WebSocket 路由通过 `websocket.dart` 导入。
- 新增 SSE、Bearer 认证、请求 ID、安全响应头、gzip 响应压缩与多值查询参数。必填查询参数缺失时默认返回 400。
- **破坏性变更**：`ElRequest.json()` 返回 `Map<String, Object?>`，可直接使用 `ElDartConvertExt` 转换字段。
- 升级 el_annotation、el_dart、el_log 至 1.0.0；修复 `jsonOf<T>` 的转换器返回 null 且 T 非空时误报 500 的问题。

## 0.0.1

- Initial version.
