import 'package:test/test.dart';
import 'package:tom_core_kernel_base/tom_core_kernel_base.dart';

/// Tests for UI authorization from an application's assembled authorization
/// file: the catalogue, the policy, the resolution rules of the workspace
/// guideline `ui_authorization.md` section 5, the adapter and
/// [TomAuthorization.refresh].

const _none = TomAuthState.none;
const _disabled = TomAuthState.disabled;
const _read = TomAuthState.read;
const _full = TomAuthState.full;

/// The catalogue the tests share: one package mounted under `files`.
const Map<String, dynamic> _catalogue = {
  'files': {
    'actions': {
      'renameAction': {
        'tags': ['edit'],
      },
      'deleteAction': {
        'tags': ['destructive', 'edit'],
      },
      'exportAction': {
        'tags': ['export'],
      },
      'aboutAction': <String, dynamic>{},
    },
    'views': {
      'explorerView': {
        'newFileButton': {
          'tags': ['edit'],
        },
        'filterField': <String, dynamic>{},
      },
      'diagnosticsView': {
        'default': 'none',
        'refreshButton': <String, dynamic>{},
        'detailsButton': {'default': 'full'},
      },
    },
    'terminal': {
      'tags': ['external'],
      'openTerminalAction': <String, dynamic>{},
    },
  },
};

TomCatalogueAuthorization _auth([Map<String, dynamic>? policy]) =>
    TomCatalogueAuthorization.fromJson({
      'catalogue': _catalogue,
      if (policy != null) 'policy': policy,
    });

TomPrincipal _principal(List<String> roles) => TomPrincipal(
  authenticated: true,
  user: TomUser(id: '1', username: 'ada'),
  aci: TomAccessControlInformation(roles: roles),
);

Matcher _faultAt(String path) => isA<TomCatalogueAuthorizationException>()
    .having((e) => e.path, 'path', path);

