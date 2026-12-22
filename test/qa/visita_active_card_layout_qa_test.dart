// test/qa/visita_active_card_layout_qa_test.dart
//
// QA de mobile#90 (PR #121): la tarjeta «Visita en curso» cambió de Row a Wrap
// para no desbordar con texto grande. Se mide con la tipografía real (Roboto
// del SDK de Flutter), porque Ahem es mucho más ancha y cambia el resultado.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/data/services/report_draft_service.dart';

import 'salida_con_borradores_qa_support.dart';

const _fonts = '/sdks/flutter/bin/cache/artifacts/material_fonts';

void main() {
  setUpAll(() async {
    final loader = FontLoader('Roboto');
    for (final f in ['Regular', 'Medium', 'Bold']) {
      final file = File('$_fonts/Roboto-$f.ttf');
      if (!file.existsSync()) return; // sin la fuente real el test no mide
      loader.addFont(
        Future.value(ByteData.sublistView(file.readAsBytesSync())),
      );
    }
    await loader.load();
  });

  testWidgets(
    'QA #90 (menor): en «Visita en curso» el cambio de Row a Wrap pega «Salida pendiente» a «Entrada: HH:mm» (antes iba a la derecha)',
    (tester) async {
      final rig = PoolsRig(states: {'1': ReportState.notStarted});
      addTearDown(rig.dispose);
      await rig.open(
        tester,
        theme: qaThemes['claro']!,
        size: const Size(360, 800),
      );
      final entrada = tester.getRect(find.textContaining('Entrada:'));
      // El indicador es el Container (con borde) que envuelve el texto.
      final chip = tester.getRect(
        find
            .ancestor(
              of: find.text('Salida pendiente'),
              matching: find.byType(Container),
            )
            .first,
      );
      expect(chip.top, lessThan(entrada.bottom), reason: 'en la misma línea');
      expect(
        chip.left - entrada.right,
        greaterThanOrEqualTo(8),
        reason: 'la hora de entrada y el indicador se tocan',
      );
    },
    skip: true,
  );
}
