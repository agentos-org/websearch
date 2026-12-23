// Run only with --live. Queries and reference domains are fixed in benchmark.dart.
import 'dart:convert';
import 'dart:io';

import 'package:websearch/src/transport.dart' show fetchPage;
import 'package:websearch/websearch.dart';

import 'benchmark.dart' show examples, topics;

Future<void> main(List<String> args) async {
  if (!args.contains('--live')) {
    stderr.writeln('Usage: dart run tool/compare.dart --live [--auto]');
    exitCode = 64;
    return;
  }
  final auto = args.contains('--auto');
  final cases = [...examples, ...topics];
  const widths = [2, 4, 6];
  // Do not make another request to a blocked site in another trial.
  final paused = <SearchEngine>{};
  var bytes = 0;
  var sent = 0;
  Future<SearchPage> measure(Uri uri, String lang, Future<void> abort) {
    sent++;
    return fetchPage(uri, lang, abort, onBodyBytes: (count) => bytes += count);
  }

  final adaptive = WebSearch(transport: measure);
  for (var round = 0; round < (auto ? 1 : widths.length); round++) {
    for (final (index, item) in cases.indexed) {
      if (round != 0 || index != 0) {
        await Future<void>.delayed(const Duration(seconds: 4));
      }
      final (lang, query, domains) = item;
      final width = widths[(index + round) % widths.length];
      final requested = [
        SearchEngine.duckduckgo,
        SearchEngine.so360,
        lang == 'zh' ? SearchEngine.sogou : SearchEngine.bing,
        SearchEngine.yandex,
        SearchEngine.mojeek,
        SearchEngine.yahoo,
      ].take(width);
      final active = requested.where((e) => !paused.contains(e)).toList();
      bytes = 0;
      sent = 0;
      final watch = Stopwatch()..start();
      final client = auto
          ? adaptive
          : active.isEmpty
          ? null
          : WebSearch(
              engines: active,
              timeout: const Duration(seconds: 4),
              transport: measure,
            );
      final result = await client?.search(query) ?? SearchResponse([], []);
      watch.stop();
      final rank = result.results.indexWhere(
        (r) =>
            domains.any((d) => r.url.host == d || r.url.host.endsWith('.$d')),
      );
      stdout.writeln(
        jsonEncode({
          'case': index + 1,
          'lang': lang,
          'width': auto ? 'auto' : width,
          'ms': watch.elapsedMilliseconds,
          'bytes': bytes,
          'sent': sent,
          'status': {
            if (!auto)
              for (final e in requested.where(paused.contains)) e.id: 'paused',
            for (final r in result.reports) r.engine.id: r.status.name,
          },
          if (domains.isNotEmpty) 'officialRank': rank < 0 ? null : rank + 1,
          'hits': result.results.map((r) => r.toJson()).toList(),
        }),
      );
      for (final r in result.reports) {
        if (const {
          SearchStatus.verificationRequired,
          SearchStatus.rateLimited,
          SearchStatus.accessDenied,
          SearchStatus.regionUnavailable,
        }.contains(r.status)) {
          paused.add(r.engine);
        }
      }
    }
  }
}
