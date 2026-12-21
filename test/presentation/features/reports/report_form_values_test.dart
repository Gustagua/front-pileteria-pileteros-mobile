// Valores cargados en el formulario de reporte (extraídos de ReportFormViewModel).

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/infra/storage/adapters/report_draft_model.dart';
import 'package:gpg/presentation/features/reports/viewmodels/report_form_values.dart';
import 'package:gustagua_core/gustagua_core.dart';

final _ts = DateTime(2026, 12, 21, 10);

Item _item(int id) => Item(
  id: id,
  categoriaId: 1,
  nombre: 'Producto $id',
  tipo: 'quimico',
  activo: true,
  createdAt: _ts,
  updatedAt: _ts,
);

Marca _marca(int id) => Marca(
  id: id,
  nombre: 'Marca $id',
  activo: true,
  createdAt: _ts,
  updatedAt: _ts,
);

ReportDraftModel _draft({
  List<DraftMedicionItem> mediciones = const [],
  List<DraftTareaItem> tareas = const [],
  List<DraftProductoItem> productos = const [],
  List<String> fotosPaths = const [],
  String? observacion,
  int? estado,
}) => ReportDraftModel(
  localId: '7_20261221',
  piscinaId: '7',
  cuentaId: 'c1',
  fechaVisita: _ts,
  mediciones: mediciones,
  tareas: tareas,
  productos: productos,
  fotosPaths: fotosPaths,
  observacionGeneral: observacion,
  estadoPiscina: estado,
  createdAt: _ts,
  updatedAt: _ts,
);

