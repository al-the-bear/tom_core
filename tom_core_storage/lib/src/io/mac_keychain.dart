// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// A program's secrets on macOS in one keychain item it makes itself
/// (`SecItemAdd`, through FFI), so the item's access list trusts that
/// program alone: another program asking for it gets the system's prompt,
/// and an update of an ad-hoc signed program prompts once, not once per
/// secret. Items the `security` command line made trust `/usr/bin/security`,
/// so any program of the user reads them without a prompt; those of a
/// service are moved into the program's item and deleted
/// ([TomMacKeychainItem.migrate], [TomMacLegacyKeychain]).
library;

import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

/// A keychain call that failed.
final class TomMacKeychainException implements Exception {
  /// The failure [message] with the keychain's [status].
  const TomMacKeychainException(this.message, this.status);

  /// What failed, in words.
  final String message;

  /// The OSStatus.
  final int status;

  @override
  String toString() => 'TomMacKeychainException: $message (OSStatus $status)';
}

/// The keychain's answer for an item that is not there
/// (`errSecItemNotFound`).
const int tomMacErrSecItemNotFound = -25300;

/// The keychain's answer when a program deletes an item another program
/// made (`errSecInvalidOwnerEdit`).
const int tomMacErrSecInvalidOwnerEdit = -25244;

const int _errSecDuplicateItem = -25299;
const int _errSecInteractionNotAllowed = -25308;
const int _errSecUserCanceled = -128;
const int _errSecAuthFailed = -25293;

/// What [status] means, for a message.
String tomMacKeychainStatusText(int status) => switch (status) {
  tomMacErrSecItemNotFound => 'the item is not there',
  _errSecInteractionNotAllowed =>
    'the keychain is locked, or asks for an approval this session cannot '
        'show (an SSH login)',
  _errSecUserCanceled ||
  _errSecAuthFailed => 'access was refused at the keychain prompt',
  _ => 'the keychain did not answer',
};

/// The start of a program item's account for [service]:
/// `<service>.program.`.
String tomMacProgramAccountPrefix(String service) => '$service.program.';

/// One program's secrets in one keychain item it makes itself: a JSON
/// object `{version: 1, items: {handle: value}}`. Each call reads the item
/// afresh and writes it back with `SecItemUpdate`, which keeps its access
/// list. macOS only.
final class TomMacKeychainItem {
  /// The item [service] / [account] (labelled [label]) of the keychain
  /// [keychainPath] (null: the default keychain; tests use a scratch one).
  TomMacKeychainItem({
    required this.service,
    required this.account,
    required this.label,
    this.keychainPath,
  });

  /// The item's service.
  final String service;

  /// The item's account.
  final String account;

  /// The item's label, as Keychain Access shows it.
  final String label;

  /// A keychain file other than the default one, or null.
  final String? keychainPath;

  TomMacKeychain get _mac => TomMacKeychain.instance;

  Map<String, String>? _decode(Uint8List bytes) {
    try {
      final json = jsonDecode(utf8.decode(bytes));
      if (json is! Map || json['items'] is! Map) return null;
      return {
        for (final MapEntry(:key, :value) in (json['items'] as Map).entries)
          if (key is String && value is String) key: value,
      };
    } on FormatException {
      return null;
    } finally {
      bytes.fillRange(0, bytes.length, 0);
    }
  }

  Uint8List _encode(Map<String, String> items) => Uint8List.fromList(
    utf8.encode(jsonEncode({'version': 1, 'items': items})),
  );

  /// Every secret of the item (empty when it is not there).
  Map<String, String> readAll() {
    final (status, bytes) = _mac.read(service, account, keychainPath);
    if (status == tomMacErrSecItemNotFound) return {};
    if (status != 0 || bytes == null) {
      throw TomMacKeychainException(
        'the keychain item $account could not be read: '
        '${tomMacKeychainStatusText(status)}',
        status,
      );
    }
    final items = _decode(bytes);
    if (items == null) {
      throw TomMacKeychainException(
        'the keychain item $account is not a program item of this format',
        0,
      );
    }
    return items;
  }

