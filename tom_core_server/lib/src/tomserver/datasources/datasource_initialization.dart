import 'package:tom_core_kernel/tom_core_kernel.dart';
import '../little_things/server_exception.dart';
import '../transactions/transaction_manager.dart';
import 'sql_datasource.dart';
import 'sql_dialects.dart';
import 'queries.dart';

/// Thrown when a data source cannot be discovered, instantiated, or
/// initialised (duplicate or missing driver, bad configuration, etc.).
///
/// `clientThrow` is not a parameter: every condition this type reports is
/// infrastructure, and its messages name driver classes, datasource types and
/// raw driver errors. Masking is therefore an invariant of the type rather than
/// a default a raise site could forget to keep.
class TomDatasourceInitException extends TomServerException {
  /// Creates the exception with a message [key] and [defaultUserMessage]; the
  /// remaining parameters mirror [TomServerException].
  TomDatasourceInitException(
    super.key,
    super.defaultUserMessage, {
    super.parameters,
    super.stack,
    super.rootException,
    super.autoLog,
  }) : super(clientThrow: false);
}

/// Annotation marking a [TomDataSource] implementation as the driver for a
/// named data-source [type] (e.g. `"mariadb"`). Drivers are discovered by
/// scanning [tomReflector] for this annotation.
///
/// **What a driver owes the layers above it.** The type registered here is
/// reached only through [TomDataSource] and [TomPreparedStatement], so
/// everything the framework knows about a database it learns from those two
/// contracts. Every member of [TomPreparedStatement] is abstract, deliberately:
/// each carries a value the layers above act on, so there is none a driver can
/// leave unanswered and have the silence read as an answer. The one that costs
/// most is [TomStatementOutcome.generatedId], which [TomPreparedStatement.run]
/// reports —
/// `TomSqlDatasourceRepository.save` takes a freshly inserted row's surrogate
/// key from it, and a driver is the only layer that can supply it, because the
/// key belongs to the connection the insert ran on and only the driver knows
/// which connection that was. A driver that answers `null` there makes every
/// insert of a database-assigned key fail, by name, rather than storing rows
/// under a key that is not theirs.
@tomReflector
class TomDatasourceDriver {
  /// The data-source type this driver serves.
  final String type;

  /// Binds the annotated class to [type].
  const TomDatasourceDriver(this.type);
}

/// What one execution of a [TomPreparedStatement] reported: the mapped
/// [rows], the number of rows it changed, and the key it generated.
///
/// It is returned by the execution it describes rather than kept on the
/// statement, because a repository keeps one statement for the life of the
/// process and runs it from every request at once. State on the handle belongs
/// to whichever execution finished last; two saves overlapping on one handle
/// would each read the other's count — and a version check that reads "one row
/// changed" from somebody else's update lets a refused save report success.
class TomStatementOutcome<T extends Object> {
  /// The mapped result rows; empty for a statement that returns none.
  final List<T> rows;

  /// The number of rows the execution changed — the count an `UPDATE` or
  /// `DELETE` reports, and `0` for one that changed nothing.
  ///
  /// MariaDB counts rows *changed*, not rows matched: an `UPDATE` that writes
  /// the values already present reports `0`. A versioned update always moves
  /// the version, so for it the two are the same.
  final int affectedRows;

  /// The database-assigned auto-increment / identity key the execution
  /// produced, or `null` when it produced none.
  ///
  /// Read from the insert's *own* result, this is the authoritative source for
  /// a freshly inserted row's surrogate key — unlike a follow-up
  /// `SELECT LAST_INSERT_ID()`, which is session-scoped and returns `0` if it
  /// happens to run on a different connection than the insert. A driver is the
  /// only layer that can answer it for the same reason: the key belongs to the
  /// connection the insert ran on, and only the driver knows which connection
  /// that was. `null` is a real answer — every `SELECT`, `UPDATE` and `DELETE`
  /// gives it, and so does an insert into a table that assigns no key — and
  /// `TomSqlDatasourceRepository.save` acts on it, refusing an insert whose
  /// surrogate key it asked the database to assign and did not get back.
  final int? generatedId;

  /// The outcome of one execution.
  const TomStatementOutcome({
    required this.rows,
    required this.affectedRows,
    required this.generatedId,
  });
}

/// A reusable, server-side compiled statement that can be run (with optional
/// named params) any number of times — concurrently, by any number of
/// requests — and then [deallocate]d.
abstract class TomPreparedStatement<T extends Object> {
  /// Runs the statement and returns the mapped result rows.
  Future<List<T>> execute([Map<String, Object?>? params]);

