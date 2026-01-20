/// Extensiones de utilidad para tipos comunes.
library;

extension StringX on String {
  /// Capitaliza la primera letra.
  String get capitalized {
    if (isEmpty) return this;
    return '${this[0].toUpperCase()}${substring(1)}';
  }

  /// Convierte a título (cada palabra capitalizada).
  String get titleCase {
    if (isEmpty) return this;
    return split(' ').map((word) => word.capitalized).join(' ');
  }

  /// Trunca con ellipsis si excede maxLength.
  String truncate(int maxLength, {String suffix = '...'}) {
    if (length <= maxLength) return this;
    return '${substring(0, maxLength - suffix.length)}$suffix';
  }
}

extension DateTimeX on DateTime {
  /// Formato corto: dd/MM/yyyy
  String get shortDate {
    return '${day.toString().padLeft(2, '0')}/'
        '${month.toString().padLeft(2, '0')}/'
        '$year';
  }

  /// Formato con hora: dd/MM/yyyy HH:mm
  String get shortDateTime {
    return '$shortDate ${hour.toString().padLeft(2, '0')}:'
        '${minute.toString().padLeft(2, '0')}';
  }

  /// Solo hora: HH:mm
  String get timeOnly {
    return '${hour.toString().padLeft(2, '0')}:'
        '${minute.toString().padLeft(2, '0')}';
  }

  /// Inicio del día (00:00:00)
  DateTime get startOfDay => DateTime(year, month, day);

  /// Fin del día (23:59:59)
  DateTime get endOfDay => DateTime(year, month, day, 23, 59, 59);

  /// True si es el mismo día que other
  bool isSameDay(DateTime other) {
    return year == other.year && month == other.month && day == other.day;
  }

  /// True si es hoy
  bool get isToday => isSameDay(DateTime.now());

  /// True si es ayer
  bool get isYesterday {
    final yesterday = DateTime.now().subtract(const Duration(days: 1));
    return isSameDay(yesterday);
  }
}

extension DoubleX on double {
  /// Formatea con N decimales, quitando trailing zeros.
  String toCleanString([int decimals = 2]) {
    final formatted = toStringAsFixed(decimals);
    if (!formatted.contains('.')) return formatted;

    var result = formatted;
    while (result.endsWith('0')) {
      result = result.substring(0, result.length - 1);
    }
    if (result.endsWith('.')) {
      result = result.substring(0, result.length - 1);
    }
    return result;
  }
}

extension ListX<T> on List<T> {
  /// Retorna el primer elemento que cumple test, o null si no existe.
  T? firstWhereOrNull(bool Function(T) test) {
    for (final element in this) {
      if (test(element)) return element;
    }
    return null;
  }

  /// Agrupa elementos por una key.
  Map<K, List<T>> groupBy<K>(K Function(T) keySelector) {
    final map = <K, List<T>>{};
    for (final element in this) {
      final key = keySelector(element);
      (map[key] ??= []).add(element);
    }
    return map;
  }
}
