import 'package:flutter_test/flutter_test.dart';
import 'package:manymath/src/latex_document.dart';
import 'package:manymath/src/templates.dart';

void main() {
  test(
    'starter templates have unique names and renderable document bodies',
    () {
      expect(
        documentTemplates.map((template) => template.name).toSet(),
        hasLength(documentTemplates.length),
      );
      for (final template in documentTemplates) {
        expect(
          template.source,
          contains(r'\begin{document}'),
          reason: template.name,
        );
        expect(
          template.source,
          contains(r'\end{document}'),
          reason: template.name,
        );
        expect(
          parseLatexDocument(template.source),
          isNotEmpty,
          reason: template.name,
        );
      }
    },
  );

  test('templates carry the preamble pdflatex needs to compile them as '
      'exported', () {
    for (final template in documentTemplates) {
      final preamble = template.source.substring(
        0,
        template.source.indexOf(r'\begin{document}'),
      );
      expect(
        preamble.trimLeft(),
        startsWith(r'\documentclass{article}'),
        reason: template.name,
      );
      // align and \implies come from amsmath.
      expect(
        preamble,
        contains(r'\usepackage{amsmath}'),
        reason: template.name,
      );
    }
  });

  test('the preamble does not change what the preview shows', () {
    for (final template in documentTemplates) {
      final body = template.source.substring(
        template.source.indexOf(r'\title{'),
      );
      expect(
        parseLatexDocument(template.source).map((b) => b.runtimeType),
        parseLatexDocument(body).map((b) => b.runtimeType),
        reason: template.name,
      );
      final title = parseLatexDocument(template.source).first as TitleBlock;
      final bareTitle = parseLatexDocument(body).first as TitleBlock;
      expect(title.title, bareTitle.title, reason: template.name);
    }
  });
}