  /// Replaces the item's secrets by [items].
  void writeAll(Map<String, String> items) {
    final bytes = _encode(items);
    try {
      var status = _mac.update(service, account, bytes, keychainPath);
      if (status == tomMacErrSecItemNotFound) {
        status = _mac.add(service, account, bytes, label, keychainPath);
        // Another process of the same program made it meanwhile.
        if (status == _errSecDuplicateItem) {
          status = _mac.update(service, account, bytes, keychainPath);
        }
      }
      if (status != 0) {
        throw TomMacKeychainException(
          'the keychain item $account could not be written: '
          '${tomMacKeychainStatusText(status)}',
          status,
        );
      }
    } finally {
      bytes.fillRange(0, bytes.length, 0);
    }
  }

  /// The secret [handle], or null.
  String? read(String handle) => readAll()[handle];

  /// Keeps [value] as [handle].
  void write(String handle, String value) {
    final items = readAll();
    if (items[handle] == value) return;
    writeAll(items..[handle] = value);
  }

  /// Forgets [handle].
  void delete(String handle) {
    final items = readAll();
    if (items.remove(handle) == null) return;
    writeAll(items);
  }

  /// Deletes the whole item; answers whether it was there. An item another
  /// program made refuses this program's delete
  /// ([tomMacErrSecInvalidOwnerEdit]): it throws then.
  bool deleteItem() {
    final status = _mac.delete(service, account, keychainPath);
    if (status == 0) return true;
    if (status == tomMacErrSecItemNotFound) return false;
    throw TomMacKeychainException(
      'the keychain item $account could not be deleted: '
      '${tomMacKeychainStatusText(status)}',
      status,
    );
  }

  /// Whether the item can be read now without a prompt (or is not there
  /// yet, and can be made).
  bool isAvailable() {
    final (status, bytes) = _mac.read(service, account, keychainPath);
    bytes?.fillRange(0, bytes.length, 0);
    return status == 0 || status == tomMacErrSecItemNotFound;
  }

  /// Moves the legacy items of [legacy] that [owns] picks into this item
  /// and deletes them from the keychain; answers the handles moved. An item
  /// this item holds already keeps its value (the newer one), the legacy
  /// one is deleted all the same. The item's own account is never moved.
  Future<List<String>> migrate(
    TomMacLegacyKeychain legacy,
    bool Function(String handle) owns,
  ) async {
    final handles = [
      for (final h in await legacy.handles())
        if (h != account && owns(h)) h,
    ];
    if (handles.isEmpty) return const [];
    final items = readAll();
    final moved = <String>[];
    for (final h in handles) {
      final value = await legacy.read(h);
      if (value == null) continue;
      items.putIfAbsent(h, () => value);
      moved.add(h);
    }
    writeAll(items);
    // Deleted only once the new item holds them.
    for (final h in moved) {
      await legacy.delete(h);
    }
    return moved;
  }
}

/// The items the `security` command line made for [service] (the handle as
/// the account, the value as base64 of its UTF-8 bytes, as
/// `TomDesktopSecretStore` wrote them before it kept a program item). Their
/// access list trusts `/usr/bin/security`, so `security` reads them without
/// a prompt: that is how they are moved. The program items of the service
/// are none of them: an account starting `<service>.program.`
/// ([tomMacProgramAccountPrefix]), and those [programItem] names.
final class TomMacLegacyKeychain {
  /// The legacy items of [service] in the keychain [keychainPath] (null:
  /// the default keychain search list).
  const TomMacLegacyKeychain({
    required this.service,
    this.keychainPath,
    this.programItem,
  });

  /// The items' service.
  final String service;

  /// Which further accounts of the service are program items (named
  /// otherwise than [tomMacProgramAccountPrefix] names them), or null.
  final bool Function(String account)? programItem;

  /// Whether [account] is a program item of the service, not a legacy one.
  bool isProgramItem(String account) =>
      account.startsWith(tomMacProgramAccountPrefix(service)) ||
      (programItem?.call(account) ?? false);

  /// A keychain file, or null.
  final String? keychainPath;

  static const _security = '/usr/bin/security';

