// test/application/usecases/resolve_login_use_case_test.dart
//
// mobile#139: cuándo el ingreso usa los datos del teléfono y cuándo el servidor.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/application/usecases/auth/resolve_login_use_case.dart';

void main() {
  Future<LoginRoute> resolve({
    required bool isProvisioned,
    bool matches = false,
    bool offline = false,
  }) => ResolveLoginUseCase(
    isProvisioned: isProvisioned,
    verify: (_) async => matches,
    isOffline: () async => offline,
  )('clave');

  test('sin datos guardados va contra el servidor', () async {
    expect(await resolve(isProvisioned: false), LoginRoute.online);
  });

  test('si coincide, entra con los datos del teléfono', () async {
    for (final offline in [true, false]) {
      expect(
        await resolve(isProvisioned: true, matches: true, offline: offline),
        LoginRoute.local,
      );
    }
  });

  test('si no coincide y hay conexión, decide el servidor', () async {
    expect(await resolve(isProvisioned: true), LoginRoute.online);
  });

  test('si no coincide y no hay conexión, se rechaza', () async {
    expect(
      await resolve(isProvisioned: true, offline: true),
      LoginRoute.wrongPassword,
    );
  });

  test('la pantalla de ingreso usa esta decisión', () {
    final view = File(
      'lib/presentation/features/auth/views/login_view.dart',
    ).readAsStringSync();
    expect(view, contains('ResolveLoginUseCase('));
    expect(view, contains('verify: LusKeyService().verify'));
    expect(view, contains('if (_isLoading ||'));
  });

  test('tras el ingreso contra el servidor los datos se reemplazan', () {
    final init = File(
      'lib/infra/bootstrap/app_initialization_service.dart',
    ).readAsStringSync();
    expect(init, contains('await LusKeyService().replace(password);'));
  });
}
