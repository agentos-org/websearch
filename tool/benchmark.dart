// Opt-in network benchmark. Uses only the fixed public queries below.
// Each response is recorded for manual review, with no credentials or cookies.
import 'dart:convert';
import 'dart:io';

import 'package:websearch/websearch.dart';

const examples = [
  ('zh', '上海博物馆 开放时间', ['shanghaimuseum.net', 'shanghaimuseum.cn']),
  ('en', 'Dart language variables', ['dart.dev']),
  ('zh', '故宫博物院 门票预约', ['dpm.org.cn']),
  ('en', 'Python json module documentation', ['python.org']),
  ('zh', '中国铁路12306 官网', ['12306.cn']),
  ('en', 'NASA Hubble Space Telescope', ['nasa.gov']),
  ('zh', '北京大学 图书馆', ['lib.pku.edu.cn']),
  ('en', 'Flutter installation guide', ['flutter.dev']),
];

// Separate from the navigational queries used to choose the default engines.
// Grade topic relevance by reading the titles and snippets, not a domain list.
const topics = [
  ('zh', '如何给 PDF 添加页码', <String>[]),
  ('en', 'how to center a div using CSS grid', <String>[]),
  ('zh', '西红柿炒鸡蛋 家常做法', <String>[]),
  ('en', 'why does the moon have phases', <String>[]),
  ('zh', '杭州西湖 骑行路线', <String>[]),
  ('en', 'how to freeze rows in Excel', <String>[]),
];

Future<void> main(List<String> args) async {
  if (args.isEmpty || args.first != '--live') {
    stderr.writeln(
      'Run dart run tool/benchmark.dart --live [--topics] [--english-first] [auto|engine-id ...].',
    );
    exitCode = 64;
    return;
  }
  final selected = args.skip(1).toSet();
  final queries = selected.remove('--topics') ? topics : examples;
  final englishFirst = selected.remove('--english-first');
  final clients = <String, WebSearch>{
    for (final engine in SearchEngine.values)
      if (selected.isEmpty || selected.contains(engine.id))
        engine.id: WebSearch(engines: [engine]),
    if (selected.contains('auto')) 'auto': WebSearch(),
  };
  if (clients.isEmpty) throw ArgumentError('No matching engine');
  for (int n = 0; n < queries.length; n++) {
    final index = englishFirst ? n ^ 1 : n;
    final (language, query, domains) = queries[index];
    if (n != 0) await Future<void>.delayed(const Duration(seconds: 5));
    for (int i = 0; i < clients.length; i += 3) {
      await Future.wait(
        clients.entries.skip(i).take(3).map((entry) async {
          final watch = Stopwatch()..start();
          final response = await entry.value.search(query);
          final hits = response.results;
          final rank = hits.indexWhere(
            (hit) => domains.any(
              (domain) =>
                  hit.url.host == domain || hit.url.host.endsWith('.$domain'),
            ),
          );
          stdout.writeln(
            jsonEncode({
              'case': index + 1,
              'lang': language,
              'engine': entry.key,
              'ms': watch.elapsedMilliseconds,
              'status': {
                for (final report in response.reports)
                  report.engine.id: report.status.name,
              },
              'http': {
                for (final report in response.reports)
                  report.engine.id: report.httpStatus,
              },
              if (domains.isNotEmpty)
                'officialRank': rank < 0 ? null : rank + 1,
              'hits': hits.map((hit) => hit.toJson()).toList(),
            }),
          );
        }),
      );
    }
  }
}
