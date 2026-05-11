import 'package:flutter/foundation.dart';

import '../../../../infra/notifications/active_visits_tracker.dart';

/// ViewModel para la sección de visitas activas de supervisores.
///
/// Escucha cambios del [ActiveVisitsTracker] y expone listas
/// filtradas de visitas activas y completadas para la UI.
class SupervisorVisitsViewModel extends ChangeNotifier {
  SupervisorVisitsViewModel({required ActiveVisitsTracker tracker})
      : _tracker = tracker {
    _tracker.addListener(_onTrackerChanged);
  }

  final ActiveVisitsTracker _tracker;

  /// Visitas activas (piletero en el hotel).
  List<ActiveVisitState> get activeVisits => _tracker.activeVisits;

  /// Visitas completadas hace menos de 2 horas.
  List<ActiveVisitState> get recentlyCompleted => _tracker.recentlyCompleted;

  /// true si hay algo que mostrar.
  bool get hasData => activeVisits.isNotEmpty || recentlyCompleted.isNotEmpty;

  void _onTrackerChanged() {
    notifyListeners();
  }

  @override
  void dispose() {
    _tracker.removeListener(_onTrackerChanged);
    _tracker.dispose();
    super.dispose();
  }
}
