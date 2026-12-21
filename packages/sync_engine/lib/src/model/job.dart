import '../internal/json.dart';

/// Por qué carril sale un trabajo.
///
/// En cada ciclo sale primero todo el carril de datos (llamadas chicas) y
/// después el de fotos, de a una. Una visita o las mediciones de un reporte
/// nunca esperan detrás de los megas de fotos de otro reporte.
enum JobLane {
  /// Llamadas chicas: reportes, productos, entradas y salidas de visita.
  data('data'),

  /// Archivos pesados: las fotos.
  photos('photos');

  const JobLane(this.wireName);

  /// El nombre con el que se persiste. No cambia nunca.
  final String wireName;

  static JobLane fromWireName(String value) => values.firstWhere(
        (e) => e.wireName == value,
        orElse: () => throw FormatException('carril desconocido: $value'),
      );
}

/// Qué clase de trabajo es. El motor no sabe qué hace cada una: solo las
/// distingue para ordenar, mostrar y elegir quién las envía.
enum JobType {
  report('report', JobLane.data),
  photo('photo', JobLane.photos),
  product('product', JobLane.data),
  visitEntry('visit_entry', JobLane.data),
  visitExit('visit_exit', JobLane.data);

  const JobType(this.wireName, this.defaultLane);

  /// El nombre con el que se persiste. No cambia nunca.
  final String wireName;

  /// El carril por el que sale si quien encola no dice otro.
  final JobLane defaultLane;

  static JobType fromWireName(String value) => values.firstWhere(
        (e) => e.wireName == value,
        orElse: () => throw FormatException('tipo desconocido: $value'),
      );
}

/// En qué estado está un trabajo.
///
/// «Está esperando a otro» no es un estado: es un [pending] con dependencias
/// que todavía no están [done].
enum JobState {
  /// Listo para salir cuando lo permitan sus dependencias y su próxima espera.
  pending('pending'),

  /// Un ciclo lo tiene en la mano.
  inFlight('in_flight'),

  /// El servidor lo confirmó.
  done('done'),

  /// El servidor nunca lo va a aceptar así. Queda visible, con su motivo, y
  /// solo el usuario lo reintenta o lo descarta.
  invalid('invalid');

  const JobState(this.wireName);

  /// El nombre con el que se persiste. No cambia nunca.
  final String wireName;

  static JobState fromWireName(String value) => values.firstWhere(
        (e) => e.wireName == value,
        orElse: () => throw FormatException('estado desconocido: $value'),
      );
}

/// El último error de un trabajo: un código para soporte y un mensaje en
/// lenguaje llano para el piletero. Los errores se clasifican por código,
/// nunca por texto.
final class JobError {
  const JobError({required this.code, this.message = ''});

  factory JobError.fromJson(Map<String, Object?> json) => JobError(
        code: json['code']! as String,
        message: (json['message'] as String?) ?? '',
      );

  final String code;
  final String message;

  Map<String, Object?> toJson() => {'code': code, 'message': message};

  @override
  bool operator ==(Object other) =>
      other is JobError && other.code == code && other.message == message;

  @override
  int get hashCode => Object.hash(code, message);

  @override
  String toString() => 'JobError($code${message.isEmpty ? '' : ': $message'})';
}

/// Un trabajo que todavía no entró al almacén. El almacén le asigna la
/// secuencia, lo deja `pending` y devuelve un [SyncJob].
final class NewJob {
  NewJob({
    required this.id,
    required this.type,
    required this.ownerId,
    required this.createdAt,
    JobLane? lane,
    this.dependsOn = const [],
    this.group,
    this.payload = const {},
  }) : lane = lane ?? type.defaultLane;

  /// Identificador generado en el teléfono. Es la clave de idempotencia que
  /// viaja al servidor y la del almacén: encolar dos veces el mismo id deja un
  /// solo trabajo.
  final String id;

  final JobType type;

  /// El carril por el que sale. Por defecto, el de [type].
  final JobLane lane;

