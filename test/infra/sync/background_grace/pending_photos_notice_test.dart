// test/infra/sync/background_grace/pending_photos_notice_test.dart
//
// M-38a: texto del aviso local «quedan N fotos».

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/infra/sync/background_grace/pending_photos_notice.dart';

void main() {
  test('varias fotos: «Quedan N fotos por enviar» y qué hacer', () {
    final n = PendingPhotosNotice.forRemaining(3);
    expect(n.title, 'Quedan 3 fotos por enviar');
    expect(n.body, 'Abre la app para terminar de enviarlas.');
    expect(n.shouldShow, isTrue);
  });

  test('una foto: singular', () {
    final n = PendingPhotosNotice.forRemaining(1);
    expect(n.title, 'Queda 1 foto por enviar');
    expect(n.body, 'Abre la app para terminar de enviarla.');
  });

  test('sin fotos (o cuenta negativa): no se muestra nada', () {
    expect(PendingPhotosNotice.forRemaining(0).shouldShow, isFalse);
    final negative = PendingPhotosNotice.forRemaining(-4);
    expect(negative.remainingPhotos, 0);
    expect(negative.shouldShow, isFalse);
  });

  test('cuenta muy grande: el texto no se rompe', () {
    final n = PendingPhotosNotice.forRemaining(100000);
    expect(n.title, 'Quedan 100000 fotos por enviar');
  });

  test('igualdad por valor', () {
    expect(
      PendingPhotosNotice.forRemaining(2),
      PendingPhotosNotice.forRemaining(2),
    );
    expect(
      PendingPhotosNotice.forRemaining(2) ==
          PendingPhotosNotice.forRemaining(3),
      isFalse,
    );
  });
}