  List<String> get _path => [?keychainPath];

  /// The handles of the service's generic-password items (attributes only:
  /// no secret is read).
  Future<List<String>> handles() async {
    final r = await Process.run(_security, ['dump-keychain', ..._path]);
    if (r.exitCode != 0) return const [];
    final found = <String>[];
    for (final item in '${r.stdout}'.split('keychain: ').skip(1)) {
      if (!item.contains('class: "genp"')) continue;
      final svce = RegExp(r'"svce"<blob>="([^"]*)"').firstMatch(item);
      final account = RegExp(r'"acct"<blob>="([^"]*)"').firstMatch(item);
      if (svce?[1] == service &&
          account != null &&
          !isProgramItem(account[1]!)) {
        found.add(account[1]!);
      }
    }
    return found;
  }

  /// The value of [handle], or null when it is not there or does not read.
  Future<String?> read(String handle) async {
    final r = await Process.run(_security, [
      'find-generic-password',
      '-a',
      handle,
      '-s',
      service,
      '-w',
      ..._path,
    ]);
    if (r.exitCode != 0) return null;
    try {
      return utf8.decode(base64.decode('${r.stdout}'.trim()));
    } on FormatException {
      return null;
    }
  }

  /// Deletes [handle].
  Future<void> delete(String handle) async {
    await Process.run(_security, [
      'delete-generic-password',
      '-a',
      handle,
      '-s',
      service,
      ..._path,
    ]);
  }
}

// ---------------------------------------------------------------- FFI

const int _kCFStringEncodingUTF8 = 0x08000100;

typedef _CFStringCreateN =
    Pointer<Void> Function(Pointer<Void>, Pointer<Utf8>, Uint32);
typedef _CFStringCreateD =
    Pointer<Void> Function(Pointer<Void>, Pointer<Utf8>, int);
typedef _CFDataCreateN =
    Pointer<Void> Function(Pointer<Void>, Pointer<Uint8>, Long);
typedef _CFDataCreateD =
    Pointer<Void> Function(Pointer<Void>, Pointer<Uint8>, int);
typedef _CFDictionaryCreateN =
    Pointer<Void> Function(
      Pointer<Void>,
      Pointer<Pointer<Void>>,
      Pointer<Pointer<Void>>,
      Long,
      Pointer<Void>,
      Pointer<Void>,
    );
typedef _CFDictionaryCreateD =
    Pointer<Void> Function(
      Pointer<Void>,
      Pointer<Pointer<Void>>,
      Pointer<Pointer<Void>>,
      int,
      Pointer<Void>,
      Pointer<Void>,
    );
typedef _CFArrayCreateN =
    Pointer<Void> Function(
      Pointer<Void>,
      Pointer<Pointer<Void>>,
      Long,
      Pointer<Void>,
    );
typedef _CFArrayCreateD =
    Pointer<Void> Function(
      Pointer<Void>,
      Pointer<Pointer<Void>>,
      int,
      Pointer<Void>,
    );
typedef _SecQueryN = Int32 Function(Pointer<Void>, Pointer<Pointer<Void>>);
typedef _SecQueryD = int Function(Pointer<Void>, Pointer<Pointer<Void>>);
typedef _SecUpdateN = Int32 Function(Pointer<Void>, Pointer<Void>);
typedef _SecUpdateD = int Function(Pointer<Void>, Pointer<Void>);
typedef _SecDeleteN = Int32 Function(Pointer<Void>);
typedef _SecDeleteD = int Function(Pointer<Void>);
typedef _SecKeychainOpenN =
    Int32 Function(Pointer<Utf8>, Pointer<Pointer<Void>>);
typedef _SecKeychainOpenD = int Function(Pointer<Utf8>, Pointer<Pointer<Void>>);

/// The few CoreFoundation and Security calls a program's keychain item
/// needs: generic-password items of a service, made by the calling process
/// (`SecItemAdd` without an access object, so the access list trusts that
/// process's program alone), read, updated in place (the access list kept)
/// and deleted. macOS only.
final class TomMacKeychain {
  TomMacKeychain._()
    : _cf = DynamicLibrary.open(
        '/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation',
      ),
      _sec = DynamicLibrary.open(
        '/System/Library/Frameworks/Security.framework/Security',
      );

