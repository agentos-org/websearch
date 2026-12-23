import 'engines.dart';
import 'models.dart';

/// Use rough lexical coverage to reject a page of entirely unrelated results.
/// Never replace an engine's phrase/semantic matching with exact matching.
Set<String> queryTerms(String query) {
  final terms = <String>{};
  for (final m in RegExp(
    r'[\u3400-\u9fff]+|[a-z0-9]+',
  ).allMatches(query.toLowerCase())) {
    final word = m[0]!;
    if (word.length > 1 && word.codeUnitAt(0) >= 0x3400) {
      for (int i = 0; i < word.length - 1; i++) {
        terms.add(word.substring(i, i + 2));
      }
    } else if (!const {
      'a',
      'of',
      'the',
      'for',
      'to',
      'in',
      'on',
      'and',
      'is',
      'how',
      'what',
    }.contains(word)) {
      terms.add(word);
    }
  }
  return terms;
}

double coverage(SearchResult hit, Set<String> terms) {
  if (terms.isEmpty) return 1;
  final text = '${hit.title} ${hit.content} ${hit.url.host}'.toLowerCase();
  final matches = terms.where(text.contains).length;
  // A single common fragment such as 时间 can otherwise match unrelated
  // pages. Allow partial matches on long natural-language questions.
  if (terms.length >= 4 && matches < 2) return 0;
  return matches / terms.length;
}

// Treat DuckDuckGo and Bing as one vote for a URL. They can share
// traditional link results. Keep the strongest contribution in each group.
SearchEngine _family(SearchEngine engine) =>
    engine == SearchEngine.duckduckgo ? SearchEngine.bing : engine;

final _han = RegExp(r'[\u3400-\u9fff]');
final _official = RegExp(r'\bofficial\b|官方网站|官网', caseSensitive: false);
final _year = RegExp(r'(?:^|[^\d])(20\d{2})(?!\d)');

double _quality(SearchResult hit, Set<String> terms, int year) {
  final match = coverage(hit, terms);
  if (match == 0) return 0;
  final title = hit.title.toLowerCase();
  final labels = hit.url.host.split('.');
  final direct = terms.any((t) => t.length >= 3 && labels.contains(t));
  final titleMatch = terms.isEmpty
      ? 0
      : terms.where(title.contains).length / terms.length;
  var score = 0.5 + match + 0.25 * titleMatch;
  if (direct) score += 0.25;
  if (_official.hasMatch(title)) score += 0.10;
  if (terms.any(_han.hasMatch) == _han.hasMatch(title)) score += 0.15;
  // Years in a title are only hints. Do not demote historical queries.
  if (terms.any(
        const {'latest', 'current', 'recent', '最新', '近期', '今年'}.contains,
      ) &&
      !terms.any(_year.hasMatch)) {
    final dated = int.tryParse(_year.firstMatch(title)?[1] ?? '');
    if (dated != null) {
      if (dated == year) score += 0.25;
      if (dated < year - 1) score -= 0.2;
    }
  }
  return score;
}

final class _Candidate {
  _Candidate(this.hit, this.quality, this.order);
  SearchResult hit;
  double quality;
  final int order;
  final votes = <SearchEngine, double>{};
  double get score => votes.values.fold(0.0, (sum, vote) => sum + vote);
}

// Ignore punctuation and small site-name suffixes on long titles. Different
// version numbers and short headings such as "Installation" remain distinct.
String _titleKey(String title) =>
    title.toLowerCase().replaceAll(RegExp(r'[^\p{L}\p{N}]', unicode: true), '');

bool _similar(String a, String b) {
  if (a.length < 12 || b.length < 12) return false;
  if (a == b) return true;
  final (shorter, longer) = a.length < b.length ? (a, b) : (b, a);
  return shorter.length >= longer.length * 0.85 &&
      longer.startsWith(shorter) &&
      !RegExp(r'\d').hasMatch(longer.substring(shorter.length));
}

List<SearchResult> rank(
  Iterable<List<SearchResult>> lists,
  Set<String> terms,
  int limit, {
  DateTime? now,
}) {
  final year = (now ?? DateTime.now()).year;
  final pages = <String, _Candidate>{};
  for (final list in lists) {
    for (final (index, hit) in list.indexed) {
      final quality = _quality(hit, terms, year);
      if (quality == 0) continue;
      final key = canonical(hit.url);
      final page = pages.putIfAbsent(
        key,
        () => _Candidate(hit, quality, pages.length),
      );
      final family = _family(hit.engine);
      final vote = quality / (6 + index);
      if (vote > (page.votes[family] ?? 0)) page.votes[family] = vote;
      if (quality > page.quality ||
          (quality == page.quality &&
              hit.content.length > page.hit.content.length)) {
        page.hit = hit;
        page.quality = quality;
      }
    }
  }
  final sorted = pages.values.toList()
    ..sort((a, b) {
      final byScore = b.score.compareTo(a.score);
      return byScore == 0 ? a.order.compareTo(b.order) : byScore;
    });
  final results = <SearchResult>[];
  final hosts = <String, int>{};
  final titles = <String>[];
  final siteTitles = <(String, String)>{};
  // Select the diverse first page before filling positions 6–10 in the
  // original score order. Short, generic headings need a matching host too.
  for (final diverse in [true, false]) {
    final target = diverse && limit > 5 ? 5 : limit;
    for (final page in sorted) {
      final hit = page.hit;
      final host = hit.url.host.replaceFirst(RegExp(r'^www\.'), '');
      if (diverse && (hosts[host] ?? 0) >= 2) continue;
      if (!diverse && results.contains(hit)) continue;
      final title = _titleKey(hit.title);
      if (titles.any((t) => _similar(title, t))) continue;
      if ((title.length >= 8 || (title.length >= 4 && _han.hasMatch(title))) &&
          !siteTitles.add((host, title))) {
        continue;
      }
      results.add(hit);
      titles.add(title);
      hosts[host] = (hosts[host] ?? 0) + 1;
      if (results.length == target) break;
    }
    if (results.length == limit || results.length < 5) break;
  }
  return results;
}
