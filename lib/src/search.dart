import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'engines.dart';
import 'models.dart';
import 'ranking.dart';
import 'transport.dart';

typedef _Attempt = ({EngineReport report, List<SearchResult> hits});

/// Searches public websites and merges results from multiple engines.
///
/// Reuse a client to respect engine cooldowns across queries. The client
/// does not persist search history or account cookies.
final class WebSearch {
  /// Creates a client with a shared [timeout] and a replaceable [transport].
  ///
  /// By default, searches start with DuckDuckGo and 360. The client can
  /// send the query to two more pairs of engines if results are missing or
  /// slow. Set [engines] to restrict which sites receive the query.
  ///
  /// Throws [ArgumentError] for an empty engine list or nonpositive timeout.
  WebSearch({
    Iterable<SearchEngine>? engines,
    this.timeout = const Duration(seconds: 8),
    this.transport = fetchPage,
  }) : _configured = engines?.toSet().toList() {
    if (_configured?.isEmpty == true) {
      throw ArgumentError('Select at least one engine');
    }
    if (timeout <= Duration.zero) throw ArgumentError.value(timeout, 'timeout');
  }

  final List<SearchEngine>? _configured;

  /// Time available to all engines together, eight seconds by default.
  final Duration timeout;

  /// The request handler used for each engine, configurable for tests.
  final SearchTransport transport;
  final _until = <SearchEngine, DateTime>{};

  final _failures = <SearchEngine, int>{};
  static const _engineTimeout = Duration(seconds: 4);
  static const _expandAfter = Duration(milliseconds: 1500);

  static List<SearchEngine> _defaults(bool chinese) => [
    SearchEngine.duckduckgo,
    SearchEngine.so360,
    chinese ? SearchEngine.sogou : SearchEngine.bing,
    SearchEngine.yandex,
    SearchEngine.mojeek,
    SearchEngine.yahoo,
  ];

  /// Searches for [query] and returns up to [maxResults] ranked links.
  ///
  /// An empty list can indicate a failure. Inspect [SearchResponse.reports]
  /// for per-engine details. Explicit engine lists are tried in batches of
  /// up to six, subject to the shared [timeout].
  ///
  /// Throws [ArgumentError] if the trimmed query has fewer than 1 or more
  /// than 512 Unicode code points, or [RangeError] if [maxResults] is
  /// outside 1–10. Completing [whenCancelled] stops pending requests and
  /// causes the search to throw [SearchCancelled].
  Future<SearchResponse> search(
    String query, {
    int maxResults = 5,
    Future<void>? whenCancelled,
  }) async {
    query = query.trim();
    if (query.isEmpty || query.runes.length > 512) {
      throw ArgumentError('Expected a query of 1 to 512 characters');
    }
    RangeError.checkValueInInterval(maxResults, 1, 10, 'maxResults');
    final zh = RegExp(r'[\u3400-\u9fff]').hasMatch(query);
    final engines = _configured ?? _defaults(zh);
    final terms = queryTerms(query);
    final automatic = _configured == null;
    final attempts = <SearchEngine, _Attempt>{};
    final pending = <SearchEngine, Future<_Attempt>>{};
    final started = <SearchEngine, Duration>{};
    final clock = Stopwatch()..start();
    final stop = Completer<void>();
    void cancel() {
      if (!stop.isCompleted) stop.complete();
    }

    if (whenCancelled != null) unawaited(whenCancelled.then((_) => cancel()));

    var next = 0;
    var expandAt = Duration.zero;
    void launch() {
      final batch = engines.skip(next).take(automatic ? 2 : 6);
      for (final engine in batch) {
        final remaining = timeout - clock.elapsed;
        if (remaining <= Duration.zero) break;
        started[engine] = clock.elapsed;
        pending[engine] = _one(
          engine,
          query,
          zh ? 'zh' : 'en',
          terms,
          remaining < _engineTimeout ? remaining : _engineTimeout,
          stop.future,
        );
        next++;
      }
      expandAt = clock.elapsed + _expandAfter;
    }

    Iterable<_Attempt> ordered() => engines.map((e) => attempts[e]).nonNulls;
    var candidates = <SearchResult>[];
    try {
      while (true) {
        if (stop.isCompleted) throw const SearchCancelled();
        final canLaunch =
            next < engines.length &&
            clock.elapsed < timeout &&
            (!automatic || candidates.isEmpty);
        if (pending.isEmpty) {
          if (!canLaunch) break;
          launch();
          if (pending.isEmpty) break;
        }
        // When all current sources are slow, overlap the next pair. Don't
        // send more queries just because a page contains fewer than five hits.
        final expand = automatic && canLaunch && next < engines.length;
        if (expand && clock.elapsed >= expandAt) {
          launch();
          continue;
        }
        final completed = Future.any<_Attempt?>(pending.values);
        final attempt = expand
            ? await completed.timeout(
                expandAt - clock.elapsed,
                onTimeout: () => null,
              )
            : await completed;
        if (attempt == null) continue;
        final engine = attempt.report.engine;
        pending.remove(engine);
        attempts[engine] = attempt;
        _updateHealth(attempt.report);
        if (!automatic) continue;
        candidates = rank(ordered().map((a) => a.hits), terms, 10);
        if (candidates.length == 10 &&
            attempts.values.where((a) => a.hits.isNotEmpty).length >= 2) {
          break;
        }
      }
      if (stop.isCompleted) throw const SearchCancelled();
      final results = automatic
          ? candidates.take(maxResults)
          : rank(ordered().map((a) => a.hits), terms, maxResults);
      return SearchResponse(results, [
        for (final engine in started.keys)
          attempts[engine]?.report ??
              EngineReport(
                engine,
                SearchStatus.earlyStopped,
                clock.elapsed - started[engine]!,
              ),
      ]);
    } finally {
      cancel();
    }
  }

