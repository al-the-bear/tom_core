# Little Things Module

Core utility functions for exception handling, zone management, stack trace processing, and data formatting.

## Table of Contents

- [Overview](#overview)
- [Quick Start](#quick-start)
  - [Import the Module](#import-the-module)
  - [Basic Exception Handling](#basic-exception-handling)
- [Core Components](#core-components)
  - [TomException](#tomexception)
  - [Zone Utilities](#zone-utilities)
  - [Checked Execution](#checked-execution)
  - [Stack Trace Processing](#stack-trace-processing)
  - [Time Zone Formatting](#time-zone-formatting)
  - [Guarding a file against a second writer](#guarding-a-file-against-a-second-writer)
- [Usage Examples](#usage-examples)
  - [Complete Error Handling Pattern](#complete-error-handling-pattern)
  - [Request Context with Zones](#request-context-with-zones)
- [Best Practices](#best-practices)
  - [Exception Keys](#exception-keys)
  - [Parameter Usage](#parameter-usage)
  - [Stack Trace Depth](#stack-trace-depth)
  - [Auto Logging](#auto-logging)
- [Dependencies](#dependencies)
  - [The HTTP Connection edge is a cycle](#the-http-connection-edge-is-a-cycle)
  - [Consumers are not listed here](#consumers-are-not-listed-here)

---

## Overview

| Type | Kind | Purpose |
| ---- | ---- | ------- |
| `TomException` | class | The kernel base exception (implements `TomLoggable`). |
| `TomFormattingException` | class | Raised when a formatting function is given a value it cannot render. |
| `TomStackTraceNoise` | class | Classifies a stack frame as noise for the formatting functions in this library. |

The `little_things` module provides a collection of small but essential utilities used throughout the tom_core framework. It includes:

| File | Purpose |
|------|---------|
| `exception_base.dart` | Base exception class with UUID tracking and logging |
| `little_things.dart` | Zone utilities and stack trace processing |
| `formatting.dart` | Data formatting helpers — UTC-offset rendering, bounded to the ±14:00 range real zones use |
| `atomic_file.dart` | Write-to-staging-file-then-rename, so a reader never sees a half-written file |
| `file_mutex.dart` | A lock-file mutex across isolates and processes, used where `dart:io`'s own advisory locks cannot help; public through `package:tom_core_kernel/tom_core_kernel_io.dart` |

## Quick Start

### Import the Module

```dart
import 'package:tom_core_kernel/tom_core_kernel.dart';
```

### Basic Exception Handling

```dart
// Throw a tracked exception
throw TomException(
  'user.fetch.not_found',
  'The requested user could not be found',
  parameters: {'userId': '12345'},
);

// Catch and handle
try {
  await fetchUser(id);
} on TomException catch (e) {
  log.error('Error ${e.uuid}: ${e.key}');
  e.printStackTrace(5); // Logs the top 5 frames at ERROR level
}
```

## Core Components

### TomException

A structured exception class that provides:

- **UUID Tracking**: Every exception gets a unique identifier
- **Request Correlation**: Link exceptions to specific requests via `requestUuid`
- **Timestamps**: Know exactly when the error occurred
- **Stack Traces**: Captured at the construction site and stored for inspection
- **Auto Logging**: Optionally log exceptions automatically

Pass `stack` only when you already hold a trace — the one from a `catch` clause,
say. Otherwise it is captured for you when the exception is constructed, which
is what lets `printStackTrace()` name the code that failed:

```dart
try {
  await transfer(order);
} catch (error, stack) {
  // Wrapping: the caught trace points at the original failure, so pass it on.
  throw TomException('payment.transfer.rejected', 'Transfer rejected',
      rootException: error, stack: stack);
}

// Originating: nothing to pass — the construction site *is* the failure site.
throw TomException('order.submit.no_positions',
    'The order has no positions');
```

`stack` is a `StackTrace?`, so passing anything else is a compile error rather
than a failure at construction time. That distinction matters here more than in
most APIs: an exception is built *while* something is already going wrong, and a
constructor that throws replaces the failure you were trying to report with one
about the reporting.

```dart
TomException(
  'area.operation.condition', // Programmatic error key
  'User-friendly message',
  parameters: {...},     // Debug context
  requestUuid: reqId,    // Request correlation
  autoLog: true,         // Log immediately
  rootException: orig,   // Wrap original error
);
```

### Zone Utilities

Access typed values from the current Dart zone without threading parameters:

```dart
// Store values in zone
runZoned(
  () => handleRequest(),
  zoneValues: {
    RequestContext: context,
    AppConfig: config,
  },
);

// Later, retrieve them anywhere in the call chain
final context = getFromCurrentZone<RequestContext>();
final config = getFromCurrentZone<AppConfig>();
```

The type argument is the **key**, matched exactly — not a type the stored value
merely satisfies. `Zone.current[T]` is a map lookup on the `Type` object, and
`Zone` offers no way to enumerate its keys, so no subtype scan is possible:

```dart
runZoned(
  () {
    getFromCurrentZone<Derived>();  // the instance
    getFromCurrentZone<Base>();     // null — a different key
    getFromCurrentZone<Object>();   // null — Object is not a wildcard
  },
  zoneValues: {Derived: Derived()},
);
```

It misses in the other direction too — a `Derived` filed under `Base` is found
by `getFromCurrentZone<Base>()` and not by `getFromCurrentZone<Derived>()` — and
type arguments count, so `List<int>`, `List` and `List<num>` are three separate
keys, as are `T` and `T?`.

**So choose the key once and use it on both sides**, conventionally the declared
type of the field the value is read into. A mismatch is not a compile error and
throws nothing; it is a silent `null` that looks exactly like "nothing stored
here". `getObjectFromCurrentZone(T)` separates the two, since it performs the
same key lookup without the `is T` guard that `getFromCurrentZone` applies
afterwards.

### Checked Execution

Transform errors with context-aware wrappers:

```dart
// Async version
final data = await runChecked(
  () => httpClient.get(url),
  (error, stack) => TomException(
    'catalog.fetch.unreachable',
    'Request to $url failed',
    rootException: error,
    stack: stack,
  ),
);

// Sync version
final config = runCheckedSync(
  () => parseConfig(json),
  (error, stack) => TomException(
    'config.parse.invalid_format',
    'Invalid format',
    rootException: error,
    stack: stack,
  ),
);
```

`onError` *returns* the replacement rather than throwing it, which is what
makes it impossible to write a transform that swallows the failure: a handler
that falls off its end does not compile.

It returns an `Exception`, so the replacement is something a caller can catch by
type. `Object` would have let a transform return `42`, and the wrapper would
then have thrown the integer — a failure no `on SomeException catch` clause can
ever match, reaching the top of the isolate as an unhandled `int`. It is also
the symmetric half of the rule below: these wrappers translate an `Exception`
into an `Exception`, and neither manufacture a bug nor hide one.

Returning a [`TomException`](#tomexception) is what makes the wrapping worth
doing. It is the one shape that carries `rootException` and the caught `stack`
forward, so the original failure survives the transformation instead of being
replaced by a message about it.

#### Only an `Exception` is translated

An `Error` — `StateError`, `RangeError`, `TypeError`, `StackOverflowError` —
propagates unchanged, and so does any other object a body throws. `onError` is
never called for one.

The distinction is Dart's own: an `Exception` reports a condition the program is
expected to handle, an `Error` reports a fault in the program itself.
Translating the second kind turns a bug into a domain failure the caller then
treats as an ordinary outcome — `.first` on an empty list becomes "not found", a
bad cast becomes "the request was invalid" — and the defect is reported at the
wrong layer, under a message describing something else. A wrapper this small
should not be able to hide a bug.

So a body that means "no such thing" has to say so:

```dart
// Wrong: `.first` throws StateError, which is a bug, and now propagates.
final one = await runChecked(
  () async => (await repository.find(query)).first,
  (error, stack) => TomException('catalog.find.failed', 'Lookup failed'),
);

// Right: absence is a condition, so it is thrown as one.
final other = await runChecked(
  () async {
    final rows = await repository.find(query);
    if (rows.isEmpty) {
      throw TomException('catalog.find.no_match', 'Nothing matched $query');
    }
    return rows.first;
  },
  (error, stack) => TomException('catalog.find.failed', 'Lookup failed'),
);
```

A caller that genuinely must translate an `Error` should catch it where it
happens, with an explicit `on Error`. That says so at the point it is decided,
rather than everywhere these wrappers are used.

### Stack Trace Processing

Format and filter stack traces for readable output:

```dart
// Get as string
final trace = tomGetStackTrace(stackTrace, 10);  // Top 10 frames

// Get as list
final frames = tomGetStackTraceAsList(stackTrace);

// Get both at once
final (traceStr, framesList) = tomGetStackTraceAsTuple();

// Log at ERROR level
tomPrintStackTrace(stackTrace, message: 'Error occurred', depth: 5);
```

`tomPrintStackTrace` does not `print`, and neither does
`TomException.printStackTrace`, which delegates to it. Both call
`tomLog.error`, so the trace goes wherever the configured log outputs point,
at ERROR level:

- under a recording output — the usual arrangement in a test — it never
  reaches stdout, so a test that expects console output sees none;
- under an output filtered above ERROR it is dropped altogether;
- in production it lands in the error log, which is to say it is *not* the
  harmless debugging aid the name suggests.

The name is inherited from `TomBaseException.printStackTrace` in
`tom_basics`, which genuinely does call `print`. `TomException` overrides it
to log instead, so the two behave differently under the same name.

##### One renderer produces both representations

An exception carries its stack twice — as the `stack` trace, and as the
`stackTrace` string `TomBaseException`'s constructor derives from it. The two
are produced by the *same* formatter: `tom_basics` exposes a
`renderStackTrace` seam and `TomException` overrides it with
`tomGetStackTrace`.

That matters because `tom_basics` sits below the framework and has no view of
what counts as noise here. Its own renderer folds core frames only and writes
each frame with `Frame.toString()`, so without the override one exception
described its own stack two ways: `e.stackTrace` and
`tomGetStackTrace(e.stack)` folded different frames and wrote each of them
differently. They are now equal, and a registration on `tomStackTraceNoise`
reaches both.

```dart
final e = TomException('orders.submit.rejected', 'Rejected');
e.stackTrace == tomGetStackTrace(e.stack);   // true
```

The same holds after the constructor drops its own frames from an implicitly
captured trace: `stack` and `stackTrace` are rewritten together, through the
seam.

`TomException.printStackTrace` supplies its own message —
`"$uuid-$requestUuid exception stacktrace"` — and `tomPrintStackTrace` joins
that to the trace with a space, not a newline. So the first frame shares a
line with the identifier:

```text
3f2a…-req-456 exception stacktrace #0  Foo.bar (file:///…/foo.dart:12:5)
#1  main (file:///…/main.dart:4:3)
```

Three things follow for anything parsing these records. The words after the
identifier pair are literal text, not a description, so they are always
present. A rule keying on the pair cannot anchor to end of line. And
`requestUuid` renders as the string `null` when the exception carries none,
rather than being omitted — the pair is always two fields wide.

Frames come back newest first — the throw site leads — and a `depth` limit
counts from there, so a bounded trace keeps the frames nearest the error.

Only a non-negative `depth` is a bound. **Any** negative value means all
frames: `-1` is the default and the conventional spelling of "no limit", but
the frame walk tests `depth >= 0` rather than comparing against `-1`, so `-2`
and `-99` are unbounded too, and the magnitude of a negative is never read as
a frame count. Write the depth yourself and this never comes up; compute it —
`available - alreadyLogged`, say — and it does, because arithmetic reaches
`-2` as readily as `-1`. Both give you the whole trace, which is the safe
direction to be wrong in: more context than asked for, never less.

An out-of-range depth is not rejected. These functions run while reporting
some other failure, and throwing here would discard that failure in order to
complain about the number used to describe it.

All four take a `StackTrace?`. Nothing else is accepted, and the rejection is
the compiler's — these functions run on the error path, where a run-time type
failure would surface as a crash inside the crash report.

The trace argument is optional. Omit it (or pass `null`) and the current stack
is captured for you, which makes these functions usable as a "where am I?"
probe — the formatter's own frames are folded away, so the first frame you see
is your own:

```dart
// Both report the calling code, not this module.
final here = tomGetStackTrace();
tomPrintStackTrace(null, message: 'checkpoint', depth: 3);
```

A trace with no frames formats as an empty string rather than raising, so an
error handler can format whatever it caught without inspecting it first. This
is not a rare case: Dart supplies `StackTrace.empty` for any error created
without a trace, which includes `Future.error(e)` and
`Completer.completeError(e)`.

```dart
try {
  await Future<void>.error(Exception('created without a trace'));
} catch (error, stack) {
  // `stack` is StackTrace.empty here — this logs the message and no frames.
  tomPrintStackTrace(stack, message: 'failed: $error');
}
```

`tomPrintStackTrace` logs nothing at all when there is nothing to say — no
message and no frames. Besides `StackTrace.empty`, that state is reached by
`depth: 0`, which is a genuine request for no frames, and by a trace whose
every frame was folded away as noise. An ERROR record with an empty body would
assert that something failed while describing nothing, at the level operators
alert on, so the call is skipped instead. A message alone still logs: it is the
caller's context, and losing it because the trace was empty would hide the
error entirely.

An **asynchronous** trace is reported whole. The runtime splits such a trace
into one segment per `await` boundary, and all of them are included:

```dart
Future<void> outer() async => await middle();   // ← in an older segment
Future<void> middle() async => await inner();   // ← in an older segment
Future<void> inner() async => throw StateError('boom');  // ← throw site

// tomGetStackTraceAsList(stack) reports inner, middle *and* outer.
```

This is what makes an async trace useful: the throw site alone rarely
identifies who initiated the failing work.

#### What counts as noise, and adding your own

Four groups are folded by default, each describing machinery rather than the
failure:

| Folded | Why |
| ------ | --- |
| Dart core-library frames | The runtime's own plumbing. |
| `package:shelf` frames | The HTTP server the request arrived through. |
| Members named `TomLogger.*` | The logger that is reporting the failure. |
| This library's formatting functions | They record the act of formatting. |

An application built on the framework has a layer of its own that is noise in
exactly the same way — a request pipeline, a mediator, a generated client.
Register it on `tomStackTraceNoise` at startup:

```dart
void main() {
  tomStackTraceNoise.addPackage('my_framework');       // a package you depend on
  tomStackTraceNoise.addMemberPrefix('MyPipeline.');   // a layer compiled in
  runMyApp();
}
```

The list is **process-wide** rather than a parameter on each function, and that
is the point: the traces worth trimming are mostly not formatted from the
application's own call sites. `TomException.printStackTrace` and the logger
format their own, and a per-call parameter would reach neither.

`addPredicate` takes the general form, `bool Function(Frame frame)`, when
neither shortcut fits — `Frame` is re-exported from this library, so no
separate `stack_trace` dependency is needed. `clear()` removes every
registration and is meant for a test's teardown; a process that registers at
startup should not call it, since it would also drop a registration made by a
library it depends on.

Two properties are worth stating plainly:

- **Folding collapses, it does not delete.** A contiguous run of matching
  frames becomes one summary frame carrying the outermost member of the run,
  without a line or column — the same thing the built-in `shelf` rule does. A
  fifteen-frame `shelf` run reads as one line; it does not vanish.
- **A registration can only add.** There is no way to say "not noise", so a
  frame the built-in set already claimed stays folded.

A registered predicate that throws is treated as answering `false` and the
frame is kept. These functions run while some *other* failure is being
reported, and letting a predicate's failure out would lose that report in order
to complain about the machinery describing it. It is not logged either — the
logger formats its own traces through the same classification, so reporting
there would re-enter it. The visible symptom is a trace that is longer than the
author expected, which is the safe direction to be wrong in.

### Time Zone Formatting

Convert minute offsets to ISO 8601 format:

```dart
convertMinutesToUtcOffset(0);     // "Z"
convertMinutesToUtcOffset(330);   // "+05:30" (IST)
convertMinutesToUtcOffset(-300);  // "-05:00" (EST)
convertMinutesToUtcOffset(840);   // "+14:00" (Line Islands — the maximum)
convertMinutesToUtcOffset(6000);  // throws TomFormattingException
```

Offsets are bounded to ±840 minutes (±14:00), inclusive. The hour field is two
digits wide and the padding never truncates, so without the bound an offset of
6000 minutes came back as `+100:00` — a string this function accepted happily
and every ISO 8601 parser downstream rejected. Out of range it now throws
`TomFormattingException` under the key `formatting.utc_offset.out_of_range`,
carrying the offending value in the message and in
`parameters['totalMinutes']`.

The bound was measured, not assumed. Scanning every location's transition table
in the packaged IANA data gives reachable offsets from −720 (Pacific/Kanton) to
+840 (Asia/Anadyr) and nothing outside, so it never refuses a value the timezone
API can produce — and it is *inclusive* precisely because Asia/Anadyr sits
exactly on it. (The raw `zones` tables do hold wider historical LMT records —
Asia/Manila at −956, America/Metlakatla at +913 — but no transition selects
them.) In practice this means offsets that came from a `TomTimezone` are always
valid: `getUtcOffsetStringOn`, `toStringOn` and `toString` cannot throw, and
only the static `TomTimezone.convertMinutesToUtcOffset`, which takes an
arbitrary `int`, can.

This is the one function in the module that throws, and the exception is
deliberate rather than an inconsistency: the trace formatters stay silent
because they run *while reporting some other failure*, which they would lose by
raising. Formatting a timezone offset is ordinary work, and a value that no
timezone could have produced is a caller bug better surfaced than papered over.

### Guarding a file against a second writer

A file rewritten whole — read, change, write — loses a change whenever two
writers overlap: each reads before the other writes, and the later write erases
what the earlier one added. `file_mutex.dart` makes the three steps one, against
every other holder of the same guard. It is reached through a separate entry
library, because it imports `dart:io` and the package barrel stays
platform-neutral:

```dart
import 'dart:io';

import 'package:tom_core_kernel/tom_core_kernel_io.dart';

Future<void> addEntry(String path, String entry) =>
    tomWithFileLockAsync(File(tomFileLockPath(path)), () async {
      final file = File(path);
      final lines = file.existsSync() ? await file.readAsLines() : <String>[];
      await file.writeAsString([...lines, entry].join('\n'));
    });
```

| Symbol | Waits by | For |
| ------ | -------- | --- |
| `tomWithFileLock(lockFile, body)` | sleeping, so its isolate is blocked | a synchronous store — the kernel's file job store and log replay store |
| `tomWithFileLockAsync(lockFile, body)` | `Future.delayed`, so its isolate runs on | code on an isolate that must stay responsive — a Flutter UI isolate; `tom_core_flutter`'s file configuration store |
| `tomFileLockPath(path)` | — | the guard's path: the sibling `<path>.lock` |
| `tomFileLockStaleAfter` | — | how long a guard may stand unchanged before it is presumed abandoned and broken |

The guard is a file created exclusively, one `O_CREAT | O_EXCL` that exactly
one caller wins. That is what makes it exclude **another task on the same
isolate, another isolate and another process** alike; `dart:io`'s
`RandomAccessFile.lock` would not do, because an operating-system lock belongs
to the process and two isolates of one process are both granted it. The guard
sits beside the file rather than on it, because a write that replaces the file
by rename would leave a lock on an inode that no longer has the name, and it is
removed when the body ends, however it ends.

A guard left by a writer that died inside its body is broken once it has stood
unchanged for `tomFileLockStaleAfter`, and the break is reported through
`onBrokenLock`, since the dead writer's last change may not have landed. A
caller that cannot take the guard within `timeout` gets a `FileSystemException`
saying nothing was written.

## Usage Examples

### Complete Error Handling Pattern

```dart
Future<User> getUser(String id) async {
  return await runChecked(
    () async {
      final response = await api.fetchUser(id);
      if (response.statusCode == 404) {
        throw TomException(
          'user.fetch.not_found',
          'User not found',
          parameters: {'userId': id},
        );
      }
      return User.fromJson(response.body);
    },
    (error, stack) => TomException(
      'user.fetch.failed',
      'Failed to fetch user',
      rootException: error,
      stack: stack,
      parameters: {'userId': id},
      autoLog: true,
    ),
  );
}
```

### Request Context with Zones

```dart
Future<void> handleRequest(HttpRequest request) async {
  final context = RequestContext(
    requestId: generateUuid(),
    timestamp: DateTime.now(),
  );

  await runZoned(
    () async {
      try {
        await processRequest(request);
      } on TomException catch (e) {
        // Exception automatically has access to context
        final ctx = getFromCurrentZone<RequestContext>();
        e.requestUuid = ctx?.requestId;
        rethrow;
      }
    },
    zoneValues: {RequestContext: context},
  );
}
```

## Best Practices

### Exception Keys

A key is dotted lowercase, `lower_snake_case` within each segment, and reads
`<area>.<operation>.<condition>`:

```text
Good
  beanlocator.bean_access.bean_not_found_by_name
  isolate.pool_closed.execute_after_close
  apis.endpoint.missing_url_parameter

Avoid
  USER_NOT_FOUND      no dots — nothing to group or namespace by
  user not found      spaces; not usable as a lookup key
  userNotFound        camelCase
  Error123            says nothing about what went wrong
```

Three segments is the norm and two or four are fine when the subject genuinely
has that shape (`messaging.email.recipients.empty`). What matters is that the
**first segment names the module or subsystem**, because that is the part that
makes keys from unrelated code impossible to collide and lets a handler match a
whole area with a prefix test.

The key is not a message. It is the value callers switch on and the natural
lookup key for a translated message, so it should stay stable even when the
wording of `defaultUserMessage` changes — and it should be specific enough that
two different failures never share one.

### Parameter Usage

Include relevant debugging context in parameters:

```dart
throw TomException(
  'signup.validate.invalid_email',
  'Invalid email format',
  parameters: {
    'field': 'email',
    'value': userInput,
    'pattern': emailRegex.pattern,
  },
);
```

### Stack Trace Depth

Use appropriate depth for context without noise:

- **5-10 frames**: Typical for most debugging
- **-1, or any other negative (all)**: For critical errors needing full context
- **1-3 frames**: For quick location identification

In asynchronous code a trace spans every `await` boundary, so `-1` can be
considerably longer than the equivalent synchronous trace. Since the limit
counts from the throw site, a bounded depth still reaches back through the
first few awaiting callers — which is usually enough to identify the operation
that failed.

### Auto Logging

Enable for unexpected/critical errors:

```dart
// Enable for unexpected errors
throw TomException('storage.connect.unreachable', 'msg', autoLog: true);

// Disable for expected/handled errors
throw TomException('signup.validate.invalid_email', 'msg', autoLog: false);
```

**Decide it where you raise it.** `autoLog` is read in exactly one place — the
constructor body that writes the two `EXCEPTION` log lines — so by the time
anyone holds the exception the decision has been carried out. The field is
`final` and reports what happened; there is no later moment at which turning it
on could produce a log record.

It stays readable because a server returns it in the error envelope, so a client
can tell whether the failure was logged on the far side.

`serverCallError` is `final` for a related reason: an exception is a report of
something that has already happened, and a payload that can be swapped after the
throw would let a handler five frames up read a description that the code
between it and the throw site had rewritten.

---

## Dependencies

| Dependency | Kind | Imported by | For |
| ---------- | ---- | ----------- | --- |
| `dart:async` | dart | `little_things.dart` | `Zone`, behind both zone accessors |
| `dart:io` | dart | `atomic_file.dart`, `file_mutex.dart` | `File` — the staging file `atomic_file.dart` renames over its target, and the lock file `file_mutex.dart` creates and removes. These two helpers are the module's non-neutral corner: they do not load on web, while everything else here does. The other files of the package that import `dart:io` are the file-backed classes of `logging`, `scheduling` and `shutdown_cleanup`; all of them are exported by `tom_core_kernel_io.dart`, so the barrel reaches none |
| `dart:math` | dart | `atomic_file.dart`, `file_mutex.dart` | `Random.secure()` for the staging file's name suffix, which is paired with the pid so two writers racing on one path cannot choose the same scratch name, and for each guard acquisition's token, which is how a writer tells its own guard from the next holder's |
| `stack_trace` | package | `exception_base.dart`, `little_things.dart` | `Chain.forTrace(...).foldFrames(...)` — flattening an async trace and folding out framework noise |
| `tom_basics` | package | `exception_base.dart`, `file_mutex.dart`, `little_things.dart` | `TomBaseException` (the superclass of `TomException`), `TomLoggable` (which it implements), and `tomLog` for `autoLog` and `tomPrintStackTrace`; `tomNow` / `tomSystemNow`, the clocks its time reads go through |
| [http_connection](../http_connection/http_connection.md) | module | `exception_base.dart` | `TomServerCallError`, the type of `TomException`'s optional `serverCallError` field |

`formatting.dart` imports only `exception_base.dart`, for the
`TomFormattingException` it raises on an out-of-range offset; the formatting
itself is plain Dart arithmetic.

`tomLog` is a live global with a working default, so nothing has to be wired up
before calling into this module; the package dependency is real nonetheless.

### The HTTP Connection edge is a cycle

The module is foundational in the sense that twelve of the package's modules
import it — but it is not free of internal dependencies, and the one it has
runs *both* ways:

```
exception_base.dart ──> http_connection/server_call_error.dart
    for TomServerCallError

http_connection/endpoints_apis.dart ──> little_things/exception_base.dart
    for TomEndpointException extends TomException
```

The cycle is between the two modules, not between these files:
`server_call_error.dart` is a value type that imports `dart:convert` and
nothing else, so `exception_base.dart` reaches no HTTP client, no token
handling and no `dart:io` through it. That is deliberate, and the suite's
layering test (`ui_surface_layering_test.dart` under `test/`) holds it.
Every module that throws one of the framework's exceptions imports the
exception base, so an import of the server connection there would put
`package:http` and `tom_crypto` under every module. It is
worth knowing before moving either type: `TomException` cannot be pushed *up*
into `http_connection`, because the exceptions of nearly every other module
extend it.

### Consumers are not listed here

Every other module of the package imports this one. Each records that edge in
its **own** `## Dependencies` section, and this section deliberately does not
repeat them.

The reason is that a consumer list kept here has no mechanism holding it to the
code: adding a module that uses `TomException` does not touch this file, so the
list silently decays while every line of it still reads as fact. The edge
recorded next to the import that creates it stays honest because the two change
together. Read the graph from the consumer side.
