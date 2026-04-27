// test/domain/repositories/queue_repository_payload_test.dart
//
// Tests de serialización para ReportUploadPayload y submodelos.
// Verifica que el ciclo toJson → fromJson sea idempotente.

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/domain/repositories/queue_repository.dart';

// ════════════════════════════════════════════════════════════════════════════
// Helpers de construcción
// ════════════════════════════════════════════════════════════════════════════

ReportUploadPayload _buildFullPayload() => ReportUploadPayload(
      localId: 'local-draft-001',
      piscinaId: 'piscina-abc',
      cuentaId: 'cuenta-xyz',
      fechaVisita: DateTime(2026, 3, 15, 10, 30),
      mediciones: const [
        PayloadMedicion(medicionTipoId: 1, valorNumerico: 7.2),
        PayloadMedicion(medicionTipoId: 2, valorEnum: 'alto'),
        PayloadMedicion(
          medicionTipoId: 3,
          valorNumerico: 28.5,
          observacion: 'Temperatura elevada',
        ),
      ],
      tareas: const [
        PayloadTarea(tareaId: 't-1', completada: true),
        PayloadTarea(tareaId: 't-2', completada: false, observacion: 'Pendiente'),
      ],
      productos: const [
        PayloadProducto(
          productoId: 'prod-cloro',
          cantidad: 2.5,
          unidadMedidaId: 'kg',
        ),
      ],
      fotosPaths: ['/path/foto1.jpg', '/path/foto2.jpg'],
      observacionGeneral: 'Todo en buen estado',
      estadoPiscina: 4,
    );

