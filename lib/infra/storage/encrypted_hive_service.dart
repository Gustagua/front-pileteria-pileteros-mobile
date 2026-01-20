import 'package:hive_flutter/hive_flutter.dart';

/// Servicio para manejar Hive boxes cifradas.
///
/// Las boxes cifradas contienen datos sensibles de la cola de reportes
/// que requieren la clave derivada de LUS para abrirse.
class EncryptedHiveService {
  static final EncryptedHiveService _instance = EncryptedHiveService._internal();
  factory EncryptedHiveService() => _instance;
  EncryptedHiveService._internal();

  bool _isOpen = false;
  
  /// Indica si las boxes cifradas están abiertas.
  bool get isOpen => _isOpen;

  /// Abre las boxes cifradas con la clave proporcionada.
  ///
  /// La clave debe ser de 32 bytes (256 bits).
  Future<void> openEncryptedBoxes(List<int> encryptionKey) async {
    if (_isOpen) return;

    // Crear cipher con la clave
    final cipher = HiveAesCipher(encryptionKey);

    // Box cifrada para cola de reportes firmados
    // TODO: Definir modelo específico cuando se implemente cola firmada
    if (!Hive.isBoxOpen('signed_queue')) {
      await Hive.openBox<dynamic>(
        'signed_queue',
        encryptionCipher: cipher,
      );
    }

    // Box cifrada para credenciales temporales
    if (!Hive.isBoxOpen('encrypted_credentials')) {
      await Hive.openBox<dynamic>(
        'encrypted_credentials',
        encryptionCipher: cipher,
      );
    }

    _isOpen = true;
  }

  /// Cierra las boxes cifradas.
  Future<void> closeEncryptedBoxes() async {
    if (!_isOpen) return;

    if (Hive.isBoxOpen('signed_queue')) {
      await Hive.box('signed_queue').close();
    }

    if (Hive.isBoxOpen('encrypted_credentials')) {
      await Hive.box('encrypted_credentials').close();
    }

    _isOpen = false;
  }

  /// Obtiene la box de cola firmada (debe estar abierta).
  Box<dynamic> get signedQueueBox {
    if (!_isOpen) {
      throw StateError('Encrypted boxes not open. Call openEncryptedBoxes first.');
    }
    return Hive.box('signed_queue');
  }

  /// Obtiene la box de credenciales cifradas (debe estar abierta).
  Box<dynamic> get encryptedCredentialsBox {
    if (!_isOpen) {
      throw StateError('Encrypted boxes not open. Call openEncryptedBoxes first.');
    }
    return Hive.box('encrypted_credentials');
  }
}
