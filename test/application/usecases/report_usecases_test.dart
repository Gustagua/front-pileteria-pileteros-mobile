// test/application/usecases/report_usecases_test.dart
//
// Tests unitarios para los use cases de reporte.
// Verifica validaciones de IDs vacíos y delegación al repositorio.

import 'package:flutter_test/flutter_test.dart';
import 'package:gustagua_core/gustagua_core.dart';
import 'package:gpg/application/usecases/report/report_usecases.dart';
import 'package:gpg/domain/core/result.dart';
import 'package:gpg/domain/repositories/report_repository.dart';

// ════════════════════════════════════════════════════════════════════════════
// Mock del repositorio
// ════════════════════════════════════════════════════════════════════════════

class _FakeReportRepository implements ReportRepository {
  // Control de respuestas
  Result<Reporte, Failure>? createResult;
  Result<Reporte, Failure>? updateResult;
  Result<Reporte, Failure>? getByIdResult;
  Result<List<Reporte>, Failure>? getByPiscinaResult;
  Result<void, Failure>? deleteResult;
  Result<void, Failure>? submitResult;
  Result<bool, Failure>? canSubmitResult;
  Result<ReporteItem, Failure>? saveItemResult;
  Result<void, Failure>? deleteItemResult;
  Result<ReporteTarea, Failure>? saveTareaResult;
  Result<void, Failure>? deleteTareaResult;
  Result<ReporteImagen, Failure>? addImageResult;
  Result<void, Failure>? deleteImageResult;

  // Conteo de llamadas
  int createCallCount = 0;
  int updateCallCount = 0;
  int getByIdCallCount = 0;
  int getByPiscinaCallCount = 0;
  int deleteCallCount = 0;
  int submitCallCount = 0;
  int canSubmitCallCount = 0;
  int saveItemCallCount = 0;
  int saveImageCallCount = 0;
  int deleteImageCallCount = 0;
  int saveTareaCallCount = 0;
  int deleteTareaCallCount = 0;
  int deleteItemCallCount = 0;

  // Último argumento recibido
  ReporteCreate? lastCreate;
  ReporteUpdate? lastUpdate;
  String? lastGetById;
  String? lastGetByPiscina;
  String? lastDelete;
  String? lastSubmit;
  String? lastCanSubmit;

  @override
  Future<Result<Reporte, Failure>> createReporte(ReporteCreate data) async {
    createCallCount++;
    lastCreate = data;
    return createResult ??
        const Result.failure(UnexpectedFailure(message: 'no configurado'));
  }

  @override
  Future<Result<Reporte, Failure>> updateReporte(ReporteUpdate data) async {
    updateCallCount++;
    lastUpdate = data;
    return updateResult ??
        const Result.failure(UnexpectedFailure(message: 'no configurado'));
  }

  @override
  Future<Result<Reporte, Failure>> getReporteById(String id) async {
    getByIdCallCount++;
    lastGetById = id;
    return getByIdResult ??
        const Result.failure(UnexpectedFailure(message: 'no configurado'));
  }

  @override
  Future<Result<List<Reporte>, Failure>> getReportesByPiscina(
      String piscinaId) async {
    getByPiscinaCallCount++;
    lastGetByPiscina = piscinaId;
    return getByPiscinaResult ??
        const Result.failure(UnexpectedFailure(message: 'no configurado'));
  }

  @override
  Future<Result<void, Failure>> deleteReporte(String id) async {
    deleteCallCount++;
    lastDelete = id;
    return deleteResult ??
        const Result.failure(UnexpectedFailure(message: 'no configurado'));
  }

  @override
  Future<Result<void, Failure>> submitReporte(
    String id, {
    Set<String> withoutPhotos = const {},
  }) async {
    submitCallCount++;
    lastSubmit = id;
    return submitResult ??
        const Result.failure(UnexpectedFailure(message: 'no configurado'));
  }

  @override
  Future<Result<bool, Failure>> canSubmit(String id) async {
    canSubmitCallCount++;
    lastCanSubmit = id;
    return canSubmitResult ??
        const Result.failure(UnexpectedFailure(message: 'no configurado'));
  }

