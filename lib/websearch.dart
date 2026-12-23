/// Multi-engine search for native Dart and Flutter apps.
///
/// Use [WebSearch.search] to retrieve ranked [SearchResult] entries and
/// [EngineReport] diagnostics. Queries are sent to public search engines.
/// The built-in transport does not open the returned links.
library;

export 'src/models.dart';
export 'src/search.dart' show WebSearch;
export 'src/transport.dart' show SearchPage, SearchTransport;
