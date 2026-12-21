// test/domain/entities/report_test.dart
//
// Tests unitarios para la entidad Report del dominio.
// Verifica computed properties, helpers de mediciones y copyWith.

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/domain/entities/report.dart';
import 'package:gpg/domain/entities/report_medicion_item.dart';
import 'package:gustagua_core/gustagua_core.dart';

Report _buildReport({
  String? id,
  String? remoteId,
  List<ReportMedicionItem> mediciones = const [],
  List<ReportPropiedadItem> propiedades = const [],
  List<ReportTareaItem> tareas = const [],
  List<ReportProductoItem> productos = const [],
  ReportStatus status = ReportStatus.draft,
}) {
  return Report(
    id: id ?? 'local-001',
    remoteId: remoteId,
    piscinaId: 'piscina-1',
    piscinaNombre: 'Piscina Principal',
    cuentaId: 'cuenta-1',
    cuentaNombre: 'Hotel XYZ',
    fechaVisita: DateTime(2026, 3, 15),
    mediciones: mediciones,
    propiedades: propiedades,
    tareas: tareas,
    productos: productos,
    status: status,
    createdAt: DateTime(2026, 3, 15, 10, 0),
  );
}

void main() {
  // ══════════════════════════════════════════════════════════════════════════
  // isLocal
  // ══════════════════════════════════════════════════════════════════════════

  group('[ENTITY] Report.isLocal', () {
    test('retorna true cuando remoteId es null', () {
      final report = _buildReport();
      expect(report.isLocal, isTrue);
    });

    test('retorna false cuando remoteId tiene valor', () {
      final report = _buildReport(remoteId: 'remote-abc');
      expect(report.isLocal, isFalse);
    });
  });

  // ══════════════════════════════════════════════════════════════════════════
  // isPending
  // ══════════════════════════════════════════════════════════════════════════

  group('[ENTITY] Report.isPending', () {
    test('retorna false para estado draft', () {
      expect(_buildReport(status: ReportStatus.draft).isPending, isFalse);
    });

    test('retorna true para estado pending', () {
      expect(_buildReport(status: ReportStatus.pending).isPending, isTrue);
    });

    test('retorna true para estado uploading', () {
      expect(_buildReport(status: ReportStatus.uploading).isPending, isTrue);
    });

    test('retorna false para estado submitted', () {
      expect(_buildReport(status: ReportStatus.submitted).isPending, isFalse);
    });

    test('retorna false para estado verified', () {
      expect(_buildReport(status: ReportStatus.verified).isPending, isFalse);
    });

    test('retorna false para estado rejected', () {
      expect(_buildReport(status: ReportStatus.rejected).isPending, isFalse);
    });
  });

  // ══════════════════════════════════════════════════════════════════════════
  // hasContent
  // ══════════════════════════════════════════════════════════════════════════

  group('[ENTITY] Report.hasContent', () {
    test('retorna false cuando todas las listas están vacías', () {
      final report = _buildReport();
      expect(report.hasContent, isFalse);
    });

    test('retorna true cuando hay medición con valor numérico', () {
      final report = _buildReport(
        mediciones: [
          const ReportMedicionItem(
            medicionTipoId: 1,
            medicionNombre: 'pH',
            valorNumerico: 7.2,
          ),
        ],
      );
      expect(report.hasContent, isTrue);
    });

    test('retorna false cuando medición no tiene valor', () {
      final report = _buildReport(
        mediciones: [
          const ReportMedicionItem(
            medicionTipoId: 1,
            medicionNombre: 'pH',
            // sin valor
          ),
        ],
      );
      expect(report.hasContent, isFalse);
    });

    test('retorna true cuando hay tarea completada', () {
      final report = _buildReport(
        tareas: [
          const ReportTareaItem(
            tareaId: 't-1',
            tareaNombre: 'Limpieza',
            completada: true,
          ),
        ],
      );
      expect(report.hasContent, isTrue);
    });

    test('retorna false cuando tareas no completadas', () {
      final report = _buildReport(
        tareas: [
          const ReportTareaItem(
            tareaId: 't-1',
            tareaNombre: 'Limpieza',
            completada: false,
          ),
        ],
      );
      expect(report.hasContent, isFalse);
    });

    test('retorna true cuando hay producto agregado', () {
      final report = _buildReport(
        productos: [
          const ReportProductoItem(
            productoId: 'p-1',
            productoNombre: 'Cloro',
            cantidad: 2.0,
          ),
        ],
      );
      expect(report.hasContent, isTrue);
    });

    test('retorna true cuando propiedad tiene valor', () {
      final report = _buildReport(
        propiedades: [
          const ReportPropiedadItem(
            propiedadId: 'prop-1',
            propiedadNombre: 'pH',
            valor: 7.0,
          ),
        ],
      );
      expect(report.hasContent, isTrue);
    });

    test('retorna false cuando propiedad no tiene valor', () {
      final report = _buildReport(
        propiedades: [
          const ReportPropiedadItem(
            propiedadId: 'prop-1',
            propiedadNombre: 'pH',
            // valor null
          ),
        ],
      );
      expect(report.hasContent, isFalse);
    });
  });

  // ══════════════════════════════════════════════════════════════════════════
  // getMedicion helpers
  // ══════════════════════════════════════════════════════════════════════════

  group('[ENTITY] Report medicion helpers', () {
    late Report report;

    setUp(() {
      report = _buildReport(
        mediciones: [
          const ReportMedicionItem(
            medicionTipoId: 1,
            medicionNombre: 'pH',
            valorNumerico: 7.2,
            estado: MedicionEstado.ideal,
          ),
          const ReportMedicionItem(
            medicionTipoId: 2,
            medicionNombre: 'Cloro',
            valorEnum: 'alto',
            estado: MedicionEstado.warningAlto,
          ),
          const ReportMedicionItem(
            medicionTipoId: 3,
            medicionNombre: 'Temperatura',
            // sin valor
          ),
        ],
      );
    });

    test('getMedicion retorna el item correcto por tipo ID', () {
      final item = report.getMedicion(1);
      expect(item, isNotNull);
      expect(item!.medicionTipoId, equals(1));
    });

    test('getMedicion retorna null para tipo ID inexistente', () {
      expect(report.getMedicion(99), isNull);
    });

    test('getMedicionValor retorna valor numérico', () {
      expect(report.getMedicionValor(1), equals(7.2));
    });

    test('getMedicionValor retorna null si sin valor', () {
      expect(report.getMedicionValor(3), isNull);
    });

    test('getMedicionValor retorna null para tipo ID inexistente', () {
      expect(report.getMedicionValor(99), isNull);
    });

    test('getMedicionEnum retorna valor enum', () {
      expect(report.getMedicionEnum(2), equals('alto'));
    });

    test('getMedicionEnum retorna null para tipo numérico', () {
      expect(report.getMedicionEnum(1), isNull);
    });

    test('getMedicionEstado retorna estado correcto', () {
      expect(report.getMedicionEstado(1), equals(MedicionEstado.ideal));
    });

    test('getMedicionEstado retorna sinDato para tipo sin medición', () {
      expect(report.getMedicionEstado(99), equals(MedicionEstado.sinDato));
    });
  });

  // ══════════════════════════════════════════════════════════════════════════
  // copyWith
  // ══════════════════════════════════════════════════════════════════════════

  group('[ENTITY] Report.copyWith', () {
    test('copia con status actualizado', () {
      final original = _buildReport(status: ReportStatus.draft);
      final copy = original.copyWith(status: ReportStatus.pending);

      expect(copy.status, equals(ReportStatus.pending));
      expect(copy.id, equals(original.id));
      expect(copy.piscinaId, equals(original.piscinaId));
    });

    test('copia preserva campos no modificados', () {
      final original = _buildReport();
      final copy = original.copyWith();

      expect(copy.id, equals(original.id));
      expect(copy.piscinaId, equals(original.piscinaId));
      expect(copy.cuentaId, equals(original.cuentaId));
      expect(copy.status, equals(original.status));
    });

    test('copia con remoteId actualizado', () {
      final original = _buildReport();
      final copy = original.copyWith(remoteId: 'server-999');

      expect(copy.remoteId, equals('server-999'));
      expect(copy.isLocal, isFalse);
    });

    test('copia con mediciones actualizadas', () {
      final original = _buildReport();
      const nuevaMedicion = ReportMedicionItem(
        medicionTipoId: 1,
        medicionNombre: 'pH',
        valorNumerico: 7.5,
      );
      final copy = original.copyWith(mediciones: [nuevaMedicion]);

      expect(copy.mediciones.length, equals(1));
      expect(copy.mediciones.first.valorNumerico, equals(7.5));
    });
  });

  // ══════════════════════════════════════════════════════════════════════════
  // Equality via props
  // ══════════════════════════════════════════════════════════════════════════

  group('[ENTITY] Report equality', () {
    test('dos reportes con los mismos props son iguales', () {
      final a = _buildReport(id: 'abc');
      final b = _buildReport(id: 'abc');
      expect(a, equals(b));
    });

    test('dos reportes con diferente id no son iguales', () {
      final a = _buildReport(id: 'abc');
      final b = _buildReport(id: 'xyz');
      expect(a, isNot(equals(b)));
    });

    test('dos reportes con mismo id pero distinto status no son iguales', () {
      final a = _buildReport(id: 'abc', status: ReportStatus.draft);
      final b = _buildReport(id: 'abc', status: ReportStatus.submitted);
      expect(a, isNot(equals(b)));
    });
  });
}
