/// The Linux Secret Service (gnome-keyring, KeePassXC, KWallet's Secret
/// Service) through libsecret, called with `dart:ffi`.
///
/// libsecret (`libsecret-1.so.0`) is installed with every desktop that runs a
/// Secret Service; its command-line tool `secret-tool` is a package of its
/// own that most do not install, which is why the store does not go through
/// it. An item is a password of the generic schema, found by two attributes,
/// `service` and `handle` — the attributes `secret-tool store service <s>
/// handle <h>` writes, so items an earlier version stored through the tool are
/// read and replaced alike (the schema does not match its name,
/// `SECRET_SCHEMA_DONT_MATCH_NAME`).
///
/// Every call is synchronous in libsecret and may wait for the keyring (an
/// unlock prompt); the store runs it on an isolate of its own under a
/// timeout, so a keyring that waits answers as not available instead of
/// blocking the program.
library;

import 'dart:ffi';
import 'dart:isolate';

import 'package:ffi/ffi.dart';

/// libsecret's library file.
const String tomLibsecretLibrary = 'libsecret-1.so.0';

/// GLib's library file (the attribute table).
const String tomGlibLibrary = 'libglib-2.0.so.0';

/// A call of the Secret Service that failed: libsecret's error, or a library
/// that cannot be opened.
class TomSecretServiceException implements Exception {
  /// The failure, never a secret.
  const TomSecretServiceException(this.message);

  /// What failed.
  final String message;

  @override
  String toString() => 'TomSecretServiceException: $message';
}

/// The items of one service in the Secret Service, by handle.
abstract final class TomLinuxSecretService {
  /// Whether libsecret can be opened on this machine.
  static bool get libraryPresent {
    try {
      DynamicLibrary.open(tomLibsecretLibrary);
      DynamicLibrary.open(tomGlibLibrary);
      return true;
    } on Object {
      return false;
    }
  }

  /// The password of [service]'s item [handle], or null when there is none.
  static Future<String?> lookup(
    String service,
    String handle, {
    required Duration timeout,
  }) => Isolate.run(() => _lookup(service, handle)).timeout(timeout);

  /// Stores [password] as [service]'s item [handle] in the default
  /// collection, labelled [label], replacing any item it had.
  static Future<void> store(
    String service,
    String handle,
    String password, {
    required String label,
    required Duration timeout,
  }) => Isolate.run(
    () => _store(service, handle, password, label),
  ).timeout(timeout);

  /// Deletes [service]'s item [handle]; nothing when there is none.
  static Future<void> clear(
    String service,
    String handle, {
    required Duration timeout,
  }) => Isolate.run(() => _clear(service, handle)).timeout(timeout);
}

// ── The binding, used on the call's own isolate ────────────────────────────

const int _schemaDontMatchName = 1 << 1;
const int _attributeString = 0;

final class _SchemaAttribute extends Struct {
  external Pointer<Utf8> name;

  @Int32()
  external int type;
}

/// `SecretSchema`.
final class _Schema extends Struct {
  external Pointer<Utf8> name;

  @Int32()
  external int flags;

  @Array(32)
  external Array<_SchemaAttribute> attributes;

  @Int32()
  external int reserved;

  external Pointer<Void> reserved1;
  external Pointer<Void> reserved2;
  external Pointer<Void> reserved3;
  external Pointer<Void> reserved4;
  external Pointer<Void> reserved5;
  external Pointer<Void> reserved6;
  external Pointer<Void> reserved7;
}

/// `GError`.
final class _GError extends Struct {
  @Uint32()
  external int domain;

  @Int32()
  external int code;

  external Pointer<Utf8> message;
}

typedef _HashFn = Uint32 Function(Pointer<Void>);
typedef _EqualFn = Int32 Function(Pointer<Void>, Pointer<Void>);

/// One call's native state: the libraries, the schema and the attribute
/// table, freed by [release].
final class _Call {
  _Call(String service, String handle)
    : _secret = DynamicLibrary.open(tomLibsecretLibrary),
      _glib = DynamicLibrary.open(tomGlibLibrary) {
    schema = calloc<_Schema>();
    schema.ref
      ..name = _keep('org.freedesktop.Secret.Generic')
      ..flags = _schemaDontMatchName;
    schema.ref.attributes[0]
      ..name = _keep('service')
      ..type = _attributeString;
    schema.ref.attributes[1]
      ..name = _keep('handle')
      ..type = _attributeString;

    final newTable = _glib
        .lookupFunction<
          Pointer<Void> Function(
            Pointer<NativeFunction<_HashFn>>,
            Pointer<NativeFunction<_EqualFn>>,
          ),
          Pointer<Void> Function(
            Pointer<NativeFunction<_HashFn>>,
            Pointer<NativeFunction<_EqualFn>>,
          )
        >('g_hash_table_new');
    final insert = _glib
        .lookupFunction<
          Int32 Function(Pointer<Void>, Pointer<Void>, Pointer<Void>),
          int Function(Pointer<Void>, Pointer<Void>, Pointer<Void>)
        >('g_hash_table_insert');
    attributes = newTable(
      _glib.lookup<NativeFunction<_HashFn>>('g_str_hash'),
      _glib.lookup<NativeFunction<_EqualFn>>('g_str_equal'),
    );
    insert(attributes, _keep('service').cast(), _keep(service).cast());
    insert(attributes, _keep('handle').cast(), _keep(handle).cast());
    error = calloc<Pointer<_GError>>();
  }

