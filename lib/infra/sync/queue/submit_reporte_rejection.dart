// lib/infra/sync/queue/submit_reporte_rejection.dart
//
// Clasificación de la respuesta `success:false` de `pileteria.submit_reporte`.
//
// El RPC atrapa cualquier error de base de datos y responde HTTP 200 con
// `{success: false, error: <SQLERRM>, detail: <SQLSTATE>}`. El SQLSTATE (en
// `detail`) dice si reintentar sirve de algo:
//
// - Clases 22 (dato inválido) y 23 (restricción de integridad) y 42501
//   (permiso denegado): el servidor nunca va a aceptar ese reporte tal como
//   está. Es un rechazo definitivo: no se reintenta, y el reporte queda
//   guardado en el teléfono.
// - 23505 sobre la clave del reporte (`client_local_id`): no es un rechazo.
//   Pasa cuando dos corridas envían el mismo reporte a la vez; llamar al RPC
//   una vez más responde «ya estaba».
// - Todo lo demás (sin SQLSTATE, bloqueos, caídas, etc.): se reintenta.

/// Qué hacer con una respuesta `success:false`.
enum SubmitReporteRejectionKind {
  /// El servidor no lo va a aceptar nunca: `failed`, sin más reintentos.
  definitive,

  /// Otro envío del mismo reporte ganó la carrera: llamar una vez más.
  keyConflict,

  /// Puede salir bien más tarde: se reintenta con backoff.
  transient,
}

/// Rechazo de `submit_reporte` ya clasificado.
class SubmitReporteRejection {
  const SubmitReporteRejection._({
    required this.kind,
    required this.sqlState,
    required this.serverMessage,
  });

  /// Clasifica la respuesta [response] (la que tiene `success != true`).
  factory SubmitReporteRejection.fromResponse(Map<String, dynamic> response) {
    final rawState = response['detail'];
    final sqlState = rawState is String ? rawState.trim().toUpperCase() : null;
    final rawMessage = response['error'];
    final message = rawMessage is String ? rawMessage : null;

    return SubmitReporteRejection._(
      kind: _classify(sqlState, message),
      sqlState: sqlState != null && _sqlStateShape.hasMatch(sqlState)
          ? sqlState
          : null,
      serverMessage: message,
    );
  }

  final SubmitReporteRejectionKind kind;

  /// SQLSTATE de 5 caracteres, o null si la respuesta no trae uno válido.
  final String? sqlState;

  /// Texto del servidor (`error`), solo para el log.
  final String? serverMessage;

  bool get isDefinitive => kind == SubmitReporteRejectionKind.definitive;
  bool get isKeyConflict => kind == SubmitReporteRejectionKind.keyConflict;

  /// Aviso para la persona: qué pasó y qué hacer. Es lo que se guarda como
  /// `lastError` del ítem y se ve en Ajustes y en la vista de la cola.
  String get userMessage {
    final code = sqlState == null ? '' : ' (código $sqlState)';
    return switch (sqlState) {
      '42501' =>
        'El servidor rechazó este reporte: la pileta no está '
            'asignada a tu cuenta. Avisale a tu supervisor; el reporte queda '
            'guardado en el teléfono.',
      '22023' =>
        'El servidor rechazó las fotos de este reporte$code. '
            'Avisale a tu supervisor; el reporte y las fotos quedan guardados '
            'en el teléfono.',
      '23503' =>
        'El servidor rechazó este reporte: usa un dato que ya no '
            'existe (por ejemplo, un producto o una tarea dados de baja)$code. '
            'Avisale a tu supervisor; el reporte queda guardado en el teléfono.',
      _ =>
        'El servidor rechazó este reporte porque tiene datos que no puede '
            'aceptar$code. Avisale a tu supervisor; el reporte queda guardado '
            'en el teléfono.',
    };
  }

  static final _sqlStateShape = RegExp(r'^[0-9A-Z]{5}$');

  /// Nombres de los índices únicos sobre (piletero, client_local_id) y el
  /// global anterior: el mensaje de Postgres los cita entre comillas.
  static final _reportKeyIndex = RegExp(r'pileteria_reportes_\w*local_id_idx');

  static SubmitReporteRejectionKind _classify(
    String? sqlState,
    String? message,
  ) {
    if (sqlState == null || !_sqlStateShape.hasMatch(sqlState)) {
      return SubmitReporteRejectionKind.transient;
    }

    if (sqlState == '23505' && _isReportKeyConflict(message)) {
      return SubmitReporteRejectionKind.keyConflict;
    }

    if (sqlState.startsWith('22') ||
        sqlState.startsWith('23') ||
        sqlState == '42501') {
      return SubmitReporteRejectionKind.definitive;
    }

    return SubmitReporteRejectionKind.transient;
  }

  static bool _isReportKeyConflict(String? message) {
    if (message == null) return false;
    return _reportKeyIndex.hasMatch(message) ||
        message.contains('client_local_id');
  }

  @override
  String toString() => 'SubmitReporteRejection($kind, sqlState: $sqlState)';
}
