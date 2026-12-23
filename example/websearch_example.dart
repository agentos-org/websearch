import 'package:websearch/websearch.dart';

Future<void> main() async {
  // This sends a public query to search engines over HTTPS.
  final client = WebSearch();
  final response = await client.search(
    'Dart language variables',
    maxResults: 5,
  );

  for (final hit in response.results) {
    print('${hit.title} (${hit.engine.id})');
    print(hit.url);
    if (hit.content.isNotEmpty) print(hit.content);
    print('');
  }

  // An empty list can also mean the engines were unavailable.
  for (final report in response.reports) {
    final ms = report.elapsed.inMilliseconds;
    print('${report.engine.id}: ${report.status.name} (${ms}ms)');
  }
}
