/// What a shutdown releases: [TomDisposable] and [TomClosable], and
/// [TomCloseAdaptor], which adapts an object that has a `close()` or
/// `dispose()` but implements neither.
///
/// Platform-neutral, so a component that runs on the web too can declare that
/// it holds something to release. The coordinator that releases them when the
/// process receives SIGHUP, SIGINT or SIGTERM — `TomShutdownCleanup` and its
/// global `tomShutdownCleanup` — watches operating-system signals, which only
/// a native process has; it is in `tom_shutdown_cleanup_io.dart`, exported by
/// `package:tom_core_kernel/tom_core_kernel_io.dart`.
library;

// =============================================================================
// Imports
// =============================================================================

import 'dart:async';

import 'package:tom_reflection/mirrors.dart';

import '../little_things/exception_base.dart';
import '../reflection/reflection.dart';
import '../reflection/reflection_info.dart';

// =============================================================================
// Interfaces
// =============================================================================

/// Interface for objects that can be disposed during shutdown.
///
/// Implement this interface for objects that need cleanup logic executed
/// when the process terminates. The [dispose] method will be called
/// automatically by `TomShutdownCleanup` when a termination signal is received.
///
/// ## Example
///
/// ```dart
/// class MyResource implements TomDisposable {
///   final StreamController _controller = StreamController();
///
///   @override
///   void dispose() {
///     _controller.close();
///     print('MyResource disposed');
///   }
/// }
///
/// // Register with shutdown cleanup
/// final resource = MyResource();
/// tomShutdownCleanup.addDisposable(resource);
/// ```
abstract class TomDisposable {
  /// Disposes of resources held by this object.
  ///
  /// This method is called automatically during shutdown cleanup.
  /// Implementations should release all resources and perform
  /// any necessary cleanup operations.
  ///
  /// May be asynchronous: the shutdown awaits a returned `Future` before it
  /// disposes the next object. See [TomClosable.close] for how long it waits.
  FutureOr<void> dispose();
}

/// Interface for objects that can be closed during shutdown.
///
/// Implement this interface for objects that need to be closed
/// when the process terminates. The [close] method will be called
/// automatically by `TomShutdownCleanup` when a termination signal is received.
///
/// ## Example
///
/// ```dart
/// class MyConnection implements TomClosable {
///   Socket? _socket;
///
///   @override
///   void close() {
///     _socket?.close();
///     print('Connection closed');
///   }
/// }
///
/// // Register with shutdown cleanup
/// final connection = MyConnection();
/// tomShutdownCleanup.addClosable(connection);
/// ```
abstract class TomClosable {
  /// Closes resources held by this object.
  ///
  /// This method is called automatically during shutdown cleanup.
  /// Implementations should close all connections, streams, or
  /// other resources that require explicit closing.
  ///
  /// May be asynchronous. The shutdown awaits a returned `Future` before it
  /// closes the next object, so a flush, a socket close or a queue drain has
  /// finished by the time the phase moves on; a failure inside that future is
  /// reported like one thrown by the call itself.
  ///
  /// The wait is bounded. Every phase has `TomShutdownCleanup.phaseTimeout` to
  /// finish in, and a phase that overruns it is abandoned — the entry it was
  /// waiting on and every entry behind it — so a close that never completes
  /// costs the rest of its phase, not the whole shutdown.
  FutureOr<void> close();
}

// =============================================================================
// Adaptor Classes
// =============================================================================

/// Raised by the [TomCloseAdaptor] constructor when the target has no method
/// the adaptor can call.
///
/// Keys: `shutdown_cleanup.close_adaptor.no_close_method` and
/// `shutdown_cleanup.close_adaptor.method_requires_parameters`, each carrying
/// the target's `type` and the `method` concerned in [parameters]. The third
/// construction failure, an unreflectable class, is a [TomReflectorException]
/// with the key `shutdown_cleanup.close_adaptor.not_reflectable`.
class TomCloseAdaptorException extends TomException {
  TomCloseAdaptorException(
    super.key,
    super.defaultUserMessage, {
    super.parameters,
    super.stack,
    super.rootException,
    super.autoLog,
    super.uuid,
    super.serverCallError,
  });
}

