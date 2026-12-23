// Una tarea programada que nunca se hizo figura como atrasada, sin número de
// días: «Nunca realizada» (#129).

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
  TipoFrecuencia? tipo = TipoFrecuencia.semanal,
  DateTime? ultima,
}) => TareaPiscina(
  tareaId: id,
  piscinaId: 7,
  obligatorio: false,
  tipoFrecuencia: tipo,
  ultimaEjecucion: ultima,
);

/// Un view model cuyas listas salen de agrupar las tareas con el servicio real.
_FakeViewModel _vm(List<TareaPiscina> tareas, Map<int, Tarea> catalogo) {
  const service = TaskSchedulePresenter();
  final grupos = service.groupByClassification(tareas, DateTime.now());
  final vm = _FakeViewModel();
  when(
    () => vm.tareasAtrasadas,
  ).thenReturn(grupos[TaskClassification.overdue]!);
  when(() => vm.tareasHoy).thenReturn(grupos[TaskClassification.today]!);
  when(() => vm.tareasOpcionales).thenReturn([
    ...grupos[TaskClassification.completedToday]!,
    ...grupos[TaskClassification.upcoming]!,
    ...grupos[TaskClassification.optional]!,
  ]);
  when(() => vm.tareasCompletadasHoy).thenReturn(const []);
  when(() => vm.schedulePresenter).thenReturn(service);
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
  tester.view.physicalSize = const Size(720, 6000);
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
    'la tarea que nunca se hizo va en «Atrasadas» como «Nunca realizada»',
    (tester) async {
      final vm = _vm([_tp(1), _tp(2, tipo: TipoFrecuencia.diaria)], {
        1: _tarea(1, 'Barrefondo'),
        2: _tarea(2, 'Skimmers'),
      });

      await _pump(tester, vm);

      expect(find.text('Atrasadas'), findsOneWidget);
      expect(find.text('Programadas para hoy'), findsNothing);
      expect(find.byIcon(Icons.warning_amber_rounded), findsOneWidget);
      expect(find.text('Nunca realizada · Semanal'), findsOneWidget);
      expect(find.text('Nunca realizada · Diaria'), findsOneWidget);
      // Sin número de días inventado: ni «0 días» ni el 999 del servidor.
      expect(find.textContaining('0 días'), findsNothing);
      expect(find.textContaining('999'), findsNothing);
      expect(find.textContaining('Atrasada '), findsNothing);
      expect(find.text('Hoy · Semanal'), findsNothing);
    },
  );

  testWidgets('la nunca hecha convive con una atrasada con número de días', (
    tester,
  ) async {
    final vm = _vm(
      [
        _tp(
          1,
          tipo: TipoFrecuencia.cadaXDias,
          ultima: DateTime.now().subtract(const Duration(days: 5)),
        ),
        _tp(2),
      ],
      {1: _tarea(1, 'Barrefondo'), 2: _tarea(2, 'Skimmers')},
    );

    await _pump(tester, vm);

    expect(find.textContaining('Nunca realizada · Semanal'), findsOneWidget);
    expect(find.textContaining('Atrasada 4 días'), findsOneWidget);
    // La nunca realizada se muestra primero.
    final nunca = tester.getTopLeft(find.text('Skimmers')).dy;
    final atrasada = tester.getTopLeft(find.text('Barrefondo')).dy;
    expect(nunca, lessThan(atrasada));
  });

  testWidgets('una tarea sin frecuencia no figura como atrasada', (
    tester,
  ) async {
    final vm = _vm([_tp(1, tipo: null)], {1: _tarea(1, 'Limpiar borde')});

    await _pump(tester, vm);

    expect(find.text('Atrasadas'), findsNothing);
    expect(find.textContaining('Nunca realizada'), findsNothing);
    expect(find.byType(TaskScheduleLine), findsNothing);
  });

  testWidgets('con texto al 200 % y un nombre largo no desborda', (
    tester,
  ) async {
    final vm = _vm([_tp(1)], {
      1: _tarea(
        1,
        'Limpieza profunda del filtro de arena y revisión completa de la bomba',
      ),
    });

    await _pump(tester, vm, textScale: 2);

    expect(tester.takeException(), isNull);
    expect(find.textContaining('Nunca realizada · Semanal'), findsOneWidget);
  });

  testWidgets('muchas tareas nunca hechas se muestran todas', (tester) async {
    final tareas = [for (var i = 1; i <= 30; i++) _tp(i)];
    final vm = _vm(tareas, {
      for (var i = 1; i <= 30; i++) i: _tarea(i, 'Tarea $i'),
    });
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
    expect(find.textContaining('Nunca realizada'), findsNWidgets(30));
  });
}