  final DynamicLibrary _secret;
  final DynamicLibrary _glib;
  final List<Pointer<Utf8>> _strings = [];
  late final Pointer<_Schema> schema;
  late final Pointer<Void> attributes;
  late final Pointer<Pointer<_GError>> error;

  DynamicLibrary get secret => _secret;

  Pointer<Utf8> _keep(String text) {
    final native = text.toNativeUtf8();
    _strings.add(native);
    return native;
  }

  /// Throws libsecret's error, if the call set one.
  void check(String what) {
    final failure = error.value;
    if (failure == nullptr) return;
    final message = failure.ref.message.toDartString();
    _glib.lookupFunction<
      Void Function(Pointer<_GError>),
      void Function(Pointer<_GError>)
    >('g_error_free')(failure);
    error.value = nullptr;
    throw TomSecretServiceException('$what: $message');
  }

  void release() {
    _glib.lookupFunction<
      Void Function(Pointer<Void>),
      void Function(Pointer<Void>)
    >('g_hash_table_unref')(attributes);
    for (final s in _strings) {
      calloc.free(s);
    }
    calloc
      ..free(schema)
      ..free(error);
  }
}

String? _lookup(String service, String handle) {
  final call = _Call(service, handle);
  try {
    final lookup = call.secret
        .lookupFunction<
          Pointer<Utf8> Function(
            Pointer<_Schema>,
            Pointer<Void>,
            Pointer<Void>,
            Pointer<Pointer<_GError>>,
          ),
          Pointer<Utf8> Function(
            Pointer<_Schema>,
            Pointer<Void>,
            Pointer<Void>,
            Pointer<Pointer<_GError>>,
          )
        >('secret_password_lookupv_sync');
    final found = lookup(call.schema, call.attributes, nullptr, call.error);
    call.check('lookup');
    if (found == nullptr) return null;
    final password = found.toDartString();
    // secret_password_free overwrites the password before it frees it.
    call.secret.lookupFunction<
      Void Function(Pointer<Utf8>),
      void Function(Pointer<Utf8>)
    >('secret_password_free')(found);
    return password;
  } finally {
    call.release();
  }
}

void _store(String service, String handle, String password, String label) {
  final call = _Call(service, handle);
  final nativeLabel = label.toNativeUtf8();
  final nativePassword = password.toNativeUtf8();
  try {
    final store = call.secret
        .lookupFunction<
          Int32 Function(
            Pointer<_Schema>,
            Pointer<Void>,
            Pointer<Utf8>,
            Pointer<Utf8>,
            Pointer<Utf8>,
            Pointer<Void>,
            Pointer<Pointer<_GError>>,
          ),
          int Function(
            Pointer<_Schema>,
            Pointer<Void>,
            Pointer<Utf8>,
            Pointer<Utf8>,
            Pointer<Utf8>,
            Pointer<Void>,
            Pointer<Pointer<_GError>>,
          )
        >('secret_password_storev_sync');
    final stored = store(
      call.schema,
      call.attributes,
      nullptr, // the default collection
      nativeLabel,
      nativePassword,
      nullptr,
      call.error,
    );
    call.check('store');
    if (stored == 0) {
      throw const TomSecretServiceException('store: not stored');
    }
  } finally {
    final length = nativePassword.length;
    nativePassword.cast<Uint8>().asTypedList(length).fillRange(0, length, 0);
    calloc
      ..free(nativePassword)
      ..free(nativeLabel);
    call.release();
  }
}

void _clear(String service, String handle) {
  final call = _Call(service, handle);
  try {
    final clear = call.secret
        .lookupFunction<
          Int32 Function(
            Pointer<_Schema>,
            Pointer<Void>,
            Pointer<Void>,
            Pointer<Pointer<_GError>>,
          ),
          int Function(
            Pointer<_Schema>,
            Pointer<Void>,
            Pointer<Void>,
            Pointer<Pointer<_GError>>,
          )
        >('secret_password_clearv_sync');
    // FALSE without an error: there was nothing to delete.
    clear(call.schema, call.attributes, nullptr, call.error);
    call.check('clear');
  } finally {
    call.release();
  }
}