/// Adaptor that wraps objects with close/dispose methods to implement [TomClosable].
///
/// This class uses reflection to find and invoke close or dispose methods
/// on objects that don't explicitly implement [TomClosable] or [TomDisposable].
/// It reaches the method through the global `tomReflector`, so it works on
/// **classes in your own build that carry `@tomReflector`** — typically ones
/// already annotated for JSON — and not on types from outside it.
///
/// ## Example
///
/// ```dart
/// // A class of your own, annotated for reflection, whose teardown method
/// // you would rather not re-expose by implementing TomClosable.
/// @tomReflector
/// class SessionStore {
///   void close() { /* ... */ }
/// }
///
/// final adaptor = TomCloseAdaptor(SessionStore());
/// tomShutdownCleanup.addClosable(adaptor);
///
/// // Specify a custom method name
/// @tomReflector
/// class Worker {
///   void shutdown() { /* ... */ }
/// }
///
/// tomShutdownCleanup.addClosable(TomCloseAdaptor(Worker(), 'shutdown'));
/// ```
///
/// ## Limitations
///
/// - The target method must have no required parameters
/// - The target's class must be annotated with `@tomReflector` **and** its
///   generated reflection data must have been initialized, which means the
///   reflection generator runs in the package that declares the class
/// - Consequently the adaptor cannot wrap a type you do not own: `dart:io`'s
///   `HttpClient`, or any class from a package you cannot annotate, is out of
///   reach no matter what methods it declares. Wrap such an object in a small
///   class of your own that implements [TomClosable] instead — which is also
///   cheaper, because it needs no reflection at all
///
/// The constructor throws — at registration, not during the shutdown — with
/// one of three keys, each carrying the target's runtime type as the `type`
/// parameter:
/// - `shutdown_cleanup.close_adaptor.not_reflectable`: the object's class is
///   not reflectable. A [TomReflectorException], the type the package raises
///   for that condition everywhere.
/// - `shutdown_cleanup.close_adaptor.no_close_method`: no close/dispose
///   method — or no method of the given name — anywhere in the class's chain.
///   A [TomCloseAdaptorException]; `method` holds the name asked for, or
///   `null` when none was.
/// - `shutdown_cleanup.close_adaptor.method_requires_parameters`: the method
///   has a required parameter the adaptor cannot supply. A
///   [TomCloseAdaptorException]; `method` and `parameterCount` name it.
///
/// All three are [TomException]s, so a caller catches them in one clause.
class TomCloseAdaptor implements TomClosable {
  /// The object being adapted for closure.
  ///
  /// Fixed at construction. The constructor resolves the target's method
  /// mirror and binds an instance mirror to *this* object, and [close] invokes
  /// through that binding — so the adaptor is single-target by construction,
  /// and this field always names the object [close] will actually close. To
  /// close a different object, build a different adaptor.
  final Object closableObject;

  late final MethodMirror _mm;
  late final InstanceMirror _im;

