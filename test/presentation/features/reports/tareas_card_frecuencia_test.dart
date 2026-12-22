// Frecuencia programada de cada tarea en la lista de «Tareas realizadas».

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/presentation/features/reports/viewmodels/task_schedule_presenter.dart';
import 'package:gpg/presentation/features/reports/viewmodels/report_form_viewmodel.dart';
import 'package:gpg/presentation/features/reports/views/widgets/task_schedule_line.dart';
import 'package:gpg/presentation/features/reports/views/widgets/tareas_card.dart';
import 'package:gustagua_core/gustagua_core.dart';
import 'package:mocktail/mocktail.dart';

class _FakeViewModel extends Mock implements ReportFormViewModel {}

final _ts = DateTime(2026, 12, 21);

Tarea _tarea(int id, String nombre) => Tarea(
  id: id,
  nombre: nombre,
  orden: 0,
  requiereFoto: false,
  activo: true,
  createdAt: _ts,
  updatedAt: _ts,
);

TareaPiscina _tp(
  int id, {
  TipoFrecuencia? tipo,
  List<int>? dias,
  int intervalo = 1,
  DateTime? ultima,
}) => TareaPiscina(
  tareaId: id,
  piscinaId: 7,
  obligatorio: false,
  tipoFrecuencia: tipo,
  diasSemana: dias,
  intervalo: intervalo,
  ultimaEjecucion: ultima,
);

_FakeViewModel _vm({
  List<TareaPiscina> atrasadas = const [],
  List<TareaPiscina> hoy = const [],
  List<TareaPiscina> opcionales = const [],
  Map<int, Tarea> catalogo = const {},
}) {
  final vm = _FakeViewModel();
  when(() => vm.tareasAtrasadas).thenReturn(atrasadas);
  when(() => vm.tareasHoy).thenReturn(hoy);
  when(() => vm.tareasOpcionales).thenReturn(opcionales);
  when(() => vm.tareasCompletadasHoy).thenReturn(const []);
  when(() => vm.schedulePresenter).thenReturn(const TaskSchedulePresenter());
  when(
    () => vm.getTareaById(any()),
  ).thenAnswer((i) => catalogo[i.positionalArguments.first as int]);
  when(() => vm.isTareaCompletada(any())).thenReturn(false);
  return vm;
}

Future<void> _pump(
  WidgetTester tester,
  ReportFormViewModel vm, {
  double textScale = 1,
}) async {
  tester.view.physicalSize = const Size(720, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: Scaffold(
        body: SingleChildScrollView(child: TareasCard(viewModel: vm)),
      ),
    ),
  );
}

void main() {
  testWidgets(
    'cada tarea programada muestra su frecuencia, en cualquier grupo',
    (tester) async {
      final vm = _vm(
        atrasadas: [
          _tp(
            1,
            tipo: TipoFrecuencia.semanal,
            dias: [1, 3],
            ultima: DateTime(2026, 11, 1),
          ),
        ],
        hoy: [_tp(2, tipo: TipoFrecuencia.diaria)],
        opcionales: [
          _tp(
            3,
            tipo: TipoFrecuencia.cadaXDias,
            intervalo: 3,
            ultima: DateTime.now(),
          ),
          _tp(4),
        ],
        catalogo: {
          1: _tarea(1, 'Barrefondo'),
          2: _tarea(2, 'Skimmers'),
          3: _tarea(3, 'Retrolavado'),
          4: _tarea(4, 'Limpiar borde'),
        },
      );

      await _pump(tester, vm);

      expect(find.textContaining('Semanal (Lun-Mié)'), findsOneWidget);
      expect(find.textContaining('Diaria'), findsOneWidget);
      expect(find.textContaining('Cada 3 días'), findsOneWidget);
      // La tarea sin programación no muestra línea de frecuencia.
      expect(find.text('Limpiar borde'), findsOneWidget);
      expect(find.byType(TaskScheduleLine), findsNWidgets(3));
    },
  );

  testWidgets(
    'una tarea atrasada junta el atraso y la frecuencia en una línea',
    (tester) async {
      final vm = _vm(
        atrasadas: [
          _tp(
            1,
            tipo: TipoFrecuencia.cadaXDias,
            intervalo: 2,
            ultima: DateTime.now().subtract(const Duration(days: 5)),
          ),
        ],
        catalogo: {1: _tarea(1, 'Barrefondo')},
      );

      await _pump(tester, vm);

      expect(
        find.textContaining('Atrasada 3 días · Cada 2 días'),
        findsOneWidget,
      );
    },
  );

  testWidgets('con texto al 200 % y un nombre largo no desborda', (
    tester,
  ) async {
    final vm = _vm(
      hoy: [
        _tp(
          1,
          tipo: TipoFrecuencia.cadaXSemanas,
          intervalo: 2,
          dias: [0, 1, 2, 3, 4, 5, 6],
        ),
      ],
      catalogo: {
        1: _tarea(
          1,
          'Limpieza profunda del filtro de arena y revisión completa de la bomba',
        ),
      },
    );

    await _pump(tester, vm, textScale: 2);

    expect(tester.takeException(), isNull);
    expect(
      find.textContaining('Cada 2 semanas (Lun-Mar-Mié-Jue-Vie-Sáb-Dom)'),
      findsOneWidget,
    );
  });

  testWidgets('una lista larga de tareas programadas muestra todas', (
    tester,
  ) async {
    final tareas = [
      for (var i = 1; i <= 30; i++) _tp(i, tipo: TipoFrecuencia.diaria),
    ];
    final vm = _vm(
      opcionales: tareas,
      catalogo: {for (var i = 1; i <= 30; i++) i: _tarea(i, 'Tarea $i')},
    );

    tester.view.physicalSize = const Size(720, 20000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(child: TareasCard(viewModel: vm)),
        ),
      ),
    );

    expect(find.byType(TaskScheduleLine), findsNWidgets(30));
  });

  testWidgets('sin tareas no hay líneas de frecuencia', (tester) async {
    await _pump(tester, _vm());
    expect(find.byType(TaskScheduleLine), findsNothing);
  });

  group('TaskScheduleLine', () {
    testWidgets('sin textos no dibuja nada', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: TaskScheduleLine())),
      );
      expect(find.byType(Text), findsNothing);
    });

    testWidgets('solo frecuencia, sin estado', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: TaskScheduleLine(frequencyInfo: 'Diaria')),
        ),
      );
      expect(find.text('Diaria'), findsOneWidget);
    });

    testWidgets('estado y frecuencia separados por un punto medio', (
      tester,
    ) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: TaskScheduleLine(
              schedulingInfo: 'Hoy',
              frequencyInfo: 'Diaria',
            ),
          ),
        ),
      );
      expect(find.text('Hoy · Diaria'), findsOneWidget);
    });
  });
}
