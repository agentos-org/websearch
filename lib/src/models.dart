/// Public search providers with a built-in request and result parser.
enum SearchEngine {
  /// Bing.
  bing('bing'),

  /// Baidu.
  baidu('baidu'),

  /// Google.
  google('google'),

  /// DuckDuckGo.
  duckduckgo('duckduckgo'),

  /// Brave Search.
  brave('brave'),

  /// Sogou.
  sogou('sogou'),

  /// 360 Search.
  so360('360'),

  /// Yandex.
  yandex('yandex'),

  /// Yahoo Search.
  yahoo('yahoo'),

  /// Mojeek.
  mojeek('mojeek'),

  /// Qwant.
  qwant('qwant'),

  /// Ecosia.
  ecosia('ecosia'),

  /// Startpage.
  startpage('startpage');

  const SearchEngine(this.id);

  /// Identifier used in JSON and benchmark arguments, such as `360`.
  final String id;
}

/// Outcome of one search engine attempt, including skipped requests.
enum SearchStatus {
  /// The engine returned usable candidates before merging and deduplication.
  ok,

  /// The engine explicitly reported no matches.
  noResults,

  /// No candidate passed the query relevance filter.
  lowRelevance,

  /// The engine returned HTTP 429.
  rateLimited,

  /// The engine requested human verification.
  verificationRequired,

  /// The engine returned HTTP 403.
  accessDenied,

  /// The engine does not serve the current region.
  regionUnavailable,

  /// The page requires JavaScript to display results.
  javascriptRequired,

  /// The engine requested a redirect that the client did not follow.
  redirect,

  /// The engine exceeded the remaining time budget for this batch.
  timedOut,

  /// The TLS connection failed.
  tlsError,

  /// An I/O error interrupted the request.
  networkError,

  /// The response had an unexpected HTTP status.
  httpError,

  /// The parser could not identify a supported results page.
  invalidPage,

  /// The response exceeded the transport size limit.
  tooLarge,

  /// The client skipped this engine during its cooldown.
  coolingDown,

  /// The automatic search ended after collecting enough candidates.
  earlyStopped,
}

/// A single result from a search engine. The target page has not been read.
final class SearchResult {
  /// Creates a result with its source engine and snippet.
  const SearchResult({
    required this.title,
    required this.url,
    required this.content,
    required this.engine,
  });

  /// Page title as reported by the engine.
  final String title;

  /// Destination URL. Validate it before making a follow-up request.
  final Uri url;

  /// Result snippet, or an empty string if the engine omitted it.
  final String content;

  /// The search engine that supplied this entry.
  final SearchEngine engine;

  /// Serializes the URL and engine identifier as strings.
  Map<String, Object> toJson() => {
    'title': title,
    'url': url.toString(),
    'content': content,
    'engine': engine.id,
  };
}

/// Diagnostics for a single engine, independent of the merged result list.
final class EngineReport {
  /// Records the outcome and timing for an engine.
  const EngineReport(this.engine, this.status, this.elapsed, {this.httpStatus});

  /// The search engine that supplied this entry.
  final SearchEngine engine;

  /// Whether the search succeeded, failed, or was skipped.
  final SearchStatus status;

  /// Time spent on this attempt, including parsing.
  final Duration elapsed;

  /// HTTP status code, if the transport returned a response.
  final int? httpStatus;
}

/// The merged results and per-engine diagnostics for a query.
final class SearchResponse {
  /// Takes immutable snapshots of both collections.
  SearchResponse(Iterable<SearchResult> results, Iterable<EngineReport> reports)
    : results = List.unmodifiable(results),
      reports = List.unmodifiable(reports);

  /// Ranked, deduplicated matches, possibly empty.
  final List<SearchResult> results;

  /// Outcomes in engine order, including engines skipped during cooldown.
  final List<EngineReport> reports;
}

/// Thrown when the caller cancels a `WebSearch.search` operation.
final class SearchCancelled implements Exception {
  /// Creates a cancellation signal.
  const SearchCancelled();
}
