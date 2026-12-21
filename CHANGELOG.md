## Unreleased

- **破坏性变更**：`ElRequest.json()` 返回 `Map<String, Object?>`，可直接使用 `ElDartConvertExt` 转换字段。
- 升级 el_annotation、el_dart、el_log 至 1.0.0；修复 `jsonOf<T>` 的转换器返回 null 且 T 非空时误报 500 的问题。

## 0.0.1

- Initial version.