  @override
  Future<Result<ReporteItem, Failure>> saveReporteItem(
      String reporteId, ReporteItemData data) async {
    saveItemCallCount++;
    return saveItemResult ??
        const Result.failure(UnexpectedFailure(message: 'no configurado'));
  }

  @override
  Future<Result<void, Failure>> deleteReporteItem(
      String reporteId, String itemId) async {
    deleteItemCallCount++;
    return deleteItemResult ??
        const Result.failure(UnexpectedFailure(message: 'no configurado'));
  }

  @override
  Future<Result<ReporteTarea, Failure>> saveReporteTarea(
      String reporteId, ReporteTareaData data) async {
    saveTareaCallCount++;
    return saveTareaResult ??
        const Result.failure(UnexpectedFailure(message: 'no configurado'));
  }

  @override
  Future<Result<void, Failure>> deleteReporteTarea(
      String reporteId, String tareaId) async {
    deleteTareaCallCount++;
    return deleteTareaResult ??
        const Result.failure(UnexpectedFailure(message: 'no configurado'));
  }

  @override
  Future<Result<ReporteImagen, Failure>> addImage(
      String reporteId, String imagePath) async {
    saveImageCallCount++;
    return addImageResult ??
        const Result.failure(UnexpectedFailure(message: 'no configurado'));
  }

  @override
  Future<Result<void, Failure>> deleteImage(
      String reporteId, String imageId) async {
    deleteImageCallCount++;
    return deleteImageResult ??
        const Result.failure(UnexpectedFailure(message: 'no configurado'));
  }

  @override
  Future<Result<List<Reporte>, Failure>> getReportesFiltered(
          ReporteQueryParams params) async =>
      const Result.success([]);

  @override
  Future<Result<Reporte?, Failure>> getDraftByPiscina(String piscinaId) async =>
      const Result.success(null);

  @override
  Future<Result<List<ReporteTarea>, Failure>> getReporteTareas(
          String reporteId) async =>
      const Result.success([]);

  @override
  Future<Result<AddProductPermission, Failure>> canAddProduct(
          int reporteId) async =>
      const Result.success(AddProductPermission(canAdd: false));

  @override
  Future<Result<void, Failure>> addProductToReport(
          AddProductData data) async =>
      const Result.failure(UnexpectedFailure());
}

// ════════════════════════════════════════════════════════════════════════════
// Helper para construir un Reporte válido de prueba
// ════════════════════════════════════════════════════════════════════════════

Reporte _buildReporte() => Reporte(
      id: 1,
      piscinaId: 10,
      pileteroId: 'piletero-uuid',
      estado: EstadoReporte.bueno,
      realizadoEn: DateTime(2026, 3, 15),
      clientLocalId: 'local-001',
      createdAt: DateTime(2026, 3, 15, 10, 0),
      updatedAt: DateTime(2026, 3, 15, 10, 0),
    );

