import 'dart:convert';
import 'dart:math';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Where the database key is persisted. Implement this to use your own vault.
abstract class KeyStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

/// Android Keystore / iOS Keychain backed [KeyStore].
class SecureKeyStore implements KeyStore {
  const SecureKeyStore([
    this._storage = const FlutterSecureStorage(
      // Never wipe the key on a read error: the database would be lost.
      aOptions: AndroidOptions(resetOnError: false),
      iOptions: IOSOptions(
        accessibility: KeychainAccessibility.first_unlock_this_device,
      ),
    ),
  ]);

  final FlutterSecureStorage _storage;

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String value) =>
      _storage.write(key: key, value: value);

  @override
  Future<void> delete(String key) => _storage.delete(key: key);
}

/// Thrown when an encrypted database exists but its key is gone.
class KeyUnavailableException implements Exception {
  const KeyUnavailableException(this.databaseName);

  final String databaseName;

  @override
  String toString() =>
      'KeyUnavailableException: "$databaseName" exists but no key is stored '
      'for it. Delete the database file or supply customPassword.';
}

/// Creates and retrieves one random 256-bit key per database.
class KeyManager {
  KeyManager({KeyStore store = const SecureKeyStore(), Random? random})
    : _store = store,
      _random = random ?? Random.secure();

  final KeyStore _store;
  final Random _random;

  // Shared so concurrent opens cannot create two different keys.
  static final Map<String, Future<String>> _pending = {};

  static String storageKeyFor(String databaseName) =>
      'encrypted_floor.key.$databaseName';

  /// 32 random bytes, base64url encoded.
  String generateKey() =>
      base64UrlEncode(List<int>.generate(32, (_) => _random.nextInt(256)));

  /// Returns the stored key, creating it only if [createIfMissing] is true.
  Future<String> getOrCreateKey(
    String databaseName, {
    bool createIfMissing = true,
  }) {
    final running = _pending[databaseName];
    if (running != null) return running;
    final future = _load(databaseName, createIfMissing);
    _pending[databaseName] = future;
    return future.whenComplete(() {
      _pending.remove(databaseName);
    });
  }

  Future<String> _load(String databaseName, bool createIfMissing) async {
    final storageKey = storageKeyFor(databaseName);
    final existing = await _store.read(storageKey);
    if (existing != null && existing.isNotEmpty) return existing;
    if (!createIfMissing) throw KeyUnavailableException(databaseName);
    final key = generateKey();
    await _store.write(storageKey, key);
    return key;
  }

  /// Destroys the key. The database can never be opened again afterwards.
  Future<void> deleteKey(String databaseName) =>
      _store.delete(storageKeyFor(databaseName));
}
