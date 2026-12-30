/// Ownership-grant writes: when a principal creates a resource, record their
/// ownership as a C-5 [TomPrincipalResourceGrant] (`principal:resource -> owner`)
/// in the shared `main`/`auth_db` grant table.
///
/// This is the write half of the ownership model: ownership is an *explicit*
/// owner grant, not an implicit `workspace.owner_id` chain a resolver walks, so
/// the login can fold it into
/// [TomAccessControlInformation.resourceRoles] and the app/client resolve
/// resource-level access through the framework registry (C-5, G-AUTHZ-5). All
/// three of [AppWriteService]'s create paths — `createWorkspace`,
/// `createProject` and `createItem` — stamp the grant here after the row is
/// persisted, and the demo seed writes the same shape for the starter tree, so
/// seeded and runtime-created ownership share one representation.
///
/// Writes sit behind an [OwnershipGrantWriter] seam so the write service is pure
/// over whichever writer it is handed: [RepositoryOwnershipGrantWriter] is the
/// live query-backed writer wired at boot; [InMemoryOwnershipGrantWriter] is a
/// recording writer the write-path tests introspect (no database, no reflection).
library;

import 'package:advanced_todo_domain/advanced_todo_domain.dart';
import 'package:tom_core_server/tom_core_server.dart';

import 'share_delegation_store.dart';

/// Repository for the framework's [TomPrincipalResourceGrant] table
/// (`tom_principal_resource_grant`, datasource `main`).
///
/// The grant table is owned by `tom_core_server` on the framework default `main`
/// datasource. The app server's own records live on the named `app_db`
/// datasource, so the app-server boot binds `main` against the shared `auth_db`
/// connection and this singleton writes the ownership rows the auth server's
/// login then reads.
class PrincipalResourceGrantRepository
    extends TomSqlDatasourceRepository<TomPrincipalResourceGrant, int> {}

/// Process-wide singleton principal-resource-grant repository.
final principalResourceGrantRepository = PrincipalResourceGrantRepository();

/// The ownership-write seam the [AppWriteService] records ownership through.
///
/// A single method: stamp [principalId] as the [ProjectRole.owner] of the
/// resource identified by [resourceKey] (a `<type>:<id>` key from
/// [ResourceRoleKeys]). Putting the write behind a one-method interface lets the
/// service run against the live repository at boot and a recording store under
/// test, with identical call sites on both.
abstract class OwnershipGrantWriter {
  /// Records [principalId] as the owner of [resourceKey].
  Future<void> recordOwner(String principalId, String resourceKey);

  /// Removes every grant (any principal, any role) and every share delegation
  /// on [resourceKeys] — the access rows of resources that were deleted, so
  /// nothing keeps naming them.
  Future<void> revokeResources(Iterable<String> resourceKeys);
}

/// The query-backed [OwnershipGrantWriter] wired at boot.
///
/// Persists an `owner` grant row through the [principalResourceGrantRepository]
/// singleton over the `main` datasource (bound to `auth_db` at boot). Requires a
/// live connection and the reflection runtime, so it is exercised end-to-end (the
/// unit tests use [InMemoryOwnershipGrantWriter]).
class RepositoryOwnershipGrantWriter implements OwnershipGrantWriter {
  /// Creates the repository-backed writer (stateless; reads the singleton).
  const RepositoryOwnershipGrantWriter();

  @override
  Future<void> recordOwner(String principalId, String resourceKey) async {
    await principalResourceGrantRepository.save(
      TomPrincipalResourceGrant(
        principalId: principalId,
        resourceKey: resourceKey,
        role: ProjectRole.owner.name,
      ),
    );
  }

  @override
  Future<void> revokeResources(Iterable<String> resourceKeys) async {
    for (final key in resourceKeys) {
      final params = {'resourceKey': key};
      for (final grant
          in await principalResourceGrantRepository.findByQuerySentence(
            'FIND BY resource_key = :resourceKey',
            params,
          )) {
        await principalResourceGrantRepository.deleteById(grant.id);
      }
      for (final share
          in await principalDelegationRepository.findByQuerySentence(
            'FIND BY resource_key = :resourceKey',
            params,
          )) {
        await principalDelegationRepository.deleteById(share.id);
      }
    }
  }
}

/// A recording, database-free [OwnershipGrantWriter] for tests.
///
/// Holds the ownership grants it is asked to record, so a write-path test can
/// drive a create path through the service and assert the owner grant was
/// stamped for the creator — no connection or reflection.
///
/// Hand it the list an `InMemoryPrincipalResourceGrantStore` reads (that store
/// keeps the list it is given) and the [InMemoryShareDelegationStore] a test
/// shares through, and its writes and revocations are what the resolvers see.
class InMemoryOwnershipGrantWriter implements OwnershipGrantWriter {
  final List<TomPrincipalResourceGrant> _grants;

  /// The share store whose delegations [revokeResources] removes, if any.
  final InMemoryShareDelegationStore? shares;

  /// Creates the writer over [grants] (a fresh list by default).
  InMemoryOwnershipGrantWriter({
    List<TomPrincipalResourceGrant>? grants,
    this.shares,
  }) : _grants = grants ?? [];

  /// The ownership grants recorded so far (test introspection).
  List<TomPrincipalResourceGrant> get grants => List.unmodifiable(_grants);

  @override
  Future<void> recordOwner(String principalId, String resourceKey) async {
    _grants.add(
      TomPrincipalResourceGrant(
        principalId: principalId,
        resourceKey: resourceKey,
        role: ProjectRole.owner.name,
      ),
    );
  }

  @override
  Future<void> revokeResources(Iterable<String> resourceKeys) async {
    final keys = resourceKeys.toSet();
    _grants.removeWhere((g) => keys.contains(g.resourceKey));
    await shares?.removeDelegationsOn(keys);
  }
}