  /// Runs the statement and returns everything that execution reported: its
  /// rows, the rows it changed and the key it generated.
  ///
  /// Abstract, and without a default, because each of the three is acted on: a
  /// save returns the row stored under [TomStatementOutcome.generatedId], a
  /// delete returns [TomStatementOutcome.affectedRows] as *the* number of rows
  /// removed, and a versioned update reads `0` there as a conflict. A default
  /// would let a driver stay silent and have the silence read as a real
  /// answer.
  Future<TomStatementOutcome<T>> run([Map<String, Object?>? params]);

  /// Releases the statement's server-side resources.
  Future<void> deallocate();
}

/// A connection to one data source — the abstract contract a driver implements.
///
/// A data source exposes its [sqlDialect], lifecycle ([initialize] / [close] /
/// [isOperational]), and execution surface ([prepareStatement], [executeCommand]
/// for writes returning an affected-row count, [executeQuery] for reads). It is
/// a [TomTransactionParticipant], so it can enlist in a transaction.
///
/// Concrete drivers register via [TomDatasourceDriver]; obtain one for a type
/// with [createDatasourceOf], which lazily scans reflection metadata on first
/// use.
abstract class TomDataSource implements TomTransactionParticipant {
  /// The SQL dialect this data source generates against.
  TomStandardSqlDialect get sqlDialect;

  /// Opens the connection and applies [settings] (host, credentials, …).
  Future<void> initialize(Map<String, dynamic> settings);

  /// Closes the connection and frees its resources.
  Future<void> close();

  /// Whether the connection is currently usable.
  ///
  /// Abstract, like the rest of this contract, because its answer is acted on:
  /// [TomDataSourceInfo.isOperational] reports it, and code that gates work or
  /// a readiness answer on that trusts it. A default `true` would let a driver
  /// that never implemented it report usable forever — a readiness signal that
  /// cannot fail. A driver with no cheap liveness probe still has to answer,
  /// and should answer from what it does know (whether it holds an open
  /// connection), not from optimism.
  bool isOperational();

  /// Compiles [query] (optionally mapping rows to [resultType]) into a reusable
  /// [TomPreparedStatement].
  Future<TomPreparedStatement<T>> prepareStatement<T extends Object>(
    TomQuery query, [
    Type? resultType,
  ]);

  /// Executes a write [command] (optionally with [params]) and returns the
  /// number of affected rows.
  Future<BigInt> executeCommand(String command, [Map<String, dynamic>? params]);

  /// Executes a read [command] (optionally with [params]), mapping rows to
  /// [resultType].
  Future<List<T>> executeQuery<T extends Object>(
    String command, [
    Map<String, dynamic>? params,
    Type? resultType,
  ]);

  static final Map<String, ClassMirror> _datasourceTypes = {};

  static void _initializeDatasourceTypes() {
    for (var candidate in tomReflector.annotatedClasses) {
      if (candidate.metadata.any((o) => o is TomDatasourceDriver)) {
        TomDatasourceDriver driver =
            candidate.metadata.firstWhere((o) => o is TomDatasourceDriver)
                as TomDatasourceDriver;
        if (_datasourceTypes[driver.type] != null) {
          throw TomDatasourceInitException(
            "tom_datasource.initialize_datasource_types.duplicate_driver",
            "Found more than one datasource driver for ${driver.type} first is ${_datasourceTypes[driver.type]}, additional found $candidate",
            autoLog: true,
          );
        } else {
          Object? datasource;
          try {
            datasource = candidate.newInstance("", []);
          } catch (error) {
            throw TomDatasourceInitException(
              "tom_datasource.initialize_datasource_types.driver_instantiation_failed",
              "Datasource driver scan: Failed to instantiate datasource",
              autoLog: true,
            );
          }
          if (datasource is TomDataSource) {
            _datasourceTypes[driver.type] = candidate;
          } else {
            throw TomDatasourceInitException(
              "tom_datasource.initialize_datasource_types.invalid_driver_not_implementing_datasource",
              "Datasouce driver scan: Datasource class is not implementing TomDataSource",
              autoLog: true,
            );
          }
        }
      }
    }
  }

