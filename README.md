# websearch

**English** · [简体中文](https://github.com/agentos-org/websearch/blob/main/README-zh_CN.md)

Search public web pages from native Dart and Flutter apps. A single call returns ranked HTTPS links, short snippets, and a report for each search engine. The package runs on the Dart VM, Android, and iOS without a browser, account, API key, or separate backend. It uses `dart:io` and does not support Flutter Web.

## Install

Requires Dart `^3.13.0`. To install from pub.dev, add the dependency to your application's `pubspec.yaml` and run `dart pub get` or `flutter pub get`.

```yaml
dependencies:
  websearch: ^0.1.0
```

To install directly from the Git tag, use this dependency instead.

```yaml
dependencies:
  websearch:
    git:
      url: https://github.com/agentos-org/websearch.git
      ref: 0.1.0
```

From a source checkout, run the [example](https://github.com/agentos-org/websearch/blob/main/example/websearch_example.dart) directly. It sends a sample query to public search engines.

```sh
dart pub get
dart run example/websearch_example.dart
```

## Search and inspect results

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

- `query` must contain 1–512 Unicode code points after trimming. `maxResults` accepts 1–10 and defaults to 5. Fewer matches may be available.
- Each `SearchResult` contains `title`, `url` (a `Uri`), `content` (a snippet), and `engine`. `toJson()` converts the URL and engine ID to strings.
- Each `EngineReport` includes `engine`, `status`, `elapsed`, and an optional `httpStatus`. Check reports even when another engine returns useful links.

## Choose search engines

By default the client queries engines in pairs, in this order.

1. DuckDuckGo and 360.
2. Yandex and either Sogou for queries containing Chinese characters or Bing for other queries.
3. Mojeek and Yahoo.

The next pair starts if all pending requests finish without a match or if 1.5 seconds pass without a usable result. Once a match is available, the client skips any pairs it has not yet started. When at least two sources return useful results and ten distinct candidates remain, the client aborts outstanding requests. The default budget is eight seconds overall, with a four-second limit per engine.

To control where a query goes, provide a nonempty `engines` list. The client then queries only those engines, in order, in batches of up to six. All batches share the same timeout.

```dart
final selected = WebSearch(
  engines: [SearchEngine.duckduckgo, SearchEngine.so360],
  timeout: const Duration(seconds: 6),
);
```

The 13 `SearchEngine` adapters are `duckduckgo`, `so360`, `sogou`, `bing`, `yandex`, `mojeek`, `yahoo`, `baidu`, `google`, `brave`, `qwant`, `ecosia`, `startpage`. The command-line and JSON ID for `so360` is `360`. Availability and page layouts vary by region and over time. See the [benchmark notes](https://github.com/agentos-org/websearch/blob/main/BENCHMARK.md) for sample results.

## Cancel a search

Pass a `Future<void>` to `whenCancelled`. Complete it when the user dismisses the search or replaces the query. Cancellation aborts active requests, skips remaining engines, and throws `SearchCancelled`.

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

## Interpret empty results

| Engine status | Meaning |
| --- | --- |
| `ok`, `noResults` | The engine returned candidates or explicitly reported no matches. |
| `lowRelevance` | None of the candidates passed the relevance filter. |
| `rateLimited`, `verificationRequired`, `coolingDown` | The engine requested a pause or verification, or the client skipped it during a cooldown. |
| `accessDenied`, `regionUnavailable` | The engine denied access or does not serve the current region. |
| `earlyStopped` | Automatic search collected enough candidates and stopped an outstanding request. |
| `javascriptRequired`, `redirect`, `invalidPage`, `tooLarge` | The response could not be read as a supported results page. |
| `timedOut`, `tlsError`, `networkError`, `httpError` | The request failed or exceeded its time budget. |

Reuse a client to preserve cooldowns. Rate limits, verification challenges, access denials, and regional restrictions pause that engine for at least five minutes. A longer `Retry-After` can extend the delay. Repeated failures such as timeouts, invalid pages, or low relevance can trigger a one-minute cooldown after three attempts. The client keeps this state in memory.

## Ranking and privacy

- The default transport sends keywords and a language preference to public search engines. Sites can see the query and source IP. Keep personal data and secrets out of queries. Requests use separate HTTP clients, carry no account cookies or API tokens, and do not follow redirects.
- Responses are limited to 2 MiB and parsed in a separate isolate. The parser keeps HTTPS links, caps titles at 180 Unicode code points and snippets at 240, and filters common ads.
- Ranking considers query terms, title language, hostnames and each engine's result position. For time-sensitive queries it also considers years in titles. For a URL shared by DuckDuckGo and Bing, only the stronger vote counts. Deduplication ignores fragments, the order of distinct query keys and common tracking parameters while preserving the selected link. It also filters similar titles. At most two of the first five results can share a hostname, ignoring the `www.` prefix.
- Search does not open result links. Treat third-party text as unverified and validate destinations and redirects before fetching pages.

## Test and benchmark

Run these commands in the package root. Unit tests use local fixtures. Inject a `SearchTransport` returning a `SearchPage` to replay responses in your own tests.

```sh
dart pub get
dart analyze
dart test
```

The [benchmark script](https://github.com/agentos-org/websearch/blob/main/tool/benchmark.dart) requires `--live`. It sends fixed public queries to real engines and writes one JSON record per query and client. Choose one command per run.

```sh
dart run tool/benchmark.dart --live auto > benchmark.jsonl
dart run tool/benchmark.dart --live auto --topics
dart run tool/benchmark.dart --live duckduckgo 360 --english-first
dart run tool/benchmark.dart --live
dart run tool/compare.dart --live > compare.jsonl
dart run tool/compare.dart --live --auto > compare-auto.jsonl
```

`compare.dart` rotates through configurations of two, four and six engines for the same 14 Chinese and English queries. Pass `--auto` to test the default scheduler separately. Compare the request count (`sent`), engine outcomes (`status`) and response body size (`bytes`) together.

`auto` tests the default combination. Engine IDs test those engines separately. Omitting IDs tests all 13 separately. `--topics` uses open-ended questions, and `--english-first` reverses the order of each language pair. Local `benchmark*.jsonl` files are ignored by Git.

## License

[MIT License](https://github.com/agentos-org/websearch/blob/main/LICENSE) · Copyright (c) 2026 Litevar