void main() {
  // ══════════════════════════════════════════════════════════════════════════
  // ReportUploadPayload – ciclo completo
  // ══════════════════════════════════════════════════════════════════════════

  group('[PAYLOAD] ReportUploadPayload toJson / fromJson', () {
    test('ciclo completo es idempotente', () {
      final original = _buildFullPayload();
      final json = original.toJson();
      final restored = ReportUploadPayload.fromJson(json);

      expect(restored.localId, equals(original.localId));
      expect(restored.piscinaId, equals(original.piscinaId));
      expect(restored.cuentaId, equals(original.cuentaId));
      expect(
        restored.fechaVisita.toIso8601String(),
        equals(original.fechaVisita.toIso8601String()),
      );
      expect(restored.mediciones.length, equals(original.mediciones.length));
      expect(restored.tareas.length, equals(original.tareas.length));
      expect(restored.productos.length, equals(original.productos.length));
      expect(restored.fotosPaths, equals(original.fotosPaths));
      expect(restored.observacionGeneral, equals(original.observacionGeneral));
      expect(restored.estadoPiscina, equals(original.estadoPiscina));
    });

    test('serialize / deserialize produce el mismo objeto', () {
      final original = _buildFullPayload();
      final jsonStr = original.serialize();
      final restored = ReportUploadPayload.deserialize(jsonStr);

      expect(restored.localId, equals(original.localId));
      expect(restored.piscinaId, equals(original.piscinaId));
      expect(restored.mediciones.length, equals(3));
      expect(restored.tareas.length, equals(2));
      expect(restored.productos.length, equals(1));
    });

    test('payload sin campos opcionales se serializa y restaura', () {
      final minimal = ReportUploadPayload(
        localId: 'min-1',
        piscinaId: 'p-1',
        cuentaId: 'c-1',
        fechaVisita: DateTime(2026, 1, 1),
        mediciones: const [],
        tareas: const [],
        productos: const [],
        fotosPaths: const [],
      );

      final json = minimal.toJson();
      final restored = ReportUploadPayload.fromJson(json);

      expect(restored.localId, equals('min-1'));
      expect(restored.observacionGeneral, isNull);
      expect(restored.estadoPiscina, isNull);
      expect(restored.mediciones, isEmpty);
      expect(restored.fotosPaths, isEmpty);
    });
  });

  // ══════════════════════════════════════════════════════════════════════════
  // PayloadMedicion
  // ══════════════════════════════════════════════════════════════════════════

  group('[PAYLOAD] PayloadMedicion', () {
    test('con valorNumerico se serializa y restaura correctamente', () {
      const m = PayloadMedicion(medicionTipoId: 1, valorNumerico: 7.2);
      final restored = PayloadMedicion.fromJson(m.toJson());

      expect(restored.medicionTipoId, equals(1));
      expect(restored.valorNumerico, equals(7.2));
      expect(restored.valorEnum, isNull);
    });

    test('con valorEnum se serializa y restaura correctamente', () {
      const m = PayloadMedicion(medicionTipoId: 2, valorEnum: 'alto');
      final restored = PayloadMedicion.fromJson(m.toJson());

      expect(restored.medicionTipoId, equals(2));
      expect(restored.valorEnum, equals('alto'));
      expect(restored.valorNumerico, isNull);
    });

    test('con observación se preserva', () {
      const m = PayloadMedicion(
        medicionTipoId: 3,
        valorNumerico: 1.5,
        observacion: 'Fuera de rango',
      );
      final restored = PayloadMedicion.fromJson(m.toJson());
      expect(restored.observacion, equals('Fuera de rango'));
    });

    test('sin valores opcionales retorna null después de restaurar', () {
      const m = PayloadMedicion(medicionTipoId: 5);
      final restored = PayloadMedicion.fromJson(m.toJson());

      expect(restored.valorNumerico, isNull);
      expect(restored.valorEnum, isNull);
      expect(restored.observacion, isNull);
    });
  });

  // ══════════════════════════════════════════════════════════════════════════
  // PayloadTarea
  // ══════════════════════════════════════════════════════════════════════════

  group('[PAYLOAD] PayloadTarea', () {
    test('completada=true se preserva', () {
      const t = PayloadTarea(tareaId: 'tarea-1', completada: true);
      final restored = PayloadTarea.fromJson(t.toJson());

      expect(restored.tareaId, equals('tarea-1'));
      expect(restored.completada, isTrue);
    });

    test('completada=false se preserva', () {
      const t = PayloadTarea(tareaId: 'tarea-2', completada: false);
      final restored = PayloadTarea.fromJson(t.toJson());
      expect(restored.completada, isFalse);
    });

    test('observación se preserva', () {
      const t = PayloadTarea(
        tareaId: 'tarea-3',
        completada: true,
        observacion: 'Realizado con dificultad',
      );
      final restored = PayloadTarea.fromJson(t.toJson());
      expect(restored.observacion, equals('Realizado con dificultad'));
    });

    test('sin observación retorna null después de restaurar', () {
      const t = PayloadTarea(tareaId: 't-1', completada: false);
      final restored = PayloadTarea.fromJson(t.toJson());
      expect(restored.observacion, isNull);
    });
  });

  // ══════════════════════════════════════════════════════════════════════════
  // PayloadProducto
  // ══════════════════════════════════════════════════════════════════════════

  group('[PAYLOAD] PayloadProducto', () {
    test('campos básicos se preservan', () {
      const p = PayloadProducto(
        productoId: 'prod-abc',
        cantidad: 3.5,
        unidadMedidaId: 'litros',
      );
      final restored = PayloadProducto.fromJson(p.toJson());

      expect(restored.productoId, equals('prod-abc'));
      expect(restored.cantidad, equals(3.5));
      expect(restored.unidadMedidaId, equals('litros'));
    });

    test('cantidad como entero se convierte a double', () {
      final json = {
        'productoId': 'prod-1',
        'cantidad': 5, // int en JSON
        'unidadMedidaId': null,
        'observacion': null,
      };
      final restored = PayloadProducto.fromJson(json);
      expect(restored.cantidad, equals(5.0));
      expect(restored.cantidad, isA<double>());
    });

    test('sin campos opcionales retorna null', () {
      const p = PayloadProducto(productoId: 'p-1', cantidad: 1.0);
      final restored = PayloadProducto.fromJson(p.toJson());

      expect(restored.unidadMedidaId, isNull);
      expect(restored.observacion, isNull);
    });
  });

  // ══════════════════════════════════════════════════════════════════════════
  // ReportUploadPayload – listas de datos anidados
  // ══════════════════════════════════════════════════════════════════════════

  group('[PAYLOAD] ReportUploadPayload – datos anidados', () {
    test('mediciones preservan valores numéricos', () {
      final payload = ReportUploadPayload(
        localId: 'test',
        piscinaId: 'p-1',
        cuentaId: 'c-1',
        fechaVisita: DateTime(2026, 1, 1),
        mediciones: const [
          PayloadMedicion(medicionTipoId: 1, valorNumerico: 7.0),
          PayloadMedicion(medicionTipoId: 2, valorNumerico: 1.5),
          PayloadMedicion(medicionTipoId: 3, valorNumerico: 27.0),
        ],
        tareas: const [],
        productos: const [],
        fotosPaths: const [],
      );

      final restored =
          ReportUploadPayload.fromJson(payload.toJson());

      expect(restored.mediciones[0].valorNumerico, equals(7.0));
      expect(restored.mediciones[1].valorNumerico, equals(1.5));
      expect(restored.mediciones[2].valorNumerico, equals(27.0));
    });

    test('fotos preservan todas las rutas', () {
      final paths = List.generate(5, (i) => '/path/foto_$i.jpg');
      final payload = ReportUploadPayload(
        localId: 'test',
        piscinaId: 'p-1',
        cuentaId: 'c-1',
        fechaVisita: DateTime(2026, 1, 1),
        mediciones: const [],
        tareas: const [],
        productos: const [],
        fotosPaths: paths,
      );

      final restored =
          ReportUploadPayload.fromJson(payload.toJson());
      expect(restored.fotosPaths, equals(paths));
    });
  });
}