  void _pause(SearchEngine engine, Duration delay) {
    final until = DateTime.now().add(delay);
    if (_until[engine]?.isAfter(until) != true) _until[engine] = until;
  }

  void _updateHealth(EngineReport report) {
    final engine = report.engine;
    switch (report.status) {
      case SearchStatus.ok:
      case SearchStatus.noResults:
        _failures.remove(engine);
      case SearchStatus.timedOut:
      case SearchStatus.networkError:
      case SearchStatus.tlsError:
      case SearchStatus.httpError:
      case SearchStatus.javascriptRequired:
      case SearchStatus.invalidPage:
      case SearchStatus.lowRelevance:
        final failures = (_failures[engine] ?? 0) + 1;
        if (failures >= 3) {
          _pause(engine, const Duration(minutes: 1));
          _failures.remove(engine);
        } else {
          _failures[engine] = failures;
        }
      default:
        break;
    }
  }

  Future<_Attempt> _one(
    SearchEngine engine,
    String query,
    String language,
    Set<String> terms,
    Duration budget,
    Future<void> cancelled,
  ) async {
    final timer = Stopwatch()..start();
    int? code;
    _Attempt report(
      SearchStatus status, [
      List<SearchResult> hits = const [],
    ]) => (
      report: EngineReport(engine, status, timer.elapsed, httpStatus: code),
      hits: hits,
    );
    if (_until[engine]?.isAfter(DateTime.now()) == true) {
      return report(SearchStatus.coolingDown);
    }
    final abort = Completer<void>();
    Future<ParsedPage> run() async {
      final page = await transport(
        endpoint(engine, query, language),
        language,
        abort.future,
      );
      if (abort.isCompleted) throw const SearchCancelled();
      code = page.status;
      final parsed = await _parseAsync(engine, page);
      if (!abort.isCompleted &&
          (parsed.status == SearchStatus.rateLimited ||
              parsed.status == SearchStatus.accessDenied ||
              parsed.status == SearchStatus.regionUnavailable ||
              parsed.status == SearchStatus.verificationRequired)) {
        const minimum = Duration(minutes: 5);
        final delay = page.retryAfter ?? minimum;
        _pause(engine, delay > minimum ? delay : minimum);
      }
      return parsed;
    }

    try {
      final parsed = await Future.any<ParsedPage>([
        run(),
        cancelled.then<ParsedPage>((_) => throw const SearchCancelled()),
      ]).timeout(budget);
      if (parsed.results.isNotEmpty &&
          !parsed.results.any((r) => coverage(r, terms) > 0)) {
        return report(SearchStatus.lowRelevance);
      }
      return report(parsed.status, parsed.results);
    } on TimeoutException {
      return report(SearchStatus.timedOut);
    } on TlsException {
      return report(SearchStatus.tlsError);
    } on IOException {
      return report(SearchStatus.networkError);
    } on FormatException {
      return report(SearchStatus.invalidPage);
    } on SearchStatus catch (status) {
      return report(status);
    } finally {
      abort.complete();
    }
  }
}

// Keep HTML parsing off the Flutter UI isolate. Capture only the page and enum.
Future<ParsedPage> _parseAsync(SearchEngine engine, SearchPage page) =>
    Isolate.run(() => parsePage(engine, page));
