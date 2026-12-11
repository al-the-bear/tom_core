import 'dart:convert';
import 'dart:io';

import 'package:advanced_todo_domain/advanced_todo_domain.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart'
    show
        TomAuthState,
        TomClass,
        TomObservableEnum,
        TomResourceRoleRegistry,
        TomString,
        tomReflector;
import 'package:test/test.dart';

// The single test-only reflection seed for this package (G-REFL-2).
import 'run_all_tests.reflection.dart';

void main() {
  setUpAll(initializeReflection);

  group('User', () {
    test('constructs with sensible defaults', () {
      final user = User();
      expect(user.id.get(), '');
      expect(user.username.get(), '');
      expect(user.statusValue, UserStatus.active);
    });

    test('round-trips every field', () {
      final user = User()
        ..id.set('u1')
        ..username.set('alice')
        ..displayName.set('Alice')
        ..email.set('alice@example.com')
        ..avatarRef.set('avatars/alice.png')
        ..statusValue = UserStatus.suspended;
      expect(user.id.get(), 'u1');
      expect(user.username.get(), 'alice');
      expect(user.displayName.get(), 'Alice');
      expect(user.email.get(), 'alice@example.com');
      expect(user.avatarRef.get(), 'avatars/alice.png');
      expect(user.status.get(), 'suspended');
      expect(user.statusValue, UserStatus.suspended);
      expectEveryFieldExercised(user, User());
    });
  });

  group('Workspace', () {
    test('constructs with a null createdAt', () {
      expect(Workspace().createdAt.getOrNull(), isNull);
    });

    test('round-trips every field', () {
      final created = DateTime.utc(2026, 1, 2, 3, 4);
      final workspace = Workspace()
        ..id.set('w1')
        ..name.set('Acme Engineering')
        ..ownerId.set('u1')
        ..createdAt.set(created);
      expect(workspace.id.get(), 'w1');
      expect(workspace.name.get(), 'Acme Engineering');
      expect(workspace.ownerId.get(), 'u1');
      expect(workspace.createdAt.getOrNull(), created);
      expectEveryFieldExercised(workspace, Workspace());
    });
  });

  group('Project', () {
    test('constructs unarchived', () {
      expect(Project().archived.get(), isFalse);
    });

    test('round-trips every field', () {
      final project = Project()
        ..id.set('p1')
        ..workspaceId.set('w1')
        ..name.set('Website relaunch')
        ..description.set('Q1 marketing site')
        ..colour.set('#3366FF')
        ..archived.set(true);
      expect(project.id.get(), 'p1');
      expect(project.workspaceId.get(), 'w1');
      expect(project.name.get(), 'Website relaunch');
      expect(project.description.get(), 'Q1 marketing site');
      expect(project.colour.get(), '#3366FF');
      expect(project.archived.get(), isTrue);
      expectEveryFieldExercised(project, Project());
    });
  });

  group('TodoList', () {
    test('constructs at position zero', () {
      expect(TodoList().position.get(), 0);
    });

    test('round-trips every field', () {
      final list = TodoList()
        ..id.set('l1')
        ..projectId.set('p1')
        ..name.set('Sprint backlog')
        ..position.set(3);
      expect(list.id.get(), 'l1');
      expect(list.projectId.get(), 'p1');
      expect(list.name.get(), 'Sprint backlog');
      expect(list.position.get(), 3);
      expectEveryFieldExercised(list, TodoList());
    });
  });

  group('TodoItem', () {
    test('constructs with workflow defaults', () {
      final item = TodoItem();
      expect(item.statusValue, TodoStatus.backlog);
      expect(item.priorityValue, TodoPriority.medium);
      expect(item.labelValue, TodoLabel.feature);
      expect(item.dueDate.getOrNull(), isNull);
      expect(item.estimateHours.getOrNull(), isNull);
      expect(item.tags.length, 0);
    });

    test('round-trips every field', () {
      final due = DateTime.utc(2026, 3, 10);
      final created = DateTime.utc(2026, 3, 1);
      final updated = DateTime.utc(2026, 3, 5);
      final item = TodoItem()
        ..id.set('i1')
        ..listId.set('l1')
        ..title.set('Ship advanced_todo_domain')
        ..description.set('Define the extended entities')
        ..statusValue = TodoStatus.inReview
        ..priorityValue = TodoPriority.critical
        ..labelValue = TodoLabel.bug
        ..assigneeId.set('u1')
        ..reporterId.set('u2')
        ..dueDate.set(due)
        ..estimateHours.set(4.5)
        ..attachment.set('items/i1/spec.pdf')
        ..createdAt.set(created)
        ..updatedAt.set(updated);
      item.tags.add(TomString('backend'));
      item.tags.add(TomString('reflection'));

      expect(item.id.get(), 'i1');
      expect(item.listId.get(), 'l1');
      expect(item.title.get(), 'Ship advanced_todo_domain');
      expect(item.description.get(), 'Define the extended entities');
      expect(item.status.get(), 'inReview');
      expect(item.statusValue, TodoStatus.inReview);
      expect(item.priority.get(), 'critical');
      expect(item.priorityValue, TodoPriority.critical);
      expect(item.label.get(), 'bug');
      expect(item.labelValue, TodoLabel.bug);
      expect(item.assigneeId.get(), 'u1');
      expect(item.reporterId.get(), 'u2');
      expect(item.dueDate.getOrNull(), due);
      expect(item.estimateHours.getOrNull(), 4.5);
      // Covered like any other member: `attachment` is server-minted on upload
      // and does not travel back on save, but that is a wire-contract property.
      // On the entity it is an ordinary TomString, and this test is the entity's
      // round-trip — excluding it here would assert nothing about the wire and
      // would leave the sample's one separately-graded field untested.
      expect(item.attachment.get(), 'items/i1/spec.pdf');
      expect(item.createdAt.getOrNull(), created);
      expect(item.updatedAt.getOrNull(), updated);
      expect(item.tags.length, 2);
      expect(item.tags[0].get(), 'backend');
      expect(item.tags[1].get(), 'reflection');
      expectEveryFieldExercised(item, TodoItem());
    });

    test('unknown stored status falls back to backlog', () {
      final item = TodoItem()..status.set('bogus');
      expect(item.statusValue, TodoStatus.backlog);
    });
  });

  group('TodoComment', () {
    test('round-trips every field', () {
      final created = DateTime.utc(2026, 4, 1, 9);
      final comment = TodoComment()
        ..id.set('c1')
        ..itemId.set('i1')
        ..authorId.set('u1')
        ..body.set('Looks good to me')
        ..createdAt.set(created);
      expect(comment.id.get(), 'c1');
      expect(comment.itemId.get(), 'i1');
      expect(comment.authorId.get(), 'u1');
      expect(comment.body.get(), 'Looks good to me');
      expect(comment.createdAt.getOrNull(), created);
      expectEveryFieldExercised(comment, TodoComment());
    });
  });

  group('Subtask', () {
    test('constructs undone at position zero', () {
      final subtask = Subtask();
      expect(subtask.done.get(), isFalse);
      expect(subtask.position.get(), 0);
    });

    test('round-trips every field', () {
      final subtask = Subtask()
        ..id.set('s1')
        ..itemId.set('i1')
        ..title.set('Write the test')
        ..done.set(true)
        ..position.set(2);
      expect(subtask.id.get(), 's1');
      expect(subtask.itemId.get(), 'i1');
      expect(subtask.title.get(), 'Write the test');
      expect(subtask.done.get(), isTrue);
      expect(subtask.position.get(), 2);
      expectEveryFieldExercised(subtask, Subtask());
    });
  });

  group('Share', () {
    test('defaults to the viewer role', () {
      expect(Share().projectRole.get(), 'viewer');
      expect(Share().projectRoleValue, ProjectRole.viewer);
    });

    test('round-trips every field', () {
      final created = DateTime.utc(2026, 5, 1);
      final share = Share()
        ..id.set('sh1')
        ..resourceType.set('project')
        ..resourceId.set('p1')
        ..granteeUserId.set('u2')
        ..projectRoleValue = ProjectRole.editor
        ..grantedById.set('u1')
        ..createdAt.set(created);
      expect(share.id.get(), 'sh1');
      expect(share.resourceType.get(), 'project');
      expect(share.resourceId.get(), 'p1');
      expect(share.granteeUserId.get(), 'u2');
      expect(share.projectRole.get(), 'editor');
      expect(share.projectRoleValue, ProjectRole.editor);
      expect(share.grantedById.get(), 'u1');
      expect(share.createdAt.getOrNull(), created);
      expectEveryFieldExercised(share, Share());
    });

    test('unknown stored role falls back to viewer', () {
      final share = Share()..projectRole.set('bogus');
      expect(share.projectRoleValue, ProjectRole.viewer);
    });
  });

  group('enums', () {
    test('every enum value round-trips through its stored name', () {
      for (final status in TodoStatus.values) {
        final item = TodoItem()..statusValue = status;
        expect(item.statusValue, status);
        expect(item.status.get(), status.name);
      }
      for (final priority in TodoPriority.values) {
        final item = TodoItem()..priorityValue = priority;
        expect(item.priorityValue, priority);
      }
      for (final label in TodoLabel.values) {
        final item = TodoItem()..labelValue = label;
        expect(item.labelValue, label);
      }
      for (final userStatus in UserStatus.values) {
        final user = User()..statusValue = userStatus;
        expect(user.statusValue, userStatus);
      }
      for (final role in ProjectRole.values) {
        final share = Share()..projectRoleValue = role;
        expect(share.projectRoleValue, role);
        expect(share.projectRole.get(), role.name);
      }
    });

    test('enum display text resolves as a global.<enumtype>.<value> key '
        '(G-RES-5), carrying no hardcoded string', () {
      // The enum names the concept; the text lives in the resource bundle, and
      // the key is derived by the framework — this domain owns no label table.
      // Asserted here because these are the keys the served bundle must carry.
      String keyOf(Enum value) =>
          TomObservableEnum.resourceKeysFor(value).single;

      expect(keyOf(TodoStatus.inReview), 'global.todostatus.inreview');
      expect(keyOf(TodoPriority.critical), 'global.todopriority.critical');
      expect(keyOf(TodoLabel.docs), 'global.todolabel.docs');
      expect(keyOf(UserStatus.suspended), 'global.userstatus.suspended');
      expect(keyOf(ProjectRole.commenter), 'global.projectrole.commenter');
    });
  });

  group('resource-role vocabulary', () {
    setUp(TomResourceRoleRegistry.reset);
    tearDown(TomResourceRoleRegistry.reset);

    test('maps owner/editor to full and commenter/viewer to read (C-5)', () {
      registerProjectRoleVocabulary();
      expect(
        TomResourceRoleRegistry.stateFor(ProjectRole.owner.name),
        TomAuthState.full,
      );
      expect(
        TomResourceRoleRegistry.stateFor(ProjectRole.editor.name),
        TomAuthState.full,
      );
      expect(
        TomResourceRoleRegistry.stateFor(ProjectRole.commenter.name),
        TomAuthState.read,
      );
      expect(
        TomResourceRoleRegistry.stateFor(ProjectRole.viewer.name),
        TomAuthState.read,
      );
    });

    test('registers a grade for every ProjectRole', () {
      registerProjectRoleVocabulary();
      for (final role in ProjectRole.values) {
        expect(
          TomResourceRoleRegistry.stateFor(role.name),
          isNotNull,
          reason: 'ProjectRole.${role.name} must have a grade mapping',
        );
      }
    });

    test('is idempotent — re-registering re-establishes the same mapping', () {
      registerProjectRoleVocabulary();
      registerProjectRoleVocabulary();
      expect(
        TomResourceRoleRegistry.stateFor(ProjectRole.owner.name),
        TomAuthState.full,
      );
      expect(
        TomResourceRoleRegistry.stateFor(ProjectRole.viewer.name),
        TomAuthState.read,
      );
    });
  });

  group('resource-role keys', () {
    test('builds <type>:<id> keys for each resource kind', () {
      expect(ResourceRoleKeys.workspace('1'), 'workspace:1');
      expect(ResourceRoleKeys.project('7'), 'project:7');
      expect(ResourceRoleKeys.list('12'), 'list:12');
      expect(ResourceRoleKeys.item('34'), 'item:34');
    });

    test('forResource composes the type token and id', () {
      expect(
        ResourceRoleKeys.forResource(ResourceRoleKeys.projectType, '7'),
        ResourceRoleKeys.project('7'),
      );
    });
  });

  group('the reflected view', () {
    // Every other group constructs an entity and reads its fields back, which
    // exercises the observable wrappers, not the reflection seed. Persistence
    // maps these entities by reflected member and the client forms bind by
    // member name, so the seed is what the runtimes depend on; this group
    // asserts it against the source.

    /// Each entity, the source file declaring it, and a fresh instance.
    final entities = <(String, TomClass Function())>[
      ('user', User.new),
      ('workspace', Workspace.new),
      ('project', Project.new),
      ('todo_list', TodoList.new),
      ('todo_item', TodoItem.new),
      ('todo_comment', TodoComment.new),
      ('subtask', Subtask.new),
      ('share', Share.new),
    ];

    for (final (file, create) in entities) {
      test(
        '$file: the seed reflects exactly the fields the source declares',
        () {
          final entity = create();
          // Registered: a type the seed does not cover cannot be reflected.
          expect(
            () => tomReflector.reflectType(entity.runtimeType),
            returnsNormally,
          );

          // Declared: every entity field is written `late final <name> = Tom…`,
          // so the source is readable without the analyzer. A field added or
          // renamed without regenerating the seed makes the two lists differ.
          final declared = RegExp(r'^  late final (\w+) = Tom', multiLine: true)
              .allMatches(File('lib/src/$file.dart').readAsStringSync())
              .map((m) => m.group(1)!)
              .toList();
          expect(declared, isNotEmpty);
          expect(
            entity.getValues().keys.toList(),
            declared,
            reason:
                '$file.dart and the reflection seed disagree - regenerate it '
                'with buildkit :reflectiongenerator',
          );
        },
      );
    }

    test('a populated TodoItem survives the reflected JSON round trip', () {
      // TodoItem carries every field kind the domain uses: strings, the
      // string-backed enums, a nullable DateTime and double, and a list.
      final item = TodoItem()
        ..id.set('i1')
        ..title.set('Ship it')
        ..statusValue = TodoStatus.inReview
        ..priorityValue = TodoPriority.critical
        ..dueDate.set(DateTime.utc(2026, 3, 10))
        ..estimateHours.set(4.5)
        ..createdAt.set(DateTime.utc(2026, 3, 1));
      item.tags
        ..add(TomString('backend'))
        ..add(TomString('reflection'));

      final wire = jsonEncode(item.toJson());
      final restored = TodoItem()..fromJson(wire);

      expect(jsonEncode(restored.toJson()), wire);
      expect(restored.statusValue, TodoStatus.inReview);
      expect(restored.dueDate.getOrNull(), DateTime.utc(2026, 3, 10));
      expect(restored.estimateHours.getOrNull(), 4.5);
      expect(restored.tags.map((t) => t.get()).toList(), [
        'backend',
        'reflection',
      ]);
    });
  });

  group('the gradable item vocabulary', () {
    test('gradableItemKeys names the seven item fields, in display order', () {
      // The one deliberate literal spelling of the set outside its declaration.
      // Every other reader - the app server's resolver and write path, the app
      // client's form test, the auth server's seed guard, the cross-tier run -
      // reads `gradableItemKeys` itself, so a change to the declaration flows to
      // all of them silently. This is where such a change has to be made on
      // purpose: an eighth field, a rename or a reordering fails here first.
      expect(gradableItemKeys, const [
        'todo.item.title',
        'todo.item.status',
        'todo.item.priority',
        'todo.item.assigneeId',
        'todo.item.dueDate',
        'todo.item.estimate',
        'todo.item.description',
      ]);
    });

    test('every role grades exactly those keys, in the same order', () {
      // The matrix's columns are the vocabulary: a cell for a key the form does
      // not have, or a key some role leaves ungraded, is a matrix out of step
      // with the declaration.
      for (final MapEntry(key: role, value: grades)
          in projectRoleFieldGrades.entries) {
        expect(
          grades.keys.toList(),
          gradableItemKeys,
          reason: '${role.name} grades a different key set',
        );
      }
      expect(projectRoleFieldGrades.keys.toSet(), ProjectRole.values.toSet());
    });

    test('every grade sits at or below its role\'s resource-level ceiling', () {
      // The item screen composes the two layers as
      // `resourceState.narrow(grade)`, with the resource state resolved through
      // the registry this package registers. The vocabulary's header states
      // that the narrow is an identity over the matrix - the composition
      // reproduces `projectRoleFieldGrades` exactly - and that holds only while
      // no cell exceeds its role's ceiling. A regrade that gave a commenter
      // `full` on a field would be silently capped at `read` by the screen and
      // enforced as `full` by nobody; this is where it fails instead.
      registerProjectRoleVocabulary();
      for (final role in ProjectRole.values) {
        final ceiling = TomResourceRoleRegistry.stateFor(role.name)!;
        final grades = {
          ...projectRoleFieldGrades[role]!,
          itemAttachmentGradeKey: projectRoleAttachmentGrades[role]!,
        };
        for (final MapEntry(key: key, value: grade) in grades.entries) {
          expect(
            ceiling.narrow(grade),
            grade,
            reason:
                '${role.name} is graded ${grade.name} on $key, above its '
                'resource-level ceiling ${ceiling.name}',
          );
        }
      }
    });

    test('the attachment column is graded separately, never as a field', () {
      expect(gradableItemKeys, isNot(contains(itemAttachmentGradeKey)));
      expect(
        projectRoleAttachmentGrades.keys.toSet(),
        ProjectRole.values.toSet(),
      );
    });
  });
}