  /// Id del usuario que lo creó. Solo ese usuario lo envía.
  final String ownerId;

  /// Ids de los trabajos que tienen que estar `done` antes de que este pueda
  /// salir. Se declaran al encolar y tienen que existir ya en el almacén o
  /// estar antes en el mismo lote.
  final List<String> dependsOn;

  /// Etiqueta para mostrar y operar en conjunto: un reporte con sus fotos y
  /// sus productos, una entrada con su salida.
  final String? group;

  /// El comando completo, en JSON: lo que el transporte necesita para enviar.
  final Map<String, Object?> payload;

  /// La hora del teléfono al crearlo. Es solo un dato: no decide el orden.
  final DateTime createdAt;
}

/// Un trabajo ya en el almacén. Es el modelo completo y fijo de la cola.
///
/// Las instancias no se mutan: cada cambio de estado produce otra.
final class SyncJob {
  SyncJob({
    required this.id,
    required this.type,
    required this.lane,
    required this.ownerId,
    required this.sequence,
    required DateTime createdAt,
    List<String> dependsOn = const [],
    this.group,
    this.payload = const {},
    this.state = JobState.pending,
    this.attempts = 0,
    DateTime? nextAttemptAt,
    this.lastError,
    this.result,
    DateTime? inFlightSince,
    DateTime? finishedAt,
  })  : dependsOn = List.unmodifiable(dependsOn),
        createdAt = createdAt.toUtc(),
        nextAttemptAt = utcOrNull(nextAttemptAt),
        inFlightSince = utcOrNull(inFlightSince),
        finishedAt = utcOrNull(finishedAt);

  factory SyncJob.fromJson(Map<String, Object?> json) {
    DateTime? date(String key) {
      final value = json[key] as String?;
      return value == null ? null : DateTime.parse(value);
    }

    final error = json['lastError'] as Map?;
    final result = json['result'] as Map?;
    return SyncJob(
      id: json['id']! as String,
      type: JobType.fromWireName(json['type']! as String),
      lane: JobLane.fromWireName(json['lane']! as String),
      ownerId: json['ownerId']! as String,
      sequence: json['sequence']! as int,
      createdAt: date('createdAt')!,
      dependsOn: ((json['dependsOn'] as List?) ?? const []).cast<String>(),
      group: json['group'] as String?,
      payload: ((json['payload'] as Map?) ?? const {}).cast<String, Object?>(),
      state: JobState.fromWireName(json['state']! as String),
      attempts: (json['attempts'] as int?) ?? 0,
      nextAttemptAt: date('nextAttemptAt'),
      lastError: error == null
          ? null
          : JobError.fromJson(error.cast<String, Object?>()),
      result: result?.cast<String, Object?>(),
      inFlightSince: date('inFlightSince'),
      finishedAt: date('finishedAt'),
    );
  }

  /// Identificador del trabajo (ver [NewJob.id]).
  final String id;

  final JobType type;

  final JobLane lane;

  /// Id del usuario que lo creó.
  final String ownerId;

  /// Número que el almacén asigna al encolar y que solo crece. Define el orden
  /// de salida y no depende del reloj del teléfono. No se reutiliza nunca,
  /// tampoco después de descartar o purgar.
  final int sequence;

  /// Ver [NewJob.dependsOn].
  final List<String> dependsOn;

  /// Ver [NewJob.group].
  final String? group;

  /// Ver [NewJob.payload].
  final Map<String, Object?> payload;

  /// La clave del `payload` donde un trabajo de foto declara cuánto pesa su
  /// archivo. El motor la lee para avisar los bytes por subir; sin ella (o con
  /// otro valor) el trabajo cuenta como 0 bytes.
  static const String payloadBytesKey = 'bytes';

  /// Lo que pesa el archivo del trabajo, según su `payload` ([payloadBytesKey]),
  /// o 0 si no lo declara.
  int get sizeBytes {
    final value = payload[payloadBytesKey];
    return value is int && value > 0 ? value : 0;
  }