  /// Returns a fresh data source for [type], discovering drivers on first call.
  ///
  /// Throws a [TomDatasourceInitException] if no driver is registered for
  /// [type], or if the registered driver fails to instantiate.
  static TomDataSource createDatasourceOf(String type) {
    if (_datasourceTypes.isEmpty) {
      _initializeDatasourceTypes();
    }
    ClassMirror? datasourceClass = _datasourceTypes[type];
    if (datasourceClass != null) {
      Object? datasource;
      try {
        datasource = datasourceClass.newInstance("", []);
      } catch (error) {
        throw TomDatasourceInitException(
          "tom_datasource.create_datasource_of.driver_instantiation_failed",
          "Failed to instantiated datasource driver $datasourceClass for datasource type $type: $error",
          autoLog: true,
        );
      }
      if (datasource is TomDataSource) {
        return datasource;
      } else {
        throw TomDatasourceInitException(
          "tom_datasource.create_datasource_of.invalid_driver_not_implementing_datasource",
          "Datasouce driver scan: Datasource class is not implementing TomDataSource",
          autoLog: true,
        );
      }
    } else {
      throw TomDatasourceInitException(
        "tom_datasource.create_datasource_of.no_driver_found",
        "There was no datasource driver for datasource type $type",
        autoLog: true,
      );
    }
  }
}

/// The process-wide registry of named, configured data sources.
///
/// Each named entry pairs a [name] with its [settings] and, once
/// [initialize]d, the live [datasource]. [initializeDatasourceInfo] builds the
/// registry from a configuration map; [getDataSourceInfo] looks one up by name;
/// [closeAll] shuts them all down. A `delegateTo` setting aliases one name onto
/// another already-registered data source instead of opening a new connection.
class TomDataSourceInfo {
  /// All registered data sources, keyed by name.
  static Map<String, TomDataSourceInfo> datasources = {};

  /// The routing a multi-tenant deployment installs: maps a registered data
  /// source to the one the current tenant's data lives in (its schema or its
  /// database), or answers it unchanged. `null` routes nothing.
  ///
  /// Declared here and installed by the `tenancy` module, so this module does
  /// not depend on it.
  static TomDataSourceInfo Function(TomDataSourceInfo base)? router;

  /// [base] as the current tenant reaches it — see [router].
  static TomDataSourceInfo route(TomDataSourceInfo base) {
    final routing = router;
    return routing == null ? base : routing(base);
  }

  /// Returns the registered info for [dsName] as the current tenant reaches
  /// it ([route]), or `null` if none is registered.
  static TomDataSourceInfo? getDataSourceInfo(String dsName) {
    final base = datasources[dsName];
    return base == null ? null : route(base);
  }

  /// Returns the registered info for [dsName] itself, unrouted, or `null`.
  static TomDataSourceInfo? getBaseDataSourceInfo(String dsName) =>
      datasources[dsName];

  /// Builds and initialises a registry entry for every map-valued entry in
  /// [datasourceConfiguration]. Returns `1` on success.
  static Future<int> initializeDatasourceInfo(
    Map<String, dynamic> datasourceConfiguration,
  ) async {
    for (var entry in datasourceConfiguration.entries) {
      if (entry.value is Map) {
        // Read keys defensively. Config decoded from YAML/env arrives as a
        // `YamlMap` (`Map<dynamic, dynamic>`) or `Map<String, dynamic>` /
        // `Map<String, Object?>` — none of which is a `Map<String, Object>` for
        // the runtime `is` check (`dynamic`/`Object?` ⊄ `Object`), so the old
        // reified guard silently skipped every real config entry.
        // Normalise to `Map<String, dynamic>` with String keys before
        // registering.
        final raw = entry.value as Map;
        final settings = <String, dynamic>{
          for (final e in raw.entries) '${e.key}': e.value,
        };
        var dsi = TomDataSourceInfo(entry.key, settings);
        await dsi.initialize();
      }
    }
    return 1;
  }

  /// Closes every initialised data source in the registry.
  static Future<void> closeAll() async {
    for (TomDataSourceInfo dsi in datasources.values) {
      if (dsi._datasource != null) {
        await dsi._datasource!.close();
      }
    }
  }

  /// The registry key / logical name of this data source.
  String name;

  /// The driver type, resolved from [settings] during [initialize].
  late String type;

  /// The raw configuration for this data source.
  Map<String, dynamic> settings;
  TomDataSource? _datasource;

  /// Whether the entry has opened its data source — [datasource] answers it —
  /// as an entry registered by [initialize] has and a bare one has not.
  bool get hasDatasource => _datasource != null;

  /// Whether the underlying data source exists and reports operational.
  bool get isOperational => _datasource != null && _datasource!.isOperational();

  /// The live data source, or throws if it has not been initialised.
  TomDataSource get datasource {
    if (_datasource != null) {
      return _datasource!;
    }
    throw TomDatasourceInitException(
      "tom_datasource_info.get_datasource.datasource_is_null",
      "TomDatasourceInfo datasource is null.",
      autoLog: true,
    );
  }

