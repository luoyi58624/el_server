import 'dart:async';

import 'context.dart';
import 'response.dart';

/// 路由处理器：接收 [ElContext]，返回 [ElResponse]
typedef ElHandler = FutureOr<ElResponse> Function(ElContext c);

/// 中间件必须返回响应。可直接返回 next()、替换下游响应，或提前返回而不调用下游。
typedef ElMiddleware = FutureOr<ElResponse> Function(ElContext c, ElNext next);

/// 调用下一层并获取响应，每层只能调用一次。
typedef ElNext = Future<ElResponse> Function();

/// 错误处理器
typedef ElErrorHandler = FutureOr<ElResponse> Function(Object error, ElContext c);