void main() {
  late _FakeReportRepository repo;

  setUp(() {
    repo = _FakeReportRepository();
  });

  // ══════════════════════════════════════════════════════════════════════════
  // CreateReportUseCase
  // ══════════════════════════════════════════════════════════════════════════

  group('[UC] CreateReportUseCase', () {
    late CreateReportUseCase useCase;
    setUp(() => useCase = CreateReportUseCase(repo));

    test('falla con ValidationFailure si piscinaId es vacío', () async {
      final result = await useCase(
        const ReporteCreate(piscinaId: ''),
      );
      expect(result.isFailure, isTrue);
      expect(result.error, isA<ValidationFailure>());
      expect(repo.createCallCount, equals(0));
    });

    test('delega al repositorio si piscinaId no es vacío', () async {
      repo.createResult = Result.success(_buildReporte());
      final result = await useCase(
        const ReporteCreate(piscinaId: 'piscina-1'),
      );
      expect(result.isSuccess, isTrue);
      expect(repo.createCallCount, equals(1));
      expect(repo.lastCreate?.piscinaId, equals('piscina-1'));
    });

    test('propaga el fallo del repositorio', () async {
      repo.createResult = const Result.failure(NetworkFailure());
      final result = await useCase(
        const ReporteCreate(piscinaId: 'piscina-1'),
      );
      expect(result.isFailure, isTrue);
      expect(result.error, isA<NetworkFailure>());
    });
  });

  // ══════════════════════════════════════════════════════════════════════════
  // UpdateReportUseCase
  // ══════════════════════════════════════════════════════════════════════════

  group('[UC] UpdateReportUseCase', () {
    late UpdateReportUseCase useCase;
    setUp(() => useCase = UpdateReportUseCase(repo));

    test('falla con ValidationFailure si id es vacío', () async {
      final result = await useCase(const ReporteUpdate(id: ''));
      expect(result.isFailure, isTrue);
      expect(result.error, isA<ValidationFailure>());
      expect(repo.updateCallCount, equals(0));
    });

    test('delega al repositorio con id válido', () async {
      repo.updateResult = Result.success(_buildReporte());
      final result = await useCase(const ReporteUpdate(id: 'rep-1'));
      expect(result.isSuccess, isTrue);
      expect(repo.updateCallCount, equals(1));
      expect(repo.lastUpdate?.id, equals('rep-1'));
    });
  });

  // ══════════════════════════════════════════════════════════════════════════
  // GetReportByIdUseCase
  // ══════════════════════════════════════════════════════════════════════════

  group('[UC] GetReportByIdUseCase', () {
    late GetReportByIdUseCase useCase;
    setUp(() => useCase = GetReportByIdUseCase(repo));

    test('falla con ValidationFailure si id es vacío', () async {
      final result = await useCase('');
      expect(result.isFailure, isTrue);
      expect(result.error, isA<ValidationFailure>());
      expect(repo.getByIdCallCount, equals(0));
    });

    test('delega al repositorio con id válido', () async {
      repo.getByIdResult = Result.success(_buildReporte());
      final result = await useCase('rep-1');
      expect(result.isSuccess, isTrue);
      expect(repo.getByIdCallCount, equals(1));
      expect(repo.lastGetById, equals('rep-1'));
    });
  });

  // ══════════════════════════════════════════════════════════════════════════
  // GetReportsByPiscinaUseCase
  // ══════════════════════════════════════════════════════════════════════════

  group('[UC] GetReportsByPiscinaUseCase', () {
    late GetReportsByPiscinaUseCase useCase;
    setUp(() => useCase = GetReportsByPiscinaUseCase(repo));

    test('falla con ValidationFailure si piscinaId es vacío', () async {
      final result = await useCase('');
      expect(result.isFailure, isTrue);
      expect(result.error, isA<ValidationFailure>());
    });

    test('delega al repositorio con piscinaId válido', () async {
      repo.getByPiscinaResult = Result.success([_buildReporte()]);
      final result = await useCase('piscina-1');
      expect(result.isSuccess, isTrue);
      expect(result.value, hasLength(1));
      expect(repo.getByPiscinaCallCount, equals(1));
    });
  });

  // ══════════════════════════════════════════════════════════════════════════
  // DeleteReportUseCase
  // ══════════════════════════════════════════════════════════════════════════

  group('[UC] DeleteReportUseCase', () {
    late DeleteReportUseCase useCase;
    setUp(() => useCase = DeleteReportUseCase(repo));

    test('falla con ValidationFailure si id es vacío', () async {
      final result = await useCase('');
      expect(result.isFailure, isTrue);
      expect(result.error, isA<ValidationFailure>());
      expect(repo.deleteCallCount, equals(0));
    });

    test('delega al repositorio con id válido', () async {
      repo.deleteResult = const Result.success(null);
      final result = await useCase('rep-1');
      expect(result.isSuccess, isTrue);
      expect(repo.deleteCallCount, equals(1));
      expect(repo.lastDelete, equals('rep-1'));
    });
  });

  // ══════════════════════════════════════════════════════════════════════════
  // SubmitReportUseCase
  // ══════════════════════════════════════════════════════════════════════════

  group('[UC] SubmitReportUseCase', () {
    late SubmitReportUseCase useCase;
    setUp(() => useCase = SubmitReportUseCase(repo));

    test('falla con ValidationFailure si id es vacío', () async {
      final result = await useCase('');
      expect(result.isFailure, isTrue);
      expect(result.error, isA<ValidationFailure>());
      expect(repo.canSubmitCallCount, equals(0));
      expect(repo.submitCallCount, equals(0));
    });

    test('falla si canSubmit retorna error', () async {
      repo.canSubmitResult = const Result.failure(
        NotFoundFailure(message: 'Reporte no encontrado'),
      );
      final result = await useCase('rep-1');
      expect(result.isFailure, isTrue);
      expect(result.error, isA<NotFoundFailure>());
      expect(repo.submitCallCount, equals(0));
    });

    test('falla con ValidationFailure si canSubmit retorna false', () async {
      repo.canSubmitResult = const Result.success(false);
      final result = await useCase('rep-1');
      expect(result.isFailure, isTrue);
      expect(result.error, isA<ValidationFailure>());
      expect(repo.submitCallCount, equals(0));
    });

    test('llama submitReporte cuando canSubmit retorna true', () async {
      repo.canSubmitResult = const Result.success(true);
      repo.submitResult = const Result.success(null);
      final result = await useCase('rep-1');
      expect(result.isSuccess, isTrue);
      expect(repo.submitCallCount, equals(1));
      expect(repo.lastSubmit, equals('rep-1'));
    });

    test('propaga fallo de submitReporte', () async {
      repo.canSubmitResult = const Result.success(true);
      repo.submitResult = const Result.failure(NetworkFailure());
      final result = await useCase('rep-1');
      expect(result.isFailure, isTrue);
      expect(result.error, isA<NetworkFailure>());
    });
  });

  // ══════════════════════════════════════════════════════════════════════════
  // AddReportItemUseCase
  // ══════════════════════════════════════════════════════════════════════════

  group('[UC] AddReportItemUseCase', () {
    late AddReportItemUseCase useCase;
    setUp(() => useCase = AddReportItemUseCase(repo));

    test('falla con ValidationFailure si reporteId es vacío', () async {
      final result = await useCase(
        reporteId: '',
        propiedadId: 'prop-1',
        valor: 7.2,
      );
      expect(result.isFailure, isTrue);
      expect(result.error, isA<ValidationFailure>());
    });

    test('falla con ValidationFailure si propiedadId es vacío', () async {
      final result = await useCase(
        reporteId: 'rep-1',
        propiedadId: '',
        valor: 7.2,
      );
      expect(result.isFailure, isTrue);
      expect(result.error, isA<ValidationFailure>());
    });

    test('delega al repositorio con datos válidos', () async {
      repo.saveItemResult = Result.success(
        ReporteItem(itemId: 1),
      );
      final result = await useCase(
        reporteId: 'rep-1',
        propiedadId: 'prop-1',
        valor: 7.2,
        itemId: 'item-1',
      );
      expect(result.isSuccess, isTrue);
      expect(repo.saveItemCallCount, equals(1));
    });
  });

  // ══════════════════════════════════════════════════════════════════════════
  // AddReportTareaUseCase
  // ══════════════════════════════════════════════════════════════════════════

  group('[UC] AddReportTareaUseCase', () {
    late AddReportTareaUseCase useCase;
    setUp(() => useCase = AddReportTareaUseCase(repo));

    test('falla con ValidationFailure si reporteId es vacío', () async {
      final result = await useCase(
        reporteId: '',
        tareaId: 'tarea-1',
        completada: true,
      );
      expect(result.isFailure, isTrue);
      expect(result.error, isA<ValidationFailure>());
    });

    test('falla con ValidationFailure si tareaId es vacío', () async {
      final result = await useCase(
        reporteId: 'rep-1',
        tareaId: '',
        completada: true,
      );
      expect(result.isFailure, isTrue);
      expect(result.error, isA<ValidationFailure>());
    });

    test('delega al repositorio con datos válidos', () async {
      repo.saveTareaResult = Result.success(
        ReporteTarea(tareaId: 1),
      );
      final result = await useCase(
        reporteId: 'rep-1',
        tareaId: 'tarea-1',
        completada: false,
        notas: 'Pendiente',
      );
      expect(result.isSuccess, isTrue);
      expect(repo.saveTareaCallCount, equals(1));
    });
  });

  // ══════════════════════════════════════════════════════════════════════════
  // AddReportImageUseCase
  // ══════════════════════════════════════════════════════════════════════════

  group('[UC] AddReportImageUseCase', () {
    late AddReportImageUseCase useCase;
    setUp(() => useCase = AddReportImageUseCase(repo));

    test('falla con ValidationFailure si reporteId es vacío', () async {
      final result = await useCase(
        reporteId: '',
        imagePath: '/path/imagen.jpg',
      );
      expect(result.isFailure, isTrue);
      expect(result.error, isA<ValidationFailure>());
    });

    test('falla con ValidationFailure si imagePath es vacío', () async {
      final result = await useCase(
        reporteId: 'rep-1',
        imagePath: '',
      );
      expect(result.isFailure, isTrue);
      expect(result.error, isA<ValidationFailure>());
    });

    test('delega al repositorio con datos válidos', () async {
      repo.addImageResult = Result.success(
        ReporteImagen(url: 'https://example.com/img.jpg'),
      );
      final result = await useCase(
        reporteId: 'rep-1',
        imagePath: '/local/foto.jpg',
      );
      expect(result.isSuccess, isTrue);
      expect(repo.saveImageCallCount, equals(1));
    });
  });

  // ══════════════════════════════════════════════════════════════════════════
  // DeleteReportItemUseCase
  // ══════════════════════════════════════════════════════════════════════════

  group('[UC] DeleteReportItemUseCase', () {
    late DeleteReportItemUseCase useCase;
    setUp(() => useCase = DeleteReportItemUseCase(repo));

    test('falla si reporteId es vacío', () async {
      final result = await useCase(reporteId: '', itemId: 'item-1');
      expect(result.isFailure, isTrue);
      expect(result.error, isA<ValidationFailure>());
    });

    test('falla si itemId es vacío', () async {
      final result = await useCase(reporteId: 'rep-1', itemId: '');
      expect(result.isFailure, isTrue);
      expect(result.error, isA<ValidationFailure>());
    });

    test('delega al repositorio con datos válidos', () async {
      repo.deleteItemResult = const Result.success(null);
      final result = await useCase(reporteId: 'rep-1', itemId: 'item-1');
      expect(result.isSuccess, isTrue);
      expect(repo.deleteItemCallCount, equals(1));
    });
  });

  // ══════════════════════════════════════════════════════════════════════════
  // DeleteReportTareaUseCase
  // ══════════════════════════════════════════════════════════════════════════

  group('[UC] DeleteReportTareaUseCase', () {
    late DeleteReportTareaUseCase useCase;
    setUp(() => useCase = DeleteReportTareaUseCase(repo));

    test('falla si reporteId es vacío', () async {
      final result = await useCase(reporteId: '', tareaId: 'tarea-1');
      expect(result.isFailure, isTrue);
      expect(result.error, isA<ValidationFailure>());
    });

    test('falla si tareaId es vacío', () async {
      final result = await useCase(reporteId: 'rep-1', tareaId: '');
      expect(result.isFailure, isTrue);
      expect(result.error, isA<ValidationFailure>());
    });

    test('delega al repositorio con datos válidos', () async {
      repo.deleteTareaResult = const Result.success(null);
      final result = await useCase(reporteId: 'rep-1', tareaId: 'tarea-1');
      expect(result.isSuccess, isTrue);
      expect(repo.deleteTareaCallCount, equals(1));
    });
  });

  // ══════════════════════════════════════════════════════════════════════════
  // DeleteReportImageUseCase
  // ══════════════════════════════════════════════════════════════════════════

  group('[UC] DeleteReportImageUseCase', () {
    late DeleteReportImageUseCase useCase;
    setUp(() => useCase = DeleteReportImageUseCase(repo));

    test('falla si reporteId es vacío', () async {
      final result = await useCase(reporteId: '', imageId: 'img-1');
      expect(result.isFailure, isTrue);
      expect(result.error, isA<ValidationFailure>());
    });

    test('falla si imageId es vacío', () async {
      final result = await useCase(reporteId: 'rep-1', imageId: '');
      expect(result.isFailure, isTrue);
      expect(result.error, isA<ValidationFailure>());
    });

    test('delega al repositorio con datos válidos', () async {
      repo.deleteImageResult = const Result.success(null);
      final result = await useCase(reporteId: 'rep-1', imageId: 'img-1');
      expect(result.isSuccess, isTrue);
      expect(repo.deleteImageCallCount, equals(1));
    });
  });
}