  /// Creates an (uninitialised) registry entry from [name] and [settings].
  TomDataSourceInfo(this.name, this.settings);

  /// The [settings] keys this registry reads itself, and so does not pass on.
  ///
  /// `type` selects the driver and `delegateTo` aliases one name onto another;
  /// neither is a field of any driver. They are removed from the map before it
  /// reaches [TomDataSource.initialize] rather than being excused by an
  /// allowlist inside the unknown-key check, so that the boundary says the
  /// same thing twice over: a driver is handed only what is addressed to it,
  /// and every key it is handed has to bind.
  static const Set<String> registryKeys = {'type', 'delegateTo'};

  /// Registers this entry and opens its data source.
  ///
  /// With a `delegateTo` setting, aliases [name] onto the referenced
  /// already-registered data source. Otherwise resolves the `type`, creates the
  /// driver via [TomDataSource.createDatasourceOf], strips [registryKeys] from
  /// [settings], checks that every remaining key binds a field the driver
  /// declares, and initialises it with what is left. Throws a
  /// [TomDatasourceInitException] on any failure (missing delegate,
  /// absent/empty `type`, no driver for the type, or an unknown settings key).
  Future<void> initialize() async {
    String? delegate = settings["delegateTo"];
    if (delegate != null) {
      if (datasources[delegate] != null) {
        datasources[name] = datasources[delegate]!;
        return;
      } else {
        throw TomDatasourceInitException(
          "tom_datasource_info.initialize.delegate_not_found",
          "Datasource initialization faild: Datasource referred to as delegate $delegate not found.",
          autoLog: true,
        );
      }
    }
    datasources[name] = this;
    type = settings["type"] ?? "";
    if (type.isNotEmpty) {
      final datasourceCandidate = TomDataSource.createDatasourceOf(type);
      final driverSettings = <String, dynamic>{
        for (final e in settings.entries)
          if (!registryKeys.contains(e.key)) e.key: e.value,
      };
      _rejectUnknownSettings(datasourceCandidate, driverSettings);
      if (datasourceCandidate is TomSqlDatasource) {
        datasourceCandidate.registerAs(name);
      }
      await datasourceCandidate.initialize(driverSettings);
      _datasource = datasourceCandidate;
    } else {
      throw TomDatasourceInitException(
        "tom_datasource_info.initialize.no_type_specified",
        "Datasource definition doesn't contain 'type' attribute or it's empty",
        autoLog: true,
      );
    }
  }

  /// Throws when [driverSettings] carries a key [driver] declares no field for.
  ///
  /// A datasource block is a file the operator wrote, for a driver whose field
  /// set is fixed and shipped — so a key that binds nothing is a mistake, and
  /// the only question is whether it is reported or absorbed. Absorbed, it
  /// surfaces later as a connection error that names neither the schema nor the
  /// credentials the driver was never given, and never mentions the key that
  /// caused it, because nothing ever looked at it.
  ///
  /// That tolerance is right on the wire, where the sender may be newer than
  /// the receiver, and it is what the shared `tomReflectionInfo` provides. It
  /// is not right here, and the check is made *at the registry* rather than by
  /// giving the driver a strict converter, for two reasons. The name of the
  /// data source lives here and not in the driver, and it is the half of the
  /// message that tells an operator which block to open. And a check here
  /// covers every driver, including one the framework never saw — a driver
  /// that binds tolerantly cannot opt out of it.
  ///
  /// Every offending key is named, not just the first: a block with two typos
  /// in it should not take two restarts to fix.
  void _rejectUnknownSettings(
    TomDataSource driver,
    Map<String, dynamic> driverSettings,
  ) {
    final unknown = tomReflectionInfo.unknownFields(driver, driverSettings);
    if (unknown.isEmpty) return;
    throw TomDatasourceInitException(
      "tom_datasource_info.initialize.unknown_setting",
      "Datasource '$name' (type '$type') is configured with "
          "${unknown.length == 1 ? 'a setting' : 'settings'} "
          "${unknown.map((k) => "'$k'").join(', ')} that "
          "${unknown.length == 1 ? 'names' : 'name'} no field of "
          "${driver.runtimeType}. Check the spelling in the datasource "
          "configuration for '$name'.",
      parameters: {"datasource": name, "keys": unknown},
      autoLog: true,
    );
  }

  @override
  String toString() => "TomDataSourceInfo $name $type $_datasource";
}