void main() {
  group('TomUiElementNames', () {
    test('a lowerCamelCase word with a type suffix is an element', () {
      for (final name in [
        'saveButton',
        'nameField',
        'explorerView',
        'textEditor',
        'colorPickerDialog',
        'renameAction',
      ]) {
        expect(TomUiElementNames.isElement(name), isTrue, reason: name);
      }
    });

    test('a section, a bare suffix or an upper-case word is not', () {
      for (final name in [
        'actions',
        'views',
        'Button',
        'SaveButton',
        'files',
      ]) {
        expect(TomUiElementNames.isElement(name), isFalse, reason: name);
      }
    });
  });

  group('catalogue', () {
    final auth = _auth();

    test('declares sections and elements, not what is missing', () {
      expect(auth.declares('files.actions'), isTrue);
      expect(auth.declares('files.actions.renameAction'), isTrue);
      expect(auth.declares('files.actions.copyAction'), isFalse);
      expect(auth.declares('other'), isFalse);
    });

    test('lists the element paths', () {
      expect(
        auth.elementPaths,
        containsAll([
          'files.actions.renameAction',
          'files.views.explorerView',
          'files.views.explorerView.newFileButton',
          'files.terminal.openTerminalAction',
        ]),
      );
      expect(auth.elementPaths, isNot(contains('files.actions')));
    });

    test('a default is inherited downwards, full when there is none', () {
      expect(auth.packageDefault('files.views.diagnosticsView'), _none);
      expect(
        auth.packageDefault('files.views.diagnosticsView.refreshButton'),
        _none,
      );
      expect(
        auth.packageDefault('files.views.diagnosticsView.detailsButton'),
        _full,
      );
      expect(auth.packageDefault('files.actions.renameAction'), _full);
    });

    test('an undeclared path has the default full', () {
      expect(
        auth.packageDefault('files.views.diagnosticsView.unknownButton'),
        _full,
      );
    });

    test('tags are inherited downwards and added to the own tags', () {
      expect(auth.tagsOf('files.terminal.openTerminalAction'), {'external'});
      expect(auth.tagsOf('files.actions.deleteAction'), {
        'destructive',
        'edit',
      });
      expect(auth.tagsOf('files.terminal.newAction'), {'external'});
    });

    test('the owner is the nearest element above a path', () {
      expect(
        TomCatalogueAuthorization.ownerOf(
          'files.views.explorerView.newFileButton',
        ),
        'files.views.explorerView',
      );
      expect(
        TomCatalogueAuthorization.ownerOf('files.actions.renameAction'),
        isNull,
      );
    });
  });

  group('without a policy', () {
    final auth = _auth();

    test('every principal gets the package defaults', () {
      expect(auth.resolve('files.actions.deleteAction', const []), _full);
      expect(auth.resolve('files.views.diagnosticsView', const ['x']), _none);
    });

    test('the owner narrows a wider default below it', () {
      expect(
        auth.resolve('files.views.diagnosticsView.detailsButton', const []),
        _none,
      );
    });
  });

  group('within one role', () {
    test('an exact path beats a pattern', () {
      final auth = _auth({
        'roles': {
          'viewer': {
            'fallback': 'default',
            'paths': {'files.*': 'read', 'files.actions.deleteAction': 'none'},
          },
        },
      });
      expect(auth.resolve('files.actions.deleteAction', ['viewer']), _none);
      expect(auth.resolve('files.actions.renameAction', ['viewer']), _read);
    });

    test('a longer pattern beats a shorter one, whatever the order', () {
      final auth = _auth({
        'roles': {
          'viewer': {
            'fallback': 'default',
            'paths': {
              'files.actions.*': 'disabled',
              '*': 'read',
              'files.*': 'full',
            },
          },
        },
      });
      expect(auth.resolve('files.actions.aboutAction', ['viewer']), _disabled);
      expect(auth.resolve('files.views.explorerView', ['viewer']), _full);
      expect(auth.resolve('other.thing', ['viewer']), _read);
    });

    test('prefix.* matches the node itself', () {
      final auth = _auth({
        'roles': {
          'viewer': {
            'fallback': 'default',
            'paths': {'files.views.explorerView.*': 'read'},
          },
        },
      });
      expect(auth.resolve('files.views.explorerView', ['viewer']), _read);
    });

    test('a path rule beats a tag rule', () {
      final auth = _auth({
        'roles': {
          'viewer': {
            'fallback': 'default',
            'paths': {'files.actions.renameAction': 'full'},
            'tags': {'edit': 'read'},
          },
        },
      });
      expect(auth.resolve('files.actions.renameAction', ['viewer']), _full);
      expect(auth.resolve('files.actions.deleteAction', ['viewer']), _read);
    });

    test('among matching tags the narrowest grade wins', () {
      final auth = _auth({
        'roles': {
          'viewer': {
            'fallback': 'default',
            'tags': {'edit': 'read', 'destructive': 'none'},
          },
        },
      });
      expect(auth.resolve('files.actions.deleteAction', ['viewer']), _none);
    });

    test('an inherited tag matches', () {
      final auth = _auth({
        'roles': {
          'viewer': {
            'fallback': 'default',
            'tags': {'external': 'disabled'},
          },
        },
      });
      expect(
        auth.resolve('files.terminal.openTerminalAction', ['viewer']),
        _disabled,
      );
    });

    test('fallback default gives the package default', () {
      final auth = _auth({
        'roles': {
          'viewer': {'fallback': 'default'},
        },
      });
      expect(auth.resolve('files.actions.aboutAction', ['viewer']), _full);
      expect(auth.resolve('files.views.diagnosticsView', ['viewer']), _none);
      expect(auth.resolve('not.declaredAction', ['viewer']), _full);
    });

    test('fallback closed gives none', () {
      final auth = _auth({
        'roles': {
          'guest': {
            'fallback': 'closed',
            'paths': {'files.actions.aboutAction': 'full'},
          },
        },
      });
      expect(auth.resolve('files.actions.aboutAction', ['guest']), _full);
      expect(auth.resolve('files.actions.renameAction', ['guest']), _none);
    });
  });

  group('the owner narrows', () {
    test('a child is never wider than its owner in the role', () {
      final auth = _auth({
        'roles': {
          'viewer': {
            'fallback': 'default',
            'paths': {
              'files.views.explorerView': 'read',
              'files.views.explorerView.filterField': 'full',
            },
          },
        },
      });
      expect(
        auth.resolve('files.views.explorerView.filterField', ['viewer']),
        _read,
      );
    });

    test('a section above is no owner', () {
      final auth = _auth({
        'roles': {
          'guest': {
            'fallback': 'closed',
            'paths': {'files.actions.aboutAction': 'full'},
          },
        },
      });
      // files.actions resolves to none for the guest, yet it is a section.
      expect(auth.resolve('files.actions', ['guest']), _none);
      expect(auth.resolve('files.actions.aboutAction', ['guest']), _full);
    });
  });

  group('across roles', () {
    final auth = _auth({
      'roles': {
        'viewer': {
          'fallback': 'default',
          'tags': {'edit': 'read'},
        },
        'reviewer': {
          'fallback': 'closed',
          'paths': {'files.actions.renameAction': 'disabled'},
        },
        'editor': {'fallback': 'default'},
      },
    });

    test('the widest grade wins', () {
      expect(auth.resolve('files.actions.renameAction', ['viewer']), _read);
      expect(
        auth.resolve('files.actions.renameAction', ['viewer', 'reviewer']),
        _read,
      );
      expect(
        auth.resolve('files.actions.renameAction', ['viewer', 'editor']),
        _full,
      );
    });

    test('roles the policy does not list are ignored', () {
      expect(
        auth.resolve('files.actions.renameAction', ['viewer', 'unknown']),
        _read,
      );
    });
  });

  group('the role *', () {
    test('applies to a principal holding none of the listed roles', () {
      final auth = _auth({
        'roles': {
          'editor': {'fallback': 'default'},
          '*': {
            'fallback': 'closed',
            'paths': {'files.actions.aboutAction': 'full'},
          },
        },
      });
      expect(auth.resolve('files.actions.aboutAction', const []), _full);
      expect(auth.resolve('files.actions.renameAction', ['visitor']), _none);
      expect(auth.resolve('files.actions.renameAction', ['editor']), _full);
    });

    test('does not add to a principal holding a listed role', () {
      final auth = _auth({
        'roles': {
          'viewer': {'fallback': 'closed'},
          '*': {'fallback': 'default'},
        },
      });
      expect(auth.resolve('files.actions.aboutAction', ['viewer']), _none);
    });

    test('without it such a principal gets none', () {
      final auth = _auth({
        'roles': {
          'editor': {'fallback': 'default'},
        },
      });
      expect(auth.resolve('files.actions.aboutAction', const []), _none);
    });
  });

  group('global', () {
    final auth = _auth({
      'global': {
        'paths': {
          'files.terminal.*': 'none',
          'files.views.explorerView': 'read',
        },
      },
      'roles': {
        'admin': {
          'fallback': 'default',
          'paths': {'*': 'full'},
        },
      },
    });

    test('is a ceiling whatever the roles', () {
      expect(
        auth.resolve('files.terminal.openTerminalAction', ['admin']),
        _none,
      );
      expect(auth.resolve('files.views.explorerView', ['admin']), _read);
    });

    test('on an owner caps the elements below it', () {
      expect(
        auth.resolve('files.views.explorerView.newFileButton', ['admin']),
        _read,
      );
    });

    test('leaves everything else alone', () {
      expect(auth.resolve('files.actions.deleteAction', ['admin']), _full);
    });
  });

  group('validation', () {
    TomCatalogueAuthorization parse(Map<String, dynamic> json) =>
        TomCatalogueAuthorization.fromJson(json);

    test('an unknown grade names its place', () {
      expect(
        () => parse({
          'catalogue': {
            'files': {
              'saveAction': {'default': 'maybe'},
            },
          },
        }),
        throwsA(_faultAt('catalogue.files.saveAction.default')),
      );
      expect(
        () => parse({
          'policy': {
            'roles': {
              'viewer': {
                'fallback': 'default',
                'paths': {'files.*': 'hidden'},
              },
            },
          },
        }),
        throwsA(_faultAt('policy.roles.viewer.paths.files.*')),
      );
    });

    test('an unknown tag names its place', () {
      expect(
        () => parse({
          'catalogue': {
            'files': {
              'saveAction': {
                'tags': ['edit', 'dangerous'],
              },
            },
          },
        }),
        throwsA(_faultAt('catalogue.files.saveAction.tags[1]')),
      );
      expect(
        () => parse({
          'policy': {
            'roles': {
              'viewer': {
                'fallback': 'default',
                'tags': {'dangerous': 'none'},
              },
            },
          },
        }),
        throwsA(_faultAt('policy.roles.viewer.tags.dangerous')),
      );
    });

    test('an invalid pattern names its place', () {
      for (final pattern in ['files.*.saveAction', 'files..x', '.*', 'a*']) {
        expect(
          () => parse({
            'policy': {
              'global': {
                'paths': {pattern: 'none'},
              },
            },
          }),
          throwsA(_faultAt('policy.global.paths.$pattern')),
          reason: pattern,
        );
      }
    });

    test('a role without a fallback, or with an unknown one, is refused', () {
      expect(
        () => parse({
          'policy': {
            'roles': {'viewer': <String, dynamic>{}},
          },
        }),
        throwsA(_faultAt('policy.roles.viewer')),
      );
      expect(
        () => parse({
          'policy': {
            'roles': {
              'viewer': {'fallback': 'open'},
            },
          },
        }),
        throwsA(_faultAt('policy.roles.viewer.fallback')),
      );
    });

    test('a node that is not an object, or a bad name, is refused', () {
      expect(
        () => parse({
          'catalogue': {
            'files': {'saveAction': 'full'},
          },
        }),
        throwsA(_faultAt('catalogue.files.saveAction')),
      );
      expect(
        () => parse({
          'catalogue': {
            'files': {'a.b': <String, dynamic>{}},
          },
        }),
        throwsA(_faultAt('catalogue.files.a.b')),
      );
    });

    test('unknown keys are refused', () {
      expect(
        () => parse({'catalog': <String, dynamic>{}}),
        throwsA(_faultAt('catalog')),
      );
      expect(
        () => parse({
          'policy': {'groups': <String, dynamic>{}},
        }),
        throwsA(_faultAt('policy.groups')),
      );
      expect(
        () => parse({
          'policy': {
            'global': {'tags': <String, dynamic>{}},
          },
        }),
        throwsA(_faultAt('policy.global.tags')),
      );
      expect(
        () => parse({
          'policy': {
            'roles': {
              'viewer': {'fallback': 'default', 'when': 'x'},
            },
          },
        }),
        throwsA(_faultAt('policy.roles.viewer.when')),
      );
    });

    test('the root holds no default or tags', () {
      expect(
        () => parse({
          'catalogue': {'default': 'none'},
        }),
        throwsA(_faultAt('catalogue')),
      );
    });
  });

  group('load', () {
    test('reads with the given reader', () async {
      final auth = await TomCatalogueAuthorization.load(
        'app_auth.json',
        (path) async =>
            '{"catalogue": {"files": {"saveAction": {"default": "read"}}}}',
      );
      expect(auth.resolve('files.saveAction', const []), _read);
    });

    test('names the file in a fault', () async {
      await expectLater(
        TomCatalogueAuthorization.load(
          'app_auth.json',
          (path) async => '{"catalogue": {"files": 1}}',
        ),
        throwsA(_faultAt('app_auth.json: catalogue.files')),
      );
      await expectLater(
        TomCatalogueAuthorization.load('app_auth.json', (path) async => '[1'),
        throwsA(_faultAt('app_auth.json')),
      );
    });
  });

  group('TomCatalogueAuthorizationAdapter', () {
    tearDown(TomAuthorization.reset);

    final auth = _auth({
      'roles': {
        'editor': {'fallback': 'default'},
        '*': {
          'fallback': 'closed',
          'paths': {'files.actions.aboutAction': 'full'},
        },
      },
    });

    test('reads the principal on every resolve', () {
      TomPrincipal? principal;
      TomAuthorization.adapter = TomCatalogueAuthorizationAdapter(
        auth,
        principal: () => principal,
      );
      expect(TomAuthorization.resolveAuth('files.actions.renameAction'), _none);
      principal = _principal(['editor']);
      expect(TomAuthorization.resolveAuth('files.actions.renameAction'), _full);
      principal = _principal(['guest']);
      expect(TomAuthorization.resolveAuth('files.actions.renameAction'), _none);
      expect(TomAuthorization.resolveAuth('files.actions.aboutAction'), _full);
    });

    test('narrowedBy: the narrower answer wins where it applies', () {
      final adapter = TomCatalogueAuthorizationAdapter(
        auth,
        principal: () => _principal(['editor']),
      );
      // Closed outside its own keys: it would hide every UI path.
      const roles = TomResourceRoleAdapter({'project.42': 'viewer'});
      TomResourceRoleRegistry.register('viewer', TomAuthState.read);
      addTearDown(TomResourceRoleRegistry.reset);

      final everywhere = adapter.narrowedBy(roles);
      expect(everywhere.resolveAuth('files.actions.renameAction'), _none);

      final dataOnly = adapter.narrowedBy(
        roles,
        appliesTo: (path) => path.startsWith('project.'),
      );
      expect(dataOnly.resolveAuth('files.actions.renameAction'), _full);
      expect(dataOnly.resolveAuth('project.42'), _read);
      expect(dataOnly.resolveAuth('project.7'), _none);

      final twice = dataOnly.narrowedBy(
        TomResourceRoleAdapter(const {}),
        appliesTo: (path) => path == 'files.actions.renameAction',
      );
      expect(twice.resolveAuth('files.actions.renameAction'), _none);
      expect(twice.resolveAuth('files.actions.aboutAction'), _full);
    });
  });

  group('TomAuthorization.refresh', () {
    tearDown(TomAuthorization.reset);

    test('bumps the revision and calls the listeners', () {
      var calls = 0;
      void listener() => calls++;
      TomAuthorization.addListener(listener);
      addTearDown(() => TomAuthorization.removeListener(listener));

      final before = TomAuthorization.revision;
      TomAuthorization.refresh();
      expect(TomAuthorization.revision, before + 1);
      expect(calls, 1);

      TomAuthorization.removeListener(listener);
      TomAuthorization.refresh();
      expect(calls, 1);
    });

    test('installing another adapter refreshes, the same one does not', () {
      var calls = 0;
      void listener() => calls++;
      TomAuthorization.addListener(listener);
      addTearDown(() => TomAuthorization.removeListener(listener));

      final adapter = TomCatalogueAuthorizationAdapter(
        _auth(),
        principal: () => null,
      );
      TomAuthorization.adapter = adapter;
      TomAuthorization.adapter = adapter;
      expect(calls, 1);
      TomAuthorization.reset();
      expect(calls, 2);
    });
  });
}