/// Asserts that no field of [populated] still holds the value a freshly built
/// [pristine] of the same entity carries — that the caller really did exercise
/// *every* reflected field, not only the ones it remembered.
///
/// This is what lets the "round-trips every field" tests keep their name. The
/// entities are `@tomReflector`ed, so `TomClass.getValues()` enumerates their
/// members by name; asking the entity for its field list instead of restating
/// the list here means a newly added field is covered by construction — the
/// test fails, naming it, until it is set. Without this the claim decays
/// silently on the next field, which is exactly how `TodoItem.attachment` came
/// to be the one member of fifteen that nothing here touched.
///
/// Every field of all eight entities differs from its default once populated,
/// so the check needs no per-entity exemption list. If a future field cannot
/// meaningfully be set to a non-default value, exempt it here by name with the
/// reason — do not drop the call.
///
/// Scope: the member list comes from reflection, so a field typed into an
/// entity but not yet regenerated into the seed is invisible here. The
/// `the reflected view` group closes that from the other side - it reads the
/// declared fields from the source and fails until the seed is regenerated.
void expectEveryFieldExercised(TomClass populated, TomClass pristine) {
  final defaults = pristine.getValues();
  final actual = populated.getValues();
  expect(
    actual.keys.toSet(),
    defaults.keys.toSet(),
    reason: 'populated and pristine must expose the same reflected members',
  );
  // Compare encoded, so collection members (TodoItem.tags) compare by content
  // rather than by identity.
  final untouched = [
    for (final name in actual.keys)
      if (jsonEncode(actual[name]) == jsonEncode(defaults[name])) name,
  ];
  expect(
    untouched,
    isEmpty,
    reason:
        '${populated.runtimeType} fields still at their default, so this test '
        'does not actually cover them: ${untouched.join(', ')}',
  );
}
