/// The sample's personal data, registered with `TomPrivacy`: what an erasure
/// of a user reaches, and what their subject-access export holds.
///
/// The back-office server is the one process that reaches both databases — the
/// app server's `app_db` and the auth server's `auth_db` — through those
/// servers' own repositories, which is why the registration lives here rather
/// than in either of them. What each row does when its user is erased is
/// declared on the records themselves:
///
/// | Record | Field | Erasure |
/// | ------ | ----- | ------- |
/// | `WorkspaceRecord` | `ownerId` | deleted — and with it, by the schema's `ON DELETE CASCADE`, its projects, lists, items and comments |
/// | `ItemRecord` | `assigneeId`, `reporterId` | unlinked: the item stays in someone else's workspace |
/// | `CommentRecord` | `authorId` | anonymized: the comment stays in its thread, its author and its `body` removed |
/// | `GroupMemberRecord`, `UserRoleRecord` | `userId` | deleted |
/// | `TomPrincipalResourceGrant` | `principalId` | deleted: the user's ownership and other resource grants |
/// | `TomPrincipalDelegation` | `delegatorId`, `delegateId` | deleted: every share the user made or received |
/// | `UserRecord` | `id` | deleted; `username`, `displayName` and `email` are personal, so their audit values are sealed for the user |
///
/// Workspaces come first, so the rows they cascade away are not visited twice;
/// the user's own account comes last.
///
/// One thing the registration cannot reach: *other* principals' grants and
/// shares on the resources the erasure deletes. The deleted workspaces take
/// their projects, lists and items with them by `app_db`'s cascade, but the
/// grants and shares naming those resources live in `auth_db` and name another
/// principal, so no `@TomDataSubject` field leads to them. [eraseOpsSubject]
/// is therefore how this sample erases a user: it collects the resource keys of
/// the user's workspaces and everything in them, runs `TomPrivacy.erase`, and
/// then revokes every grant and share on those keys — the same revocation the
/// app server's `deleteWorkspace` performs.
library;

import 'package:advanced_app_server/advanced_app_server.dart';
import 'package:advanced_auth_server/advanced_auth_server.dart'
    hide principalDelegationRepository, principalResourceGrantRepository;
import 'package:advanced_todo_domain/advanced_todo_domain.dart';
import 'package:tom_core_server/tom_core_server.dart';

/// Registers the sample's records with `TomPrivacy`, in the order an erasure
/// visits them — see the library documentation.
void registerOpsPersonalData() {
  TomPrivacy.register(workspaceRepository);
  TomPrivacy.register(itemRepository);
  TomPrivacy.register(commentRepository);
  TomPrivacy.register(GroupMemberRepository());
  TomPrivacy.register(UserRoleRepository());
  TomPrivacy.register(principalResourceGrantRepository);
  TomPrivacy.register(principalDelegationRepository);
  TomPrivacy.register(userRepository);
}

/// Erases the user [userId] as `TomPrivacy.erase` does, and revokes the grants
/// and shares other principals hold on the resources the erasure deletes.
///
/// The keys are collected before the erasure — the user's workspaces and,
/// through `resourcesWithin`, their projects, lists and items — because the
/// cascade removes the rows they are read from. The revocation follows the
/// erasure, so a failed erasure revokes nothing. Run it as the ops service
/// (`runAsOpsService`), as every erasure here is.
Future<TomErasureReport> eraseOpsSubject(
  int userId, {
  bool keepAuditKeys = false,
}) => TomDataScope.runUnscoped(() async {
  const children = RepositoryAppReadStore();
  final keys = <String>[];
  for (final workspace in await workspaceRepository.findByQuerySentence(
    'FIND BY owner_id = :ownerId',
    {'ownerId': userId},
  )) {
    final id = workspace.id;
    if (id == null) continue;
    for (final r in await resourcesWithin(
      children,
      AppResourceTypes.workspace,
      id,
    )) {
      keys.add(ResourceRoleKeys.forResource(r.type, '${r.id}'));
    }
  }
  final report = await TomPrivacy.erase(userId, keepAuditKeys: keepAuditKeys);
  await const RepositoryOwnershipGrantWriter().revokeResources(keys);
  return report;
});
