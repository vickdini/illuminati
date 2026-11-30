import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:illuminati/models/book.dart';
import 'package:illuminati/services/catalog_service.dart';
import 'package:illuminati/services/title_index.dart';

const _maintenance =
    '<html><title>Temporarily Down for Maintenance</title></html>';

const _rdf = '''<?xml version="1.0" encoding="utf-8"?>
<rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#"
  xmlns:dcterms="http://purl.org/dc/terms/"
  xmlns:pgterms="http://www.gutenberg.org/2009/pgterms/"
  xmlns:dcam="http://purl.org/dc/dcam/">
  <pgterms:ebook rdf:about="ebooks/84">
    <dcterms:creator>
      <pgterms:agent rdf:about="2009/agents/61">
        <pgterms:name>Shelley, Mary Wollstonecraft</pgterms:name>
      </pgterms:agent>
    </dcterms:creator>
    <dcterms:language>
      <rdf:Description><rdf:value>en</rdf:value></rdf:Description>
    </dcterms:language>
    <pgterms:downloads>213735</pgterms:downloads>
    <pgterms:marc520>A young scientist creates a living creature. (This is an automatically generated summary.)</pgterms:marc520>
    <dcterms:subject>
      <rdf:Description>
        <dcam:memberOf rdf:resource="http://purl.org/dc/terms/LCSH"/>
        <rdf:value>Science fiction</rdf:value>
      </rdf:Description>
    </dcterms:subject>
    <dcterms:subject>
      <rdf:Description>
        <dcam:memberOf rdf:resource="http://purl.org/dc/terms/LCC"/>
        <rdf:value>PR</rdf:value>
      </rdf:Description>
    </dcterms:subject>
  </pgterms:ebook>
</rdf:RDF>''';

void main() {
  test('maps gutenberg.org files to the same files on the mirrors', () {
    expect(CatalogService.withMirrors(CatalogService.epubUrlFor(84)), [
      'https://www.gutenberg.org/ebooks/84.epub3.images',
      'https://gutenberg.pglaf.org/cache/epub/84/pg84-images-3.epub',
      'https://mirror.csclub.uwaterloo.ca/gutenberg/cache/epub/84/pg84-images-3.epub',
    ]);
    expect(
      CatalogService.withMirrors(CatalogService.coverUrlFor(84))[1],
      'https://gutenberg.pglaf.org/cache/epub/84/pg84.cover.medium.jpg',
    );
    expect(
      CatalogService.mirrorPath('/ebooks/84.epub.noimages'),
      '/cache/epub/84/pg84.epub',
    );
    // Other sites, and pages the mirrors don't have, get no mirrors.
    expect(CatalogService.withMirrors('https://standardebooks.org/x.epub'), [
      'https://standardebooks.org/x.epub',
    ]);
    expect(
      CatalogService.withMirrors(
        'https://www.gutenberg.org/ebooks/search.opds/',
      ),
      hasLength(1),
    );
  });

  test('a 503 from gutenberg.org is reported as Gutenberg being down', () {
    final catalog = CatalogService(
      MockClient((_) async => http.Response(_maintenance, 503)),
    );
    expect(
      catalog.fetch(),
      throwsA(
        isA<CatalogException>().having(
          (e) => e.code,
          'code',
          ErrorCode.gutenbergDown,
        ),
      ),
    );
  });

  test('book details come from a mirror while gutenberg.org is down', () async {
    final asked = <String>[];
    final catalog = CatalogService(
      MockClient((req) async {
        asked.add(req.url.host);
        if (req.url.host == 'www.gutenberg.org') {
          return http.Response(_maintenance, 503);
        }
        return http.Response.bytes(utf8.encode(_rdf), 200);
      }),
    );
    final book = await catalog.details(
      const Book(id: 84, title: 'Frankenstein', authors: []),
    );
    expect(asked, ['www.gutenberg.org', 'gutenberg.pglaf.org']);
    expect(book.summary, 'A young scientist creates a living creature.');
    expect(book.subjects, ['Science fiction']);
    expect(book.languages, ['en']);
    expect(book.downloadCount, 213735);
    expect(book.authors, isNotEmpty);
  });

  test('the offline catalog lists books by language and subject', () {
    final csv = [
      'Text#,Type,Issued,Title,Language,Authors,Subjects,LoCC,Bookshelves',
      '84,Text,1993-10-01,Frankenstein,en,"Shelley, Mary",Science fiction,PR,',
      '11,Text,1994-01-01,Alice,en,"Carroll, Lewis",Fantasy fiction,PR,',
      '2000,Text,1999-12-01,Don Quijote,es,"Cervantes",Spain -- Fiction,PQ,',
      '99,Sound,2000-01-01,An audio book,en,Someone,Fiction,,',
    ].join('\n');
    final index = TitleIndex.forTesting(parseCatalogCsv(csv));

    final (all, next) = index.browse(language: 'en', limit: 1);
    expect(all.map((b) => b.id), [11]); // lowest ebook number first
    expect(next, 1);
    expect(index.browse(language: 'en', offset: 1).$1.map((b) => b.id), [84]);
    expect(index.browse(language: 'en', offset: 1).$2, isNull);
    expect(index.browse(subject: 'science fiction').$1.map((b) => b.id), [84]);
    expect(index.browse(language: 'es').$1.map((b) => b.id), [2000]);
  });

  test('the maintenance message exists in every language', () {
    for (final lang in ['en', 'es', 'fr', 'de', 'it', 'pt']) {
      final arb =
          jsonDecode(File('lib/l10n/app_$lang.arb').readAsStringSync())
              as Map<String, dynamic>;
      expect(arb['errGutenbergDown'], isNotEmpty, reason: lang);
    }
    expect(
      (jsonDecode(File('lib/l10n/app_en.arb').readAsStringSync())
          as Map)['errGutenbergDown'],
      'Project Gutenberg is down for maintenance, try again later',
    );
  });
}