  final JobState state;

  /// Cuántos intentos fallidos cuentan. Sirve para espaciar los reintentos y
  /// para avisar; **nunca para abandonar**. Los «sin sesión» y los «frenar»
  /// (429) no suman.
  final int attempts;

  /// No sale antes de esta hora. `null`: puede salir ya.
  final DateTime? nextAttemptAt;

  /// El error del último intento fallido, o del que lo dejó inválido.
  final JobError? lastError;

  /// Lo que devolvió el servidor al aceptarlo (por ejemplo, el id del reporte).
  /// Queda disponible para los trabajos que lo esperaban.
  final Map<String, Object?>? result;

  /// Hora de creación en el teléfono. Solo un dato.
  final DateTime createdAt;

  /// Desde cuándo está en vuelo. Sirve para rescatar lo que quedó colgado.
  final DateTime? inFlightSince;

  /// Cuándo pasó a `done`. Sirve para purgar.
  final DateTime? finishedAt;

  SyncJob copyWith({
    JobState? state,
    int? attempts,
    DateTime? nextAttemptAt,
    bool clearNextAttemptAt = false,
    JobError? lastError,
    bool clearLastError = false,
    Map<String, Object?>? result,
    bool clearResult = false,
    DateTime? inFlightSince,
    bool clearInFlightSince = false,
    DateTime? finishedAt,
    bool clearFinishedAt = false,
  }) =>
      SyncJob(
        id: id,
        type: type,
        lane: lane,
        ownerId: ownerId,
        sequence: sequence,
        createdAt: createdAt,
        dependsOn: dependsOn,
        group: group,
        payload: payload,
        state: state ?? this.state,
        attempts: attempts ?? this.attempts,
        nextAttemptAt:
            clearNextAttemptAt ? null : nextAttemptAt ?? this.nextAttemptAt,
        lastError: clearLastError ? null : lastError ?? this.lastError,
        result: clearResult ? null : result ?? this.result,
        inFlightSince:
            clearInFlightSince ? null : inFlightSince ?? this.inFlightSince,
        finishedAt: clearFinishedAt ? null : finishedAt ?? this.finishedAt,
      );

  /// JSON estable, para que el almacén persistente lo guarde tal cual. Las
  /// fechas van en UTC, ISO 8601.
  Map<String, Object?> toJson() => {
        'id': id,
        'type': type.wireName,
        'lane': lane.wireName,
        'ownerId': ownerId,
        'sequence': sequence,
        'dependsOn': dependsOn,
        'group': group,
        'payload': payload,
        'state': state.wireName,
        'attempts': attempts,
        'nextAttemptAt': nextAttemptAt?.toIso8601String(),
        'lastError': lastError?.toJson(),
        'result': result,
        'createdAt': createdAt.toIso8601String(),
        'inFlightSince': inFlightSince?.toIso8601String(),
        'finishedAt': finishedAt?.toIso8601String(),
      };

  @override
  bool operator ==(Object other) =>
      other is SyncJob &&
      other.id == id &&
      other.type == type &&
      other.lane == lane &&
      other.ownerId == ownerId &&
      other.sequence == sequence &&
      _listEquals(other.dependsOn, dependsOn) &&
      other.group == group &&
      jsonEquals(other.payload, payload) &&
      other.state == state &&
      other.attempts == attempts &&
      other.nextAttemptAt == nextAttemptAt &&
      other.lastError == lastError &&
      jsonEquals(other.result, result) &&
      other.createdAt == createdAt &&
      other.inFlightSince == inFlightSince &&
      other.finishedAt == finishedAt;

  @override
  int get hashCode => Object.hash(id, sequence, state, attempts, ownerId);

  @override
  String toString() => 'SyncJob($id ${type.wireName} #$sequence '
      '${state.wireName} intentos=$attempts)';

  static bool _listEquals(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}
