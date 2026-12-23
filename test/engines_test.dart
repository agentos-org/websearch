import 'dart:convert';

import 'package:test/test.dart';
import 'package:websearch/websearch.dart';

void main() {
  const target = 'https://docs.example.com/dart?a=1';
  final encoded =
      'a1${base64Url.encode(utf8.encode(target)).replaceAll('=', '')}';
  final cases = <SearchEngine, (String, String, String)>{
    SearchEngine.bing: (
      'www.bing.com',
      'q',
      '<li class="b_algo"><h2><a href="https://www.bing.com/ck/a?u=$encoded">Dart</a></h2><p>Docs</p></li>',
    ),
    SearchEngine.baidu: (
      'www.baidu.com',
      'wd',
      '{"feed":{"entry":[{"title":"<em>Dart</em>","url":"$target","abs":"Docs"}]}}',
    ),
    SearchEngine.google: (
      'www.google.com',
      'q',
      '<div class="g"><a href="/url?q=${Uri.encodeQueryComponent(target)}"><h3>Dart</h3></a><div class="VwiC3b">Docs</div></div>',
    ),
    SearchEngine.duckduckgo: (
      'html.duckduckgo.com',
      'q',
      '<div class="result"><a class="result__a" href="//duckduckgo.com/l/?uddg=${Uri.encodeQueryComponent(target)}">Dart</a><a class="result__snippet">Docs</a></div>',
    ),
    SearchEngine.brave: (
      'search.brave.com',
      'q',
      '<div class="snippet"><a href="$target"><div class="title">Dart</div></a><div class="content">Docs</div></div>',
    ),
    SearchEngine.sogou: (
      'www.sogou.com',
      'query',
      '<div class="vrwrap"><h3 class="vr-title"><a href="/link?url=abc">Dart</a></h3><div class="card__summary_123" data-url="$target">Docs</div></div>',
    ),
    SearchEngine.so360: (
      'www.so.com',
      'q',
      '<li class="res-list"><h3 class="res-title"><a href="/link?m=a" data-mdurl="$target">Dart</a></h3><p class="res-desc">Docs</p></li>',
    ),
    SearchEngine.yandex: (
      'yandex.com',
      'text',
      '<li class="serp-item"><div class="Organic"><a class="OrganicTitle-Link" href="$target"><h2>Dart</h2></a><span class="OrganicTextContentSpan">Docs</span></div></li>',
    ),
    SearchEngine.yahoo: (
      'search.yahoo.com',
      'p',
      '<div class="algo-sr"><div class="compTitle"><a href="https://r.search.yahoo.com/a/RU=${Uri.encodeComponent(target)}/RK=2/RS=xx">example<h3>Dart</h3></a></div><div class="compText">Docs</div></div>',
    ),
    SearchEngine.mojeek: (
      'www.mojeek.com',
      'q',
      '<ul class="results-standard"><li><h2><a href="$target">Dart</a></h2><p class="s">Docs</p></li></ul>',
    ),
    SearchEngine.qwant: (
      'www.qwant.com',
      'q',
      '<section><article><h2><a href="$target">Dart</a></h2><p>Docs</p></article></section>',
    ),
    SearchEngine.ecosia: (
      'www.ecosia.org',
      'q',
      '<article class="result"><a class="result-title" href="$target">Dart</a><p class="result-snippet">Docs</p></article>',
    ),
    SearchEngine.startpage: (
      'www.startpage.com',
      'query',
      '<div class="w-gl__result"><a class="w-gl__result-url" href="$target">example</a><h3 class="w-gl__result-title">Dart</h3><p class="w-gl__description">Docs</p></div>',
    ),
  };
  for (final engine in SearchEngine.values) {
    test(
      '${engine.id} sends the exact query and extracts a direct link',
      () async {
        const query = 'Dart 编程 + ?&';
        final (host, param, body) = cases[engine]!;
        final client = WebSearch(
          engines: [engine],
          transport: (uri, language, abort) async {
            expect(uri.host, host);
            expect(uri.scheme, 'https');
            expect(uri.queryParameters[param], query);
            expect(language, 'zh');
            return SearchPage(200, body);
          },
        );
        final response = await client.search(query);
        expect(response.reports.single.status, SearchStatus.ok);
        expect(response.results.single.toJson(), {
          'title': 'Dart',
          'url': target,
          'content': 'Docs',
          'engine': engine.id,
        });
      },
    );
  }

  test('blocked engines return no links and pause subsequent requests', () async {
    for (final (engine, page, status) in [
      (
        SearchEngine.yandex,
        const SearchPage(302, '', location: '/showcaptcha'),
        SearchStatus.verificationRequired,
      ),
      (
        SearchEngine.yahoo,
        const SearchPage(307, '', location: '/_bv/y'),
        SearchStatus.verificationRequired,
      ),
      (
        SearchEngine.mojeek,
        const SearchPage(403, ''),
        SearchStatus.accessDenied,
      ),
      (
        SearchEngine.ecosia,
        const SearchPage(403, ''),
        SearchStatus.accessDenied,
      ),
      (
        SearchEngine.qwant,
        const SearchPage(
          200,
          '<div>Unfortunately we are not yet available in your country.</div>',
        ),
        SearchStatus.regionUnavailable,
      ),
      (
        SearchEngine.startpage,
        const SearchPage(200, '<script id="anubis_challenge"></script>'),
        SearchStatus.verificationRequired,
      ),
    ]) {
      var calls = 0;
      final client = WebSearch(
        engines: [engine],
        transport: (_, _, _) async {
          calls++;
          return page;
        },
      );
      final first = await client.search('Dart');
      expect(first.results, isEmpty);
      expect(first.reports.single.status, status);
      expect(
        (await client.search('Dart')).reports.single.status,
        SearchStatus.coolingDown,
      );
      expect(calls, 1);
    }
  });

  test(
    'Startpage can read embedded organic results without running JS',
    () async {
      final client = WebSearch(
        engines: [SearchEngine.startpage],
        transport: (_, _, _) async => const SearchPage(
          200,
          '<script>React.createElement(UIStartpage.AppSerpWeb, '
          '{"render":{"presenter":{"regions":{"mainline":['
          '{"display_type":"ads","results":[{"title":"Dart","clickUrl":"https://ads.example.com"}]},'
          '{"display_type":"web-google","results":[{"title":"<b>Dart</b>",'
          '"clickUrl":"$target","description":"<em>Docs</em>"}]}]}}}})</script>'
          '<div id="sponsored"><div class="result"><a class="result-link" href="https://ad.example.org">Dart</a></div></div>',
        ),
      );
      final hit = (await client.search('Dart')).results.single;
      expect(hit.url.toString(), target);
      expect(hit.title, 'Dart');
      expect(hit.content, 'Docs');
    },
  );

  test('does not surface ads, relative navigation or unsafe links', () async {
    final client = WebSearch(
      engines: [SearchEngine.duckduckgo],
      transport: (_, _, _) async => SearchPage(
        200,
        '<div class="result result--ad"><a class="result__a" href="https://ad.example.com">Dart</a></div>'
        '${[target, 'javascript:alert(1)', '/internal', 'https://127.0.0.1', 'https://user@private.test', 'http://example.org'].map((url) => '<div class="result"><a class="result__a" href="$url">Dart</a></div>').join()}',
      ),
    );
    expect((await client.search('Dart')).results.single.url.toString(), target);
  });
}
