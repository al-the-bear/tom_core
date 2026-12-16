/// The quorum from the server configuration's `quorum` key.
///
/// ```yaml
/// quorum:
///   threshold: 2
///   approvers:
///     - { id: alice, publicKey: <base64>, algorithm: ed25519 }
///     - { id: bob, publicKey: <base64>, algorithm: ml-dsa-65-ed25519 }
///     - { id: carol, username: carol }
///   rules:
///     - { methods: [DELETE], path: /admin/users/<id> }
///     - { permission: admin.keys }
///   lifetimeHours: 168        # default 7 days
///   store: sql                # or memory (the default)
///   datasource: main          # with store: sql
/// ```
library;

import '../configuration/base_server_configuration.dart';
import '../datasources/datasource_initialization.dart';
import 'quorum.dart';
import 'quorum_policy.dart';
import 'quorum_proposal.dart';
import 'quorum_sql.dart';

/// Reads the `quorum` configuration key.
abstract final class TomQuorumConfiguration {
  /// The configuration key.
  static const String configurationKey = 'quorum';

  /// The quorum the `quorum` key describes, or `null` when it is absent.
  ///
  /// Throws `quorum.config.invalid` for a value of the wrong shape,
  /// `quorum.approvers.invalid` for an approver set that cannot be, and
  /// `quorum.config.invalid_rule` for a rule naming neither path nor
  /// permission.
  static TomQuorum? fromConfiguration([
    TomServerConfigResourceProvider? config,
  ]) {
    final provider =
        config ?? TomServerConfigResourceProvider.getServerConfig();
    if (!provider.exists(configurationKey)) return null;
    final raw = provider.get(configurationKey);
    if (raw is! Map) throw _invalid("'quorum' must be a map.");
    final rules = <TomQuorumRule>[];
    for (final entry in (raw['rules'] as List?) ?? const []) {
      if (entry is! Map) throw _invalid('Each quorum rule must be a map.');
      rules.add(
        TomQuorumRule(
          methods: {
            for (final m in (entry['methods'] as List?) ?? const [])
              '$m'.toUpperCase(),
          },
          path: entry['path'] == null ? null : '${entry['path']}',
          permission: entry['permission'] == null
              ? null
              : '${entry['permission']}',
        ),
      );
    }
    final hours = raw['lifetimeHours'];
    final lifetime = hours == null ? null : int.tryParse('$hours');
    if (hours != null && (lifetime == null || lifetime <= 0)) {
      throw _invalid("'quorum.lifetimeHours' must be a positive number.");
    }
    final storeKind = '${raw['store'] ?? 'memory'}'.toLowerCase();
    final TomQuorumStore store;
    switch (storeKind) {
      case 'memory':
        store = TomMemoryQuorumStore();
      case 'sql':
        final name = raw['datasource'];
        final info = name == null
            ? null
            : TomDataSourceInfo.getBaseDataSourceInfo('$name');
        if (info == null) {
          throw _invalid(
            "The 'sql' quorum store needs a registered 'datasource'.",
          );
        }
        store = TomSqlQuorumStore(info.datasource);
      default:
        throw _invalid(
          "Unknown quorum store '$storeKind'; expected memory or sql.",
        );
    }
    return TomQuorum(
      policy: TomQuorumPolicy(
        rules: rules,
        approvers: TomQuorumApproverSet.fromJson(raw),
        proposalLifetime: lifetime == null
            ? const Duration(days: 7)
            : Duration(hours: lifetime),
      ),
      store: store,
    );
  }

  static TomQuorumException _invalid(String message) =>
      TomQuorumException('quorum.config.invalid', message, status: 500);
}
