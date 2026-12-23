import 'dart:async';
import 'dart:io';

import 'package:test/test.dart';
import 'package:websearch/websearch.dart';

String hit(String path, [String title = 'Dart']) =>
    '<li class="b_algo"><h2><a href="https://example.org/$path">$title</a></h2></li>';

void main() {
  test(
    'a single good hit avoids disclosing a query to a third source',
    () async {
      final hosts = <String>[];
      final client = WebSearch(
        transport: (uri, language, _) async {
          hosts.add(uri.host);
          if (uri.host != 'www.so.com') return const SearchPage(503, '');
          return const SearchPage(
            200,
            '<li class="res-list"><h3 class="res-title"><a href="https://example.org/guide">上海博物馆</a></h3></li>',
          );
        },
      );
      final response = await client.search('上海博物馆 开放时间');
      expect(hosts, unorderedEquals(['www.so.com', 'html.duckduckgo.com']));
      expect(response.results.single.title, '上海博物馆');
    },
  );

  test(
    'only falls back after both sources fail and selects by language',
    () async {
      for (final (query, host) in [
        ('Dart', 'www.bing.com'),
        ('北京大学', 'www.sogou.com'),
      ]) {
        final client = WebSearch(
          transport: (uri, _, _) async {
            if (uri.host != host) return const SearchPage(503, '');
            return SearchPage(
              200,
              host == 'www.bing.com' ? hit('docs') : '<div class="rb"><h3 class="pt"><a href="https://example.org/">北京大学官网</a></h3></div>',
            );
          },
        );
        final response = await client.search(query);
        expect(response.reports, hasLength(4));
        expect(response.reports.last.engine, SearchEngine.yandex);
        expect(response.results.single.title, contains(query));
      }
    },
  );

  test('explicit selection never exceeds six requests at once', () async {
    var active = 0;
    var peak = 0;
    final engines = [...SearchEngine.values, SearchEngine.yahoo];
    final client = WebSearch(
      engines: engines,
      transport: (_, _, _) async {
        active++;
        if (peak < active) peak = active;
        await Future<void>.delayed(const Duration(milliseconds: 10));
        active--;
        return const SearchPage(503, '');
      },
    );
    final response = await client.search('Dart');
    expect(peak, 6);
    expect(response.reports.map((r) => r.engine), SearchEngine.values);
  });

  test(
    'empty batches expand up to six and repeated failures cool down',
    () async {
      var calls = 0;
      final client = WebSearch(
        transport: (_, _, _) async {
          calls++;
          return const SearchPage(503, '');
        },
      );
      for (var i = 0; i < 3; i++) {
        final response = await client.search('Dart');
        expect(response.reports.map((r) => r.engine), [
          SearchEngine.duckduckgo,
          SearchEngine.so360,
          SearchEngine.bing,
          SearchEngine.yandex,
          SearchEngine.mojeek,
          SearchEngine.yahoo,
        ]);
      }
      final paused = await client.search('Dart');
      expect(
        paused.reports.map((r) => r.status),
        everyElement(SearchStatus.coolingDown),
      );
      expect(calls, 18);
    },
  );

  test('slow primaries are aborted once two engines have ten distinct hits', () async {
    final aborted = <String>[];
    final client = WebSearch(
      transport: (uri, _, abort) async {
        if (uri.host == 'www.bing.com' || uri.host == 'yandex.com') {
          final html = List.generate(
            5,
            (i) => uri.host == 'www.bing.com'
                ? '<li class="b_algo"><h2><a href="https://bing$i.example.com">Dart $i</a></h2></li>'
                : '<li class="serp-item"><h2><a href="https://y$i.example.com">Dart $i</a></h2></li>',
          ).join();
          return SearchPage(200, html);
        }
        await abort;
        aborted.add(uri.host);
        return const SearchPage(503, '');
      },
    );
    final response = await client.search('Dart', maxResults: 10);
    await Future<void>.delayed(Duration.zero);
    expect(response.results, hasLength(10));
    expect(response.reports.map((r) => r.status), [
      SearchStatus.earlyStopped,
      SearchStatus.earlyStopped,
      SearchStatus.ok,
      SearchStatus.ok,
    ]);
    expect(aborted, unorderedEquals(['html.duckduckgo.com', 'www.so.com']));
  });

  test('a short total deadline prevents launching more batches', () async {
    var started = 0;
    final client = WebSearch(
      timeout: const Duration(milliseconds: 80),
      transport: (_, _, abort) async {
        started++;
        await abort;
        return const SearchPage(200, '');
      },
    );
    final response = await client.search('Dart');
    expect(started, 2);
    expect(
      response.reports.map((r) => r.status),
      everyElement(SearchStatus.timedOut),
    );
  });

  test('one incidental word in a long query is not a useful match', () async {
    final client = WebSearch(
      engines: [SearchEngine.bing],
      transport: (_, _, _) async => SearchPage(200, hit('other', '计算机的时间复杂度')),
    );
    final response = await client.search('上海博物馆 开放时间');
    expect(response.results, isEmpty);
    expect(response.reports.single.status, SearchStatus.lowRelevance);
  });

  test(
    'distinguishes no matches, challenge, script-only and failed responses',
    () async {
      for (final (page, status) in [
        (
          const SearchPage(200, '<div class="b_no">No results</div>'),
          SearchStatus.noResults,
        ),
        (
          const SearchPage(302, '', location: '/captcha/'),
          SearchStatus.verificationRequired,
        ),
        (const SearchPage(202, ''), SearchStatus.verificationRequired),
        (
          const SearchPage(200, '<form action="captcha"></form>'),
          SearchStatus.verificationRequired,
        ),
        (
          const SearchPage(200, '/httpservice/retry/enablejs'),
          SearchStatus.javascriptRequired,
        ),
        (
          const SearchPage(302, '', location: 'https://example.org'),
          SearchStatus.redirect,
        ),
        (const SearchPage(429, ''), SearchStatus.rateLimited),
        (const SearchPage(503, ''), SearchStatus.httpError),
        (
          const SearchPage(200, '<h1>layout changed</h1>'),
          SearchStatus.invalidPage,
        ),
        (SearchPage(200, hit('test', 'Unrelated')), SearchStatus.lowRelevance),
      ]) {
        final client = WebSearch(
          engines: [SearchEngine.bing],
          transport: (_, _, _) async => page,
        );
        final result = await client.search('Dart');
        expect(result.reports.single.status, status, reason: page.body);
        expect(result.results, isEmpty);
      }
    },
  );

  test(
    'deduplicates tracking variants, combines rank and respects limits',
    () async {
      final client = WebSearch(
        engines: [SearchEngine.bing, SearchEngine.google],
        transport: (uri, _, _) async {
          if (uri.host == 'www.bing.com') {
            return SearchPage(
              200,
              hit('a') + hit('b?utm_source=bing') + hit('c'),
            );
          }
          return const SearchPage(
            200,
            '<div class="g"><a href="https://example.org/b"><h3>Dart</h3></a></div>',
          );
        },
      );
      final response = await client.search('Dart', maxResults: 2);
      expect(response.results.map((h) => h.url.path), ['/b', '/a']);
    },
  );

  test(
    'a throttled source cools down; other engines still return results',
    () async {
      var requests = 0;
      final client = WebSearch(
        engines: [SearchEngine.brave, SearchEngine.bing],
        transport: (uri, _, _) async {
          if (uri.host == 'www.bing.com') return SearchPage(200, hit('docs'));
          requests++;
          return const SearchPage(429, '');
        },
      );
      expect((await client.search('Dart')).results.single.title, 'Dart');
      expect(
        (await client.search('Dart')).reports.first.status,
        SearchStatus.coolingDown,
      );
      expect(requests, 1);
    },
  );

  test('network and TLS failures do not erase other responses', () async {
    final result = await WebSearch(
      engines: [SearchEngine.google, SearchEngine.baidu, SearchEngine.bing],
      transport: (uri, _, _) async {
        if (uri.host.contains('google')) throw const SocketException('offline');
        if (uri.host.contains('baidu')) throw HandshakeException();
        return SearchPage(200, hit('docs'));
      },
    ).search('Dart');
    expect(result.reports.map((r) => r.status), [
      SearchStatus.networkError,
      SearchStatus.tlsError,
      SearchStatus.ok,
    ]);
  });

  test('deadline aborts the transport', () async {
    final stopped = Completer<void>();
    final client = WebSearch(
      engines: [SearchEngine.bing],
      timeout: const Duration(milliseconds: 50),
      transport: (_, _, abort) async {
        await abort;
        stopped.complete();
        return SearchPage(200, hit('late'));
      },
    );
    expect(
      (await client.search('Dart')).reports.single.status,
      SearchStatus.timedOut,
    );
    await stopped.future;
  });

  test('cancellation stops active searches and prevents fallback', () async {
    final cancel = Completer<void>();
    var starts = 0;
    final client = WebSearch(
      transport: (_, _, abort) async {
        starts++;
        await abort;
        return SearchPage(200, hit('late'));
      },
    );
    final result = client.search('Dart', whenCancelled: cancel.future);
    cancel.complete();
    await expectLater(result, throwsA(isA<SearchCancelled>()));
    expect(starts, 2);
  });

  test('invalid requests never reach the transport', () async {
    final client = WebSearch(transport: (_, _, _) => fail('network'));
    await expectLater(client.search('   '), throwsArgumentError);
    await expectLater(client.search('dart', maxResults: 11), throwsRangeError);
    await expectLater(client.search('dart', maxResults: 0), throwsRangeError);
  });
}
