import 'package:test/test.dart';
import 'package:websearch/src/ranking.dart';
import 'package:websearch/websearch.dart';

SearchResult doc(
  String address, {
  SearchEngine engine = SearchEngine.bing,
  String title = 'Dart',
  String content = '',
}) => SearchResult(
  title: title,
  content: content,
  url: Uri.parse('https://$address'),
  engine: engine,
);

void main() {
  test('shared results do not outweigh independent sources', () {
    final first = doc('one.example/1');
    final second = doc('two.example/2');
    final ranked = rank(
      [
        [first, second],
        [doc('one.example/1', engine: SearchEngine.duckduckgo)],
        [doc('two.example/2', engine: SearchEngine.mojeek)],
      ],
      queryTerms('Dart'),
      5,
    );
    expect(ranked.first.url, second.url);
    expect(ranked, hasLength(2));
  });

  test('strip only tracking data for comparison, keep original deep links', () {
    final first = doc('one.example/1/?b=2&UTM_medium=test&a=1#where');
    final second = doc('one.example/1?a=1&b=2&yclid=test');
    final third = doc('one.example/1?a=2&b=2');
    expect(
      rank(
        [
          [first, second, third],
        ],
        queryTerms('Dart'),
        5,
      ),
      [first, third],
    );
  });

  test('near-duplicate headlines collapse without merging version numbers', () {
    final first = doc('one.example/', title: 'Dart 3 release announcement');
    final copy = doc(
      'two.example/',
      title: 'Dart 3 release announcement | ABC',
    );
    final other = doc('three.example/', title: 'Dart 3 release announcement 2');
    expect(
      rank(
        [
          [first, copy, other],
        ],
        queryTerms('Dart'),
        5,
      ),
      [first, other],
    );
    final zh = doc('one.example/a', title: '北京大学图书馆');
    final mirror = doc('www.one.example/b', title: '北京大学图书馆');
    expect(
      rank(
        [
          [zh, mirror],
        ],
        queryTerms('北京大学'),
        5,
      ),
      [zh],
    );
  });

  test(
    'first five diversify hosts, then recover high-scoring links in order',
    () {
      final hits = [
        for (var i = 0; i < 4; i++) doc('same.example/$i'),
        for (var i = 0; i < 4; i++) doc('different$i.example/'),
      ];
      final terms = queryTerms('Dart');
      final ranked = rank([hits], terms, 8);
      expect(ranked, [
        hits[0],
        hits[1],
        hits[4],
        hits[5],
        hits[6],
        hits[2],
        hits[3],
        hits[7],
      ]);
      expect(rank([hits], terms, 5), ranked.take(5));
    },
  );

  test('language, domain and official title break equal-rank ties', () {
    final other = doc('other.example/', title: 'Dart 开发');
    final english = doc('guide.example/', title: 'Dart language');
    final official = doc('dart.example/', title: 'Dart official');
    expect(
      rank(
        [
          [other],
          [english],
          [official],
        ],
        queryTerms('Dart'),
        5,
      ),
      [official, english, other],
    );
  });

  test('only freshness requests boost the current year', () {
    final old = doc('old.example/', title: 'Dart release 2021');
    final recent = doc('new.example/', title: 'Dart release 2026');
    List<SearchResult> forQuery(String q) => rank(
      [
        [old],
        [recent],
      ],
      queryTerms(q),
      5,
      now: DateTime(2026),
    );
    expect(forQuery('Dart latest release').first, recent);
    expect(forQuery('Dart release').first, old);
    expect(forQuery('Dart latest release 2021').first, old);
  });
}
