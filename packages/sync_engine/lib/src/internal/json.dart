import 'dart:convert';

/// Copia profunda de un JSON. Lanza [JsonUnsupportedObjectError] si [value]
/// tiene algo que no se puede codificar (una fecha, un objeto, un ciclo).
Map<String, Object?> copyJsonMap(Map<String, Object?> value) {
  final copy = jsonDecode(jsonEncode(value));
  return (copy as Map).cast<String, Object?>();
}

/// Igualdad profunda entre dos valores JSON.
bool jsonEquals(Object? a, Object? b) {
  if (a is Map && b is Map) {
    if (a.length != b.length) return false;
    for (final key in a.keys) {
      if (!b.containsKey(key) || !jsonEquals(a[key], b[key])) return false;
    }
    return true;
  }
  if (a is List && b is List) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!jsonEquals(a[i], b[i])) return false;
    }
    return true;
  }
  return a == b;
}

/// Normaliza una fecha a UTC. El modelo guarda y compara siempre en UTC.
DateTime? utcOrNull(DateTime? value) => value?.toUtc();
