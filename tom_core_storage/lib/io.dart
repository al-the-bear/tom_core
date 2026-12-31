/// Storage on the local filesystem: [TomLocalFileSystemStorage] (atomic
/// commits through staged temps and a recorded intent) and
/// [TomDirectoryBundleMedium] (a keyed file medium over a directory). Imports
/// `dart:io`, so a web build cannot link it.
library;

export 'src/io/desktop_secret_store.dart';
export 'src/io/linux_secret_service.dart';
export 'src/io/directory_medium.dart';
export 'src/io/git_clones.dart';
export 'src/io/mac_keychain.dart';
export 'src/io/mac_keychain_store.dart';
export 'src/io/local_storage.dart';