void main() {
  group('hasData', () {
    test('vacío: no hay datos', () {
      final v = ReportFormValues();
      expect(v.hasData, isFalse);
      expect(v.hasAnyMedicion, isFalse);
      expect(v.hasAnyTareaCompletada, isFalse);
    });

    test('una medición sin valor no cuenta, con valor sí', () {
      final v = ReportFormValues()..medicionValues['1'] = null;
      expect(v.hasData, isFalse);
      v.medicionValues['1'] = 7.4;
      expect(v.hasAnyMedicion, isTrue);
      expect(v.hasData, isTrue);
    });

    test('una tarea desmarcada no cuenta, marcada sí', () {
      final v = ReportFormValues()..tareaCompletada['3'] = false;
      expect(v.hasData, isFalse);
      v.tareaCompletada['3'] = true;
      expect(v.hasAnyTareaCompletada, isTrue);
    });

    test('el estado de la piscina o una observación bastan', () {
      expect((ReportFormValues()..estadoPiscina = 2).hasData, isTrue);
      expect((ReportFormValues()..observacionGeneral = 'ok').hasData, isTrue);
      expect((ReportFormValues()..observacionGeneral = '').hasData, isFalse);
    });
  });

  group('productos', () {
    test('el mismo producto y marca suma la cantidad', () {
      final v = ReportFormValues()
        ..addProducto(_item(1), _marca(1), 2)
        ..addProducto(_item(1), _marca(1), 1.5);

      expect(v.productosUsados, hasLength(1));
      expect(v.productosUsados.single.cantidad, 3.5);
    });

    test('otra marca u otro producto es otra línea', () {
      final v = ReportFormValues()
        ..addProducto(_item(1), _marca(1), 2)
        ..addProducto(_item(1), _marca(2), 1)
        ..addProducto(_item(2), _marca(1), 1);

      expect(v.productosUsados, hasLength(3));
    });

    test('quitar con un índice fuera de rango no cambia nada', () {
      final v = ReportFormValues()..addProducto(_item(1), _marca(1), 2);

      expect(v.removeProductoAt(-1), isFalse);
      expect(v.removeProductoAt(1), isFalse);
      expect(v.productosUsados, hasLength(1));
      expect(v.removeProductoAt(0), isTrue);
      expect(v.productosUsados, isEmpty);
    });
  });

  group('fotos', () {
    test('removeFotosByPath quita solo las fotos pedidas y cuenta cuántas', () {
      final dir = Directory.systemTemp.createTempSync('fotos_values_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final paths = [
        for (final n in ['a', 'b', 'c'])
          (File('${dir.path}/$n.jpg')..writeAsBytesSync([1])).path,
      ];
      final v = ReportFormValues()
        ..restoreFromDraft(
          _draft(fotosPaths: paths),
          productos: const [],
          marcas: const [],
        );

      expect(v.removeFotosByPath({paths[1], '/no/esta.jpg'}), 1);
      expect(v.fotosPaths, [paths[0], paths[2]]);
      expect(v.removeFotosByPath({}), 0);
    });

    test('índices fuera de rango se ignoran', () {
      final v = ReportFormValues();

      expect(v.removeFotoAt(0), isFalse);
      expect(v.replaceFoto(0, File('x.jpg')), isFalse);
    });
  });

  group('restoreFromDraft', () {
    test('restaura mediciones, tareas, observación y estado', () {
      final v = ReportFormValues()
        ..restoreFromDraft(
          _draft(
            mediciones: [
              DraftMedicionItem(
                medicionTipoId: 1,
                valorNumerico: 7.4,
                observacion: 'ok',
              ),
              DraftMedicionItem(medicionTipoId: 2),
            ],
            tareas: [
              DraftTareaItem(tareaId: '3', completada: true),
              DraftTareaItem(tareaId: '4', observacion: 'después'),
            ],
            observacion: 'Todo bien',
            estado: 3,
          ),
          productos: const [],
          marcas: const [],
        );

      expect(v.medicionValues, {'1': 7.4, '2': null});
      expect(v.medicionObservaciones, {'1': 'ok'});
      expect(v.tareaCompletada, {'3': true, '4': false});
      expect(v.tareaObservaciones, {'4': 'después'});
      expect(v.observacionGeneral, 'Todo bien');
      expect(v.estadoPiscina, 3);
    });

    test(
      'rearma los productos con el catálogo y omite los que ya no están',
      () {
        final v = ReportFormValues()
          ..restoreFromDraft(
            _draft(
              productos: [
                DraftProductoItem(productoId: '1', cantidad: 2),
                DraftProductoItem(productoId: '99', cantidad: 5),
              ],
            ),
            productos: [_item(1)],
            marcas: [_marca(8), _marca(9)],
          );

        expect(v.productosUsados, hasLength(1));
        expect(v.productosUsados.single.producto.id, 1);
        expect(
          v.productosUsados.single.marca.id,
          8,
          reason: 'el borrador no guarda la marca: se usa la primera',
        );
        expect(v.productosUsados.single.cantidad, 2);
      },
    );

    test('sin marcas en el catálogo no se restaura ningún producto', () {
      final v = ReportFormValues()
        ..restoreFromDraft(
          _draft(productos: [DraftProductoItem(productoId: '1', cantidad: 2)]),
          productos: [_item(1)],
          marcas: const [],
        );

      expect(v.productosUsados, isEmpty);
    });

    test('las fotos que ya no existen en el teléfono se omiten', () {
      final dir = Directory.systemTemp.createTempSync('form_values_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final existe = File('${dir.path}/a.jpg')..writeAsStringSync('x');

      final v = ReportFormValues()
        ..restoreFromDraft(
          _draft(fotosPaths: [existe.path, '${dir.path}/borrada.jpg']),
          productos: const [],
          marcas: const [],
        );

      expect(v.fotos, hasLength(1));
      expect(v.fotosPaths, [existe.path]);
    });
  });

  group('al borrador', () {
    test('solo van las mediciones con valor, con su observación', () {
      final v = ReportFormValues()
        ..medicionValues.addAll({'1': 7.4, '2': null})
        ..medicionObservaciones['1'] = 'ok';

      final items = v.toDraftMediciones(now: _ts);

      expect(items, hasLength(1));
      expect(items.single.medicionTipoId, 1);
      expect(items.single.valorNumerico, 7.4);
      expect(items.single.observacion, 'ok');
      expect(items.single.medidoAt, _ts);
    });

    test('las tareas llevan la hora solo si están completadas', () {
      final v = ReportFormValues()
        ..tareaCompletada.addAll({'3': true, '4': false});

      final items = {for (final t in v.toDraftTareas(now: _ts)) t.tareaId: t};

      expect(items['3']!.realizadaAt, _ts);
      expect(items['4']!.realizadaAt, isNull);
      expect(items['4']!.completada, isFalse);
    });

    test('los productos van con su ID y cantidad', () {
      final v = ReportFormValues()..addProducto(_item(5), _marca(1), 2.5);

      final items = v.toDraftProductos();

      expect(items.single.productoId, '5');
      expect(items.single.cantidad, 2.5);
    });
  });
}