  /// The one instance.
  static final TomMacKeychain instance = TomMacKeychain._();

  final DynamicLibrary _cf;
  final DynamicLibrary _sec;

  late final _stringCreate = _cf
      .lookupFunction<_CFStringCreateN, _CFStringCreateD>(
        'CFStringCreateWithCString',
      );
  late final _dataCreate = _cf.lookupFunction<_CFDataCreateN, _CFDataCreateD>(
    'CFDataCreate',
  );
  late final _dictionaryCreate = _cf
      .lookupFunction<_CFDictionaryCreateN, _CFDictionaryCreateD>(
        'CFDictionaryCreate',
      );
  late final _arrayCreate = _cf
      .lookupFunction<_CFArrayCreateN, _CFArrayCreateD>('CFArrayCreate');
  late final _release = _cf
      .lookupFunction<
        Void Function(Pointer<Void>),
        void Function(Pointer<Void>)
      >('CFRelease');
  late final _dataLength = _cf
      .lookupFunction<
        Long Function(Pointer<Void>),
        int Function(Pointer<Void>)
      >('CFDataGetLength');
  late final _dataBytes = _cf
      .lookupFunction<
        Pointer<Uint8> Function(Pointer<Void>),
        Pointer<Uint8> Function(Pointer<Void>)
      >('CFDataGetBytePtr');
  late final _itemAdd = _sec.lookupFunction<_SecQueryN, _SecQueryD>(
    'SecItemAdd',
  );
  late final _itemCopyMatching = _sec.lookupFunction<_SecQueryN, _SecQueryD>(
    'SecItemCopyMatching',
  );
  late final _itemUpdate = _sec.lookupFunction<_SecUpdateN, _SecUpdateD>(
    'SecItemUpdate',
  );
  late final _itemDelete = _sec.lookupFunction<_SecDeleteN, _SecDeleteD>(
    'SecItemDelete',
  );
  late final _keychainOpen = _sec
      .lookupFunction<_SecKeychainOpenN, _SecKeychainOpenD>('SecKeychainOpen');

  Pointer<Void> _constant(DynamicLibrary lib, String name) =>
      lib.lookup<Pointer<Void>>(name).value;

  Pointer<Void> _string(String text, List<Pointer<Void>> owned) {
    final c = text.toNativeUtf8();
    try {
      final s = _stringCreate(nullptr, c, _kCFStringEncodingUTF8);
      owned.add(s);
      return s;
    } finally {
      calloc.free(c);
    }
  }

  Pointer<Void> _data(Uint8List bytes, List<Pointer<Void>> owned) {
    final buffer = calloc<Uint8>(bytes.isEmpty ? 1 : bytes.length);
    try {
      buffer.asTypedList(bytes.length).setAll(0, bytes);
      final data = _dataCreate(nullptr, buffer, bytes.length);
      owned.add(data);
      return data;
    } finally {
      buffer.asTypedList(bytes.length).fillRange(0, bytes.length, 0);
      calloc.free(buffer);
    }
  }

  Pointer<Void> _dictionary(
    Map<Pointer<Void>, Pointer<Void>> entries,
    List<Pointer<Void>> owned,
  ) {
    final keys = calloc<Pointer<Void>>(entries.length);
    final values = calloc<Pointer<Void>>(entries.length);
    try {
      var i = 0;
      for (final MapEntry(:key, :value) in entries.entries) {
        keys[i] = key;
        values[i] = value;
        i++;
      }
      final dictionary = _dictionaryCreate(
        nullptr,
        keys,
        values,
        entries.length,
        _cf.lookup<Void>('kCFTypeDictionaryKeyCallBacks'),
        _cf.lookup<Void>('kCFTypeDictionaryValueCallBacks'),
      );
      owned.add(dictionary);
      return dictionary;
    } finally {
      calloc
        ..free(keys)
        ..free(values);
    }
  }

