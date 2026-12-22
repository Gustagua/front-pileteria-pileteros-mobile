// lib/infra/app_version/app_version_gate.dart
//
// Versión mínima obligatoria (SYNC-42, decisión de Cristian 18/12/2026).
//
// Compara la versión instalada con la mínima de `public.app_versions` y avisa
// a la pantalla «Actualizá la app» cuando la instalada es menor. Reglas:
//
// - Sin red, o si la lectura falla por cualquier motivo, NO se bloquea: un
//   piletero sin señal en campo sigue trabajando.
// - Una versión igual o mayor a la mínima no se bloquea.
// - Una versión o una fila ilegible tampoco bloquean (se deja constancia).
// - Una vez bloqueada, sigue bloqueada hasta que una lectura válida diga lo
//   contrario: una falla de red posterior no la levanta.

import 'package:flutter/foundation.dart';

import '../../domain/services/app_version.dart';
import 'version_requirement.dart';

/// Lee del servidor la fila de esta app y plataforma (`null` si no hay).
typedef VersionRequirementSource = Future<VersionRequirement?> Function();

class AppVersionGate extends ChangeNotifier {
  AppVersionGate({
    required Future<String> Function() installedVersion,
    required VersionRequirementSource source,
    DateTime Function()? now,
    void Function(String event, Object error)? onIgnored,
    this.recheckAfter = const Duration(hours: 1),
  }) : _installedVersion = installedVersion,
       _source = source,
       _now = now ?? DateTime.now,
       _onIgnored = onIgnored;

  final Future<String> Function() _installedVersion;
  final VersionRequirementSource _source;
  final DateTime Function() _now;
  final void Function(String event, Object error)? _onIgnored;

  /// Cada cuánto, como mínimo, [checkIfStale] vuelve a leer el servidor.
  final Duration recheckAfter;

  VersionRequirement? _requirement;
  String? _installed;
  DateTime? _lastCheckedAt;
  Future<void>? _inFlight;

  /// Lo que exige el servidor si esta versión quedó por debajo; `null` si se
  /// puede seguir usando la app.
  VersionRequirement? get requirement => _requirement;

  /// Versión instalada (texto), una vez leída. Para mostrarla en la pantalla.
  String? get installedVersion => _installed;

  bool get isUpdateRequired => _requirement != null;

  /// Lee el servidor y actualiza el estado. Nunca lanza. Dos llamadas
  /// seguidas comparten la misma lectura (abrir la app y el login a la vez).
  Future<void> check() => _inFlight ??= _run().whenComplete(() {
    _inFlight = null;
  });

  /// Como [check], pero solo si pasó [recheckAfter] desde la última lectura
  /// que llegó a darse (volver de segundo plano no consulta cada vez).
  Future<void> checkIfStale() {
    final last = _lastCheckedAt;
    if (last != null && _now().difference(last) < recheckAfter) {
      return _inFlight ?? Future<void>.value();
    }
    return check();
  }

  Future<void> _run() async {
    try {
      final installedText = await _installedVersion();
      final installed = AppVersion.tryParse(installedText);
      if (installed == null) {
        _onIgnored?.call(
          'app_version_installed_unreadable',
          'versión instalada ilegible: "$installedText"',
        );
        return;
      }
      final requirement = await _source();
      // La lectura llegó (haya fila o no): vale como «ya consultado».
      _lastCheckedAt = _now();

      final min = AppVersion.tryParse(requirement?.minVersion);
      final mustUpdate =
          requirement != null && min != null && installed.isOlderThan(min);
      _apply(mustUpdate ? requirement : null, installedText);
    } catch (e) {
      // Sin red o servidor caído: se sigue como estaba (bloqueado si ya lo
      // estaba, libre si no). Nunca se bloquea por no poder preguntar.
      _onIgnored?.call('app_version_check', e);
    }
  }

  void _apply(VersionRequirement? next, String installedText) {
    final changed =
        next?.minVersion != _requirement?.minVersion ||
        next?.updateUrl != _requirement?.updateUrl ||
        installedText != _installed;
    _requirement = next;
    _installed = installedText;
    if (changed) notifyListeners();
  }
}
