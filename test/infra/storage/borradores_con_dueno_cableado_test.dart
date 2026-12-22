// test/infra/storage/borradores_con_dueno_cableado_test.dart
//
// mobile#102: guardas por texto fuente del cableado (el locator y el arranque
// no se pueden construir en un test). Si alguien saca el usuario de la sesión
// de un servicio de borradores, o la herencia del arranque, esto falla.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final locator = File('lib/core/service_locator.dart').readAsStringSync();
  final bootstrap =
      File('lib/infra/bootstrap/app_initialization_service.dart')
          .readAsStringSync();

  test('el servicio y el origen local de borradores conocen al usuario de la '
      'sesión', () {
    final service = RegExp(r'ReportDraftService\(\s*draftsBox: _draftsBox,\s*'
        r'currentUserId: \(\) => _authRepository\.currentUserId,');
    final source = RegExp(r'ReportLocalDataSourceImpl\(\s*draftsBox: _draftsBox,'
        r'\s*mappingsBox: _mappingsBox,\s*'
        r'currentUserId: \(\) => _authRepository\.currentUserId,');
    expect(service.hasMatch(locator), isTrue);
    expect(source.hasMatch(locator), isTrue);
  });

  test('los borradores sin dueño se heredan al entrar, antes de mostrar Home',
      () {
    final boxes = bootstrap.indexOf('await sl.initDeferredBoxes();');
    final adopt = bootstrap.indexOf('await sl.adoptUnownedDrafts();');
    final notifications = bootstrap.indexOf('await _initNotificationSync();');
    expect(boxes, greaterThan(-1));
    expect(adopt, greaterThan(boxes));
    expect(notifications, greaterThan(adopt));
  });

  test('cerrar sesión no borra los borradores', () {
    final signOut = File(
      'lib/application/usecases/auth/request_sign_out_use_case.dart',
    ).readAsStringSync();
    final auth = File('lib/data/repositories/auth_repository_impl.dart')
        .readAsStringSync();
    for (final source in [signOut, auth]) {
      expect(source.contains('draftsBox'), isFalse);
      expect(source.contains('clearSessionData'), isFalse);
      expect(source.contains('clearAllData'), isFalse);
    }
  });
}
