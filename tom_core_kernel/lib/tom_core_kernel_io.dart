/// The `dart:io`-only part of tom_core_kernel.
///
/// `package:tom_core_kernel/tom_core_kernel.dart` is platform-neutral and
/// compiles for the web. What needs a filesystem or operating-system signals
/// lives here instead, so that importing it is a decision a caller makes
/// knowingly: only code that runs natively — desktop, mobile, server — may
/// import this library, and a package that also targets the web reaches it
/// through a conditional import. Each class here fulfils a contract the
/// platform-neutral barrel declares, so web code is written against the
/// contract and native code passes the file-backed implementation in.
///
/// - [TomFileJobStore] — the scheduler's job queue mirrored to a JSON file
///   ([TomJobStore]; see `doc/scheduling/scheduling.md`).
/// - [TomFileLeaseLock] — a lease lock shared by processes through a
///   directory ([TomLeaseLock]; see `doc/scheduling/scheduling.md`).
/// - [TomFileLogReplayStore] — the remote log output's replay buffer on a
///   file ([TomLogReplayStore]; see `doc/logging/logging.md`).
/// - [TomShutdownCleanup] and its global [tomShutdownCleanup] — the
///   coordinator that releases every registered [TomClosable] and
///   [TomDisposable] when the process receives SIGHUP, SIGINT or SIGTERM,
///   with [TomSignalHandler] and [TomShutdownUnregister] (see
///   `doc/shutdown_cleanup/shutdown_cleanup.md`).
/// - [tomWithFileLock] and [tomWithFileLockAsync] — the cross-isolate,
///   cross-process guard the file-backed stores use (see
///   `doc/little_things/little_things.md`, "Guarding a file against a second writer").
/// - [TomFileClockSettingStore] — the clock file a [TomControllableClock]
///   reads, shared by the nodes of a test installation (see
///   `doc/clock/clock.md`).
/// - [TomFileResourceSource] — a `TomResourceHierarchy` reading `<stem>.json`
///   or `.yaml` files from a directory (see `doc/resources/resources.md`).
///
/// @docImport 'tom_core_kernel.dart';
library;

export 'src/tombase/little_things/file_mutex.dart'
    show
        tomWithFileLock,
        tomWithFileLockAsync,
        tomFileLockPath,
        tomFileLockStaleAfter;

export 'src/tombase/resources/tom_file_resource_source.dart'
    show TomFileResourceSource;

export 'src/tombase/http_connection/outbound_io.dart'
    show
        TomOutboundProxy,
        TomAddressRange,
        TomAddressGuard,
        TomOutboundConnections;

export 'src/tombase/clock/file_clock_setting_store.dart'
    show TomFileClockSettingStore;

export 'src/tombase/logging/file_log_replay_store.dart'
    show TomFileLogReplayStore;

export 'src/tombase/scheduling/file_job_store.dart' show TomFileJobStore;

export 'src/tombase/scheduling/file_lease_lock.dart' show TomFileLeaseLock;

export 'src/tombase/security/server_identity_pin_file.dart'
    show TomServerIdentityPinFile;

export 'src/tombase/shutdown_cleanup/tom_shutdown_cleanup_io.dart'
    show
        TomShutdownCleanup,
        tomShutdownCleanup,
        TomSignalHandler,
        TomShutdownUnregister;
