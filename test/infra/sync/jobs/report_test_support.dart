// test/infra/sync/jobs/report_test_support.dart
//
// Piezas comunes de los tests del cambio de vía de reportes (SYNC-26, #42).

import 'package:gpg/infra/storage/adapters/report_draft_model.dart';
import 'package:hive_ce/hive.dart';

/// La carpeta de documentos «de hoy» de los tests.
const String testDocuments = '/data/user/0/com.gustagua.gpg/app_flutter';

/// Ruta absoluta de una foto del borrador.
String photoPath(String name) => '$testDocuments/report_photos/$name';

/// Registra los adaptadores de borradores (una sola vez por proceso).
void registerDraftAdapters() {
  if (!Hive.isAdapterRegistered(10)) {
    Hive.registerAdapter(ReportDraftModelAdapter());
  }
  if (!Hive.isAdapterRegistered(11)) {
    Hive.registerAdapter(DraftPropiedadItemAdapter());
  }
  if (!Hive.isAdapterRegistered(12)) {
    Hive.registerAdapter(DraftTareaItemAdapter());
  }
  if (!Hive.isAdapterRegistered(13)) {
    Hive.registerAdapter(DraftProductoItemAdapter());
  }
  if (!Hive.isAdapterRegistered(14)) {
    Hive.registerAdapter(DraftMedicionItemAdapter());
  }
  if (!Hive.isAdapterRegistered(19)) {
    Hive.registerAdapter(DraftStatusAdapter());
  }
}

/// Un borrador de reporte con mediciones, una tarea, un producto y [photos].
ReportDraftModel testDraft({
  String id = '7_1766300000000',
  DraftStatus status = DraftStatus.inProgress,
  List<String> photos = const [],
  DateTime? visit,
  String? ownerId,
}) {
  final at = visit ?? DateTime.utc(2026, 12, 21, 13, 30);
  return ReportDraftModel(
    localId: id,
    piscinaId: '7',
    cuentaId: 'c1',
    fechaVisita: at,
    status: status,
    createdAt: at,
    updatedAt: at,
    observacionGeneral: 'Agua verde',
    estadoPiscina: 3,
    fotosPaths: photos,
    mediciones: [
      DraftMedicionItem(medicionTipoId: 1, valorNumerico: 7.4),
      DraftMedicionItem(medicionTipoId: 2, valorEnum: 'bueno'),
      // El tipo 6 (estado de la pileta) viaja en `p_estado`.
      DraftMedicionItem(medicionTipoId: 6, valorNumerico: 3),
    ],
    tareas: [DraftTareaItem(tareaId: '11', completada: true)],
    productos: [DraftProductoItem(productoId: '5', cantidad: 2.5)],
    ownerId: ownerId,
  );
}
