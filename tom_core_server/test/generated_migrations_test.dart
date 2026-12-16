/// The PostgreSQL and SQLite reference migrations are exactly what the
/// generator writes from the canonical ones — so a canonical migration changed
/// without regenerating is caught here rather than by a deployment.
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../tool/generate_reference_migrations.dart';

void main() {
  for (final target in referenceMigrationTargets) {
    group(target.label, () {
      final migrations = referenceMigrations(
        Directory.current,
        target,
      ).toList();

      test(
        'every canonical reference migration has a ${target.label} form',
        () {
          expect(migrations, isNotEmpty);
          for (final (_, generated) in migrations) {
            expect(
              generated.existsSync(),
              isTrue,
              reason:
                  '${p.relative(generated.path)} is missing — run '
                  'dart run tool/generate_reference_migrations.dart',
            );
          }
        },
      );

      test('each ${target.label} form is the generator\'s output for its '
          'source', () {
        for (final (canonical, generated) in migrations) {
          if (!generated.existsSync()) continue;
          expect(
            generated.readAsStringSync(),
            referenceMigration(
              target,
              canonicalPathOf(canonical),
              canonical.readAsStringSync(),
            ),
            reason:
                '${p.relative(generated.path)} differs from '
                '${p.relative(canonical.path)} — run '
                'dart run tool/generate_reference_migrations.dart',
          );
        }
      });

      test('no ${target.label} migration is left without a canonical '
          'source', () {
        final expected = {
          for (final (_, generated) in migrations) p.relative(generated.path),
        };
        final present = [
          for (final entity in Directory('example').listSync(recursive: true))
            if (entity is File &&
                entity.path.contains(
                  '${p.separator}${target.folder}${p.separator}',
                ) &&
                entity.path.endsWith('.sql'))
              p.relative(entity.path),
        ];
        expect(present.where((path) => !expected.contains(path)), isEmpty);
      });
    });
  }
}