  /// A query for the item [service] / [account], with [extra] entries; every object
  /// it made is in [owned], released by the caller.
  Pointer<Void> _query(
    String service,
    String account,
    String? keychainPath,
    List<Pointer<Void>> owned, {
    Map<Pointer<Void>, Pointer<Void>> extra = const {},
    bool forAdd = false,
  }) {
    final entries = <Pointer<Void>, Pointer<Void>>{
      _constant(_sec, 'kSecClass'): _constant(_sec, 'kSecClassGenericPassword'),
      _constant(_sec, 'kSecAttrService'): _string(service, owned),
      _constant(_sec, 'kSecAttrAccount'): _string(account, owned),
      ...extra,
    };
    if (keychainPath != null) {
      final ref = calloc<Pointer<Void>>();
      final path = keychainPath.toNativeUtf8();
      try {
        if (_keychainOpen(path, ref) == 0) {
          owned.add(ref.value);
          if (forAdd) {
            entries[_constant(_sec, 'kSecUseKeychain')] = ref.value;
          } else {
            final list = calloc<Pointer<Void>>()..value = ref.value;
            final array = _arrayCreate(
              nullptr,
              list,
              1,
              _cf.lookup<Void>('kCFTypeArrayCallBacks'),
            );
            calloc.free(list);
            owned.add(array);
            entries[_constant(_sec, 'kSecMatchSearchList')] = array;
          }
        }
      } finally {
        calloc
          ..free(ref)
          ..free(path);
      }
    }
    return _dictionary(entries, owned);
  }

  void _releaseAll(List<Pointer<Void>> owned) {
    for (final o in owned.reversed) {
      if (o != nullptr) _release(o);
    }
  }

  /// Makes the item [service] / [account] holding [secret], labelled [label]: its
  /// access list trusts this process's program alone. Answers the OSStatus.
  int add(
    String service,
    String account,
    Uint8List secret,
    String label,
    String? keychainPath,
  ) {
    final owned = <Pointer<Void>>[];
    try {
      final query = _query(
        service,
        account,
        keychainPath,
        owned,
        forAdd: true,
        extra: {
          _constant(_sec, 'kSecValueData'): _data(secret, owned),
          _constant(_sec, 'kSecAttrLabel'): _string(label, owned),
        },
      );
      return _itemAdd(query, nullptr);
    } finally {
      _releaseAll(owned);
    }
  }

  /// Replaces the secret of the item [service] / [account] (its access list kept).
  /// Answers the OSStatus (`errSecItemNotFound` when it is not there).
  int update(
    String service,
    String account,
    Uint8List secret,
    String? keychainPath,
  ) {
    final owned = <Pointer<Void>>[];
    try {
      final query = _query(service, account, keychainPath, owned);
      final change = _dictionary({
        _constant(_sec, 'kSecValueData'): _data(secret, owned),
      }, owned);
      return _itemUpdate(query, change);
    } finally {
      _releaseAll(owned);
    }
  }

  /// The secret of the item [service] / [account] with the OSStatus.
  (int, Uint8List?) read(String service, String account, String? keychainPath) {
    final owned = <Pointer<Void>>[];
    final result = calloc<Pointer<Void>>();
    try {
      final query = _query(
        service,
        account,
        keychainPath,
        owned,
        extra: {
          _constant(_sec, 'kSecReturnData'): _constant(_cf, 'kCFBooleanTrue'),
          _constant(_sec, 'kSecMatchLimit'): _constant(
            _sec,
            'kSecMatchLimitOne',
          ),
        },
      );
      final status = _itemCopyMatching(query, result);
      if (status != 0 || result.value == nullptr) return (status, null);
      final data = result.value;
      owned.add(data);
      final length = _dataLength(data);
      return (0, Uint8List.fromList(_dataBytes(data).asTypedList(length)));
    } finally {
      calloc.free(result);
      _releaseAll(owned);
    }
  }

  /// Deletes the item [service] / [account]; answers the OSStatus.
  int delete(String service, String account, String? keychainPath) {
    final owned = <Pointer<Void>>[];
    try {
      return _itemDelete(_query(service, account, keychainPath, owned));
    } finally {
      _releaseAll(owned);
    }
  }
}