  /// Creates a new adaptor for the given object.
  ///
  /// [closableObject] - The object to wrap. Must have a close() or dispose() method.
  /// [methodName] - Optional custom method name to invoke. If not provided,
  ///                looks for 'close' first, then 'dispose'.
  TomCloseAdaptor(this.closableObject, [String? methodName]) {
    final classMirror = _reflectClass(closableObject);
    final type = '${closableObject.runtimeType}';
    final mm = _resolveCloseMethod(classMirror, methodName);
    if (mm == null) {
      throw TomCloseAdaptorException(
        'shutdown_cleanup.close_adaptor.no_close_method',
        methodName == null
            ? "TomCloseAdaptor: $type has no close() or dispose() method."
            : "TomCloseAdaptor: $type has no method named $methodName.",
        parameters: {'type': type, 'method': methodName},
      );
    }
    // `close` is invoked with no arguments, which an optional parameter —
    // positional or named — allows and a required one does not.
    if (mm.parameters.any((parameter) => !parameter.isOptional)) {
      throw TomCloseAdaptorException(
        'shutdown_cleanup.close_adaptor.method_requires_parameters',
        "TomCloseAdaptor: $type.${mm.simpleName} has a required parameter the "
            "adaptor cannot supply; implement TomClosable on a small wrapper "
            "that calls it with the right arguments instead.",
        parameters: {
          'type': type,
          'method': mm.simpleName,
          'parameterCount': mm.parameters.length,
        },
      );
    }
    _mm = mm;
    _im = tomReflector.reflect(closableObject);
  }

  /// Resolves the class mirror of [closableObject], insisting it is reflectable.
  ///
  /// This is the adaptor's *most likely* failure rather than an exotic one:
  /// the class is reached for when a type does not implement [TomClosable] or
  /// [TomDisposable], and the types that do not are frequently the ones nobody
  /// can annotate. Left unguarded, `tom_reflection` answers with a
  /// `NoSuchCapabilityError` — an [Error], not an [Exception] — that names the
  /// type and nothing else: not the operation that wanted it, and not the
  /// annotation that would fix it. A caller guarding the constructor with
  /// `on Exception` would miss it entirely, even though the constructor's two
  /// other failures are exceptions. Reporting it as a [TomReflectorException]
  /// is what the rest of the package already does for this same condition.
  ///
  /// It is not logged on the way out. Unlike the shutdown diagnostics this
  /// happens at construction time, in the caller's own control flow, and the
  /// thrown object carries the full detail to whoever asked for it.
  static ClassMirror _reflectClass(Object closableObject) {
    try {
      return tomReflector.reflectType(closableObject.runtimeType)
          as ClassMirror;
    } catch (e, s) {
      throw TomReflectorException(
        "shutdown_cleanup.close_adaptor.not_reflectable",
        "TomCloseAdaptor: cannot reflect on ${closableObject.runtimeType} — "
            "the class is not annotated with @tomReflector, or its generated "
            "reflection data was not initialized. A type you do not own cannot "
            "be annotated; wrap it in a class of your own that implements "
            "TomClosable instead: $e",
        parameters: {'type': '${closableObject.runtimeType}'},
        rootException: e,
        stack: s,
      );
    }
  }

  /// Resolves the close/dispose method to invoke, walking the superclass chain.
  ///
  /// `ClassMirror.declarations` holds only the type's **own** members, so a
  /// `close()`/`dispose()` inherited from a superclass or mixin is invisible to
  /// the leaf type alone. This walks from the concrete type up its
  /// superclass chain, so the most-derived class wins and, at each level, an
  /// explicit [methodName] is honoured (otherwise `close` is preferred over
  /// `dispose`). Returns `null` when no matching method exists anywhere.
  static MethodMirror? _resolveCloseMethod(
    ClassMirror classMirror,
    String? methodName,
  ) {
    ClassMirror? current = classMirror;
    while (current != null) {
      final declarations = current.declarations;
      final candidate = methodName != null
          ? declarations[methodName]
          : (declarations['close'] ?? declarations['dispose']);
      if (candidate is MethodMirror) {
        return candidate;
      }
      current = current.superclass;
    }
    return null;
  }

  /// Invokes the close/dispose method on the wrapped object, handing on the
  /// `Future` it returns so an asynchronous target is awaited like any other
  /// [TomClosable].
  @override
  FutureOr<void> close() {
    final result = _im.invoke(_mm.simpleName, []);
    if (result is Future) return result.then<void>((_) {});
  }
}
