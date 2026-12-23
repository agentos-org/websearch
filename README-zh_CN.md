# websearch

[English](https://github.com/agentos-org/websearch/blob/main/README.md) · **简体中文**

在原生 Dart 和 Flutter 应用中搜索公开网页。一次调用即可获得排好序的 HTTPS 链接、摘要以及各搜索引擎的响应报告。支持 Dart VM、Android 和 iOS，无需浏览器、账号、API Key 或独立后端服务。由于使用了 `dart:io`，暂不支持 Flutter Web。

## 接入项目

需要 Dart `^3.13.0`。使用 pub.dev 版本时，在应用的 `pubspec.yaml` 中声明依赖，再运行 `dart pub get` 或 `flutter pub get`。

```yaml
dependencies:
  websearch: ^0.1.0
```

也可以直接使用 Git 标签 `0.1.0`，将上面的依赖声明替换为以下配置。

```yaml
dependencies:
  websearch:
    git:
      url: https://github.com/agentos-org/websearch.git
      ref: 0.1.0
```

如果已签出本仓库，可直接运行[示例](https://github.com/agentos-org/websearch/blob/main/example/websearch_example.dart)。它会将示例关键词发送给公开搜索引擎。

```sh
dart pub get
dart run example/websearch_example.dart
```

## 搜索并查看结果

```dart
import 'package:websearch/websearch.dart';

Future<void> main() async {
  final search = WebSearch();
  final response = await search.search('Dart language variables', maxResults: 5);

  for (final hit in response.results) {
    print(hit.toJson());
  }
  for (final report in response.reports) {
    print('${report.engine.id} ${report.status.name} ${report.elapsed.inMilliseconds}ms');
  }
}
```

- `query` 去掉首尾空白后须含 1–512 个 Unicode 码点。`maxResults` 可设为 1–10，默认 5。实际结果可能少于上限。
- 每条 `SearchResult` 包含标题 `title`、链接 `url`（`Uri` 类型）、摘要 `content` 和来源 `engine`。`toJson()` 会把链接和引擎 ID 转为字符串。
- 每份 `EngineReport` 包含引擎 `engine`、状态 `status`、耗时 `elapsed` 和可选的 `httpStatus`。即使已有可用链接，也可以通过报告了解其他引擎是否成功。

## 选择搜索引擎

默认模式按以下顺序选择搜索引擎，每次并行查询两家。

1. DuckDuckGo 和 360。
2. Yandex 和一个按关键词选择的引擎。含汉字时使用搜狗，其他情况使用 Bing。
3. Mojeek 和 Yahoo。

如果当前请求都已结束但没有可用结果，或等待 1.5 秒仍没有可用结果，客户端会启动下一组。只要已有可用结果，就不会为了凑足数量再启动一组。至少两家返回可用结果且去重后达到 10 条时，客户端会中止剩余请求。默认总超时为 8 秒，单个引擎最多等待 4 秒。

如需限制关键词的发送范围，传入非空的 `engines` 列表。显式指定后，客户端只查询列表中的引擎，按顺序分批执行，每批最多并发六家，所有批次共享总超时。

```dart
final selected = WebSearch(
  engines: [SearchEngine.duckduckgo, SearchEngine.so360],
  timeout: const Duration(seconds: 6),
);
```

`SearchEngine` 提供 13 个适配器，包括 `duckduckgo`、`so360`、`sogou`、`bing`、`yandex`、`mojeek`、`yahoo`、`baidu`、`google`、`brave`、`qwant`、`ecosia`、`startpage`。其中 `so360` 在命令行和 JSON 中的 ID 为 `360`。不同地区的可用性和网页格式可能变化，可参考[实测记录](https://github.com/agentos-org/websearch/blob/main/BENCHMARK.md)。

## 取消搜索

通过 `whenCancelled` 传入一个 `Future<void>`。用户关闭搜索页或更换关键词时，让这个 Future 完成。客户端会中止正在进行的请求，跳过后续引擎，并抛出 `SearchCancelled`。

```dart
Future<SearchResponse?> searchUntilCancelled(
  WebSearch client,
  String query,
  Future<void> cancelled,
) async {
  try {
    return await client.search(query, whenCancelled: cancelled);
  } on SearchCancelled {
    return null;
  }
}
```

## 判断结果为空的原因

| 引擎状态 | 含义 |
| --- | --- |
| `ok`、`noResults` | 引擎返回了候选链接，或明确表示没有匹配结果。 |
| `lowRelevance` | 全部候选链接都未通过相关性筛选。 |
| `rateLimited`、`verificationRequired`、`coolingDown` | 引擎限流、要求验证，或客户端因仍在冷却期而跳过该引擎。 |
| `accessDenied`、`regionUnavailable` | 引擎拒绝访问，或当前地区不可用。 |
| `earlyStopped` | 自动搜索已收集足够的候选结果，提前结束仍在进行的请求。 |
| `javascriptRequired`、`redirect`、`invalidPage`、`tooLarge` | 页面需要执行脚本、发生跳转、无法解析或超出大小限制。 |
| `timedOut`、`tlsError`、`networkError`、`httpError` | 请求超时，或出现 TLS、网络、HTTP 错误。 |

复用客户端可保留各引擎的冷却状态。遇到限流、验证、拒绝访问或地区限制时，客户端会暂停使用对应引擎至少 5 分钟。服务器指定更长的 `Retry-After` 时，冷却期会延长。连续三次出现网络、超时、页面解析或低相关性等问题，也可能触发 1 分钟的冷却。状态仅保存在内存中。

## 排序与隐私

- 默认网络实现会将关键词和语言偏好发送给公开搜索引擎。网站能看到查询内容和来源 IP，请避免在关键词中包含个人信息和密钥。每次请求使用独立的 HTTP 客户端，不携带账号 Cookie 或 API 令牌，也不跟随重定向。
- 单次响应上限为 2 MiB，解析在独立的 isolate 中进行。解析器过滤常见广告，只保留 HTTPS 链接，标题最多 180 个 Unicode 码点，摘要最多 240 个。
- 排序综合考虑关键词、标题语言、域名和各引擎内的排名。明确查询近期信息时，标题年份也参与打分。DuckDuckGo 和 Bing 命中同一链接时只计较高的一票。去重时忽略网址片段、不同参数名的顺序和常见跟踪参数，返回时保留选中的原始链接。相似标题会合并，前五条中同一主机名最多出现两次，比较时忽略 `www.` 前缀。
- 搜索不会自动打开结果链接。第三方文本有待核实，读取正文前还需检查目标地址和重定向。

## 测试与实测

在本仓库根目录运行以下命令。单元测试只使用本地样本。编写测试时，可以注入返回 `SearchPage` 的 `SearchTransport` 来重放响应。

```sh
dart pub get
dart analyze
dart test
```

[实测脚本](https://github.com/agentos-org/websearch/blob/main/tool/benchmark.dart) 需要显式指定 `--live`。脚本会将预设的公开问题发给真实搜索引擎，每个问题和客户端组合输出一行 JSON。每次可按需选择一条命令。

```sh
dart run tool/benchmark.dart --live auto > benchmark.jsonl
dart run tool/benchmark.dart --live auto --topics
dart run tool/benchmark.dart --live duckduckgo 360 --english-first
dart run tool/benchmark.dart --live
dart run tool/compare.dart --live > compare.jsonl
dart run tool/compare.dart --live --auto > compare-auto.jsonl
```

`compare.dart` 使用相同的 14 个中英文问题，轮换测试 2、4、6 路配置。传入 `--auto` 可单独复测默认调度。比较结果时同时检查实际请求数 `sent`、各引擎状态 `status` 和读取的响应体字节数 `bytes`。

`auto` 测试默认组合。指定引擎 ID 会分别测试对应引擎，省略 ID 则逐一测试全部 13 家。`--topics` 切换为开放式问题，`--english-first` 将每组问题调整为英文在前。Git 会忽略本地生成的 `benchmark*.jsonl` 文件。

## 许可证

[MIT License](https://github.com/agentos-org/websearch/blob/main/LICENSE) · Copyright (c) 2026 Litevar
