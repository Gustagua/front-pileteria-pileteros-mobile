// lib/domain/services/app_version.dart
//
// Versión de la app y su comparación (versión mínima obligatoria, SYNC-42).
// Dart puro: se usa tanto con la versión instalada («2.1.5») como con la
// mínima que guarda el servidor en `public.app_versions.min_version`.

/// Versión `mayor.menor.parche[-prelanzamiento][+compilación]`.
///
/// - Las partes que faltan valen 0 (`2.1` = `2.1.0`) y un `v` inicial se ignora.
/// - La compilación (`+3`) no cuenta para comparar, como en semver.
/// - Un prelanzamiento (`2.2.0-beta.1`) es MENOR que la misma versión sin él.
final class AppVersion implements Comparable<AppVersion> {
  const AppVersion(this.major, this.minor, this.patch, {this.preRelease});

  final int major;
  final int minor;
  final int patch;

  /// Texto después del `-` (sin la compilación). `null` si no hay.
  final String? preRelease;

  static final RegExp _pattern = RegExp(
    r'^v?(\d{1,9})(?:\.(\d{1,9}))?(?:\.(\d{1,9}))?'
    r'(?:-([0-9A-Za-z.-]+))?(?:\+[0-9A-Za-z.-]+)?$',
  );

  /// Lee una versión. Devuelve `null` si el texto no tiene ese formato: quien
  /// llama decide qué hacer (la app nunca bloquea por una versión ilegible).
  static AppVersion? tryParse(String? raw) {
    final match = _pattern.firstMatch((raw ?? '').trim());
    if (match == null) return null;
    return AppVersion(
      int.parse(match.group(1)!),
      int.tryParse(match.group(2) ?? '') ?? 0,
      int.tryParse(match.group(3) ?? '') ?? 0,
      preRelease: match.group(4),
    );
  }

  /// true si esta versión es estrictamente menor que [other].
  bool isOlderThan(AppVersion other) => compareTo(other) < 0;

  @override
  int compareTo(AppVersion other) {
    final core = <int>[
      major.compareTo(other.major),
      minor.compareTo(other.minor),
      patch.compareTo(other.patch),
    ].firstWhere((c) => c != 0, orElse: () => 0);
    if (core != 0) return core;

    final a = preRelease;
    final b = other.preRelease;
    if (a == null && b == null) return 0;
    if (a == null) return 1; // sin prelanzamiento es mayor
    if (b == null) return -1;
    return _comparePreRelease(a, b);
  }

  /// Identificadores separados por `.`: los numéricos se comparan como números
  /// y van antes que los de texto; si todos son iguales, el más corto es menor.
  static int _comparePreRelease(String a, String b) {
    final left = a.split('.');
    final right = b.split('.');
    for (var i = 0; i < left.length && i < right.length; i++) {
      final x = left[i];
      final y = right[i];
      final nx = int.tryParse(x);
      final ny = int.tryParse(y);
      final int c;
      if (nx != null && ny != null) {
        c = nx.compareTo(ny);
      } else if (nx != null) {
        c = -1;
      } else if (ny != null) {
        c = 1;
      } else {
        c = x.compareTo(y);
      }
      if (c != 0) return c < 0 ? -1 : 1;
    }
    return left.length.compareTo(right.length).sign;
  }

  @override
  bool operator ==(Object other) =>
      other is AppVersion &&
      other.major == major &&
      other.minor == minor &&
      other.patch == patch &&
      other.preRelease == preRelease;

  @override
  int get hashCode => Object.hash(major, minor, patch, preRelease);

  @override
  String toString() =>
      '$major.$minor.$patch${preRelease == null ? '' : '-$preRelease'}';
}
