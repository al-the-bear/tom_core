# resourcekit user guide

resourcekit (package `tom_resource_kit`, part of Tom Core) assembles a Tom Core application's resource files and
hands a package's texts to translation tools and back. It is built on tom_build_base like buildkit, testkit and issuekit:
the same selection (`-p`, `-s`, `-r`, `--group`), `--dry-run`, `--help` and run records.

buildkit chains it: `buildkit :tom-resources`, `:tom-resource-export` and `:tom-resource-import` run resourcekit
with buildkit's selection, options and arguments (`nested_tools:` of `buildkit_master.yaml`), and `buildkit :build`
runs `resourcekit :tom-resources` first in every project with a `tom-resources:` section. A relative folder or file
given to the commands is the one under the folder you started in, whether that started resourcekit or buildkit. The binary is in the binaries
layer (`$TOM_BINARY_PATH/<platform>/resourcekit`); `buildkit :compiler` in `tom_resource_kit` builds it.

The workspace guidelines `i18n.md` (texts) and `ui_authorization.md` (authorization files) say what the packages
write; this guide says what the commands do with it.

## The tom-resources command

The `tom-resources` command assembles an application's resource files from the packages it uses, each package's block
placed under the scope the application mounts it with instead of under the package name. A package mounted under two
scopes appears twice; a nested scope `a.b` nests its block one level deeper. It writes:

- **the texts**: one JSON file per language, from the packages' `lib/resources/<package>_<language>.json` (the
  workspace guideline `_agent_guidelines/i18n.md`, section 8);
- **the authorization file**: from the packages' `lib/resources/<package>_auth.json` and the application's policy
  (`auth_policy.yaml`), checked with Tom Core's own parser (the workspace guideline
  `_agent_guidelines/ui_authorization.md`, section 6).

Both are assembled with Tom Core's structural resolver (`TomResourceHierarchy`, `tom_core_kernel`'s
`doc/resources/text_language.md`, "Structure of the resources"), so the shipped files hold no `@` directive, and the
texts are then checked (see [The resource check](#the-resource-check)).

`buildkit :build` runs it first in every project with a `tom-resources:` section, so the files are current before the Flutter
build.

**Syntax:**

```bash
resourcekit :tom-resources                  # assemble and write
resourcekit :tom-resources --check          # write nothing; exit 1 when a committed file differs
resourcekit -p tom_forge_app :tom-resources
```

**Configuration** (the project's `buildkit.yaml`):

```yaml
tom-resources:
  languages: [en, de]                                  # the first is the reference language (default [en])
  output: assets/resources/{app}_{language}.json       # the default; {app} is the pubspec name
  dart: lib/generated/{app}_texts.g.dart               # optional: every language as a Dart const map
  overrides: lib/resources/overrides_{language}.json   # optional: laid over the result last
  auth-output: assets/resources/{app}_auth.json        # the default
  auth-policy: auth_policy.yaml                        # the default; the file is optional
  functions: [dealerLine]                              # optional: text functions the application registers
  script-evaluator: false                              # the default: the application installs no !{ } evaluator
  mounts:
    - scope: app
      package: my_app                                  # the application's own texts
    - scope: files
      package: rename_demo
    - scope: workbench.explorer                        # the same package a second time
      package: rename_demo
```

The packages' files are found through the application's package configuration (`.dart_tool/package_config.json`;
run `pub get` first), so a mounted package must be one of its dependencies. The output has the scopes' first segments
at its top level, the mounts in their order and each block in its file's order: an unchanged input gives an unchanged
file. The `dart:` file (`const Map<String, Map<String, Object?>> textResources`, by language code) is for a program
that cannot read a file at start, such as a compiled command-line tool; install a language with
`TomTextResourceProvider.from(textResources['en']!)`.

An overrides file has the output's shape. Each of its texts must replace one the assembly produced, except under the
top-level sections `form` and `file`, Tom Core's global captions, which are added.

**The authorization file** (`{app}_auth.json`) holds `catalogue`, every mounted package's
`lib/resources/<package>_auth.json` block under its scope in the mounts' order, and then `policy`, the
application's `auth_policy.yaml` as written (left out when there is none). A package without an authorization file is
skipped; with no such package and no policy, no file is written. The text files hold nothing of it. Each package's
file and the policy are read with `TomCatalogueAuthorization` of `tom_core_kernel`, the parser the application loads
the file with at run time, so the build refuses what the application would. Application code installs it with
`TomCatalogueAuthorization.load` and `TomCatalogueAuthorizationAdapter`.

The command fails, naming package, scope and entry, for:

- a mounted package without a file for the reference language;
- two mounts whose blocks would overwrite each other: the same scope, an entry both place, or a scope that is an entry
  of a package mounted before it (a scope inside another package's block where that block has no such entry is
  allowed) — for the texts and the authorization file alike;
- an override for an entry that does not exist;
- a scope Tom Core refuses (an empty segment) or a segment that is no identifier;
- a mounted package that is not a dependency, a malformed section;
- a package's authorization file Tom Core refuses (an unknown grade or tag, a node that is no object), naming the file
  and the entry (`rename_demo_auth.json: rename_demo.rename.renameButton.tags[0]: unknown tag ...`);
- a policy Tom Core refuses — an unknown tag, grade or fallback, a role without a `fallback`, an invalid pattern, an
  unknown key — or a path pattern that matches no element of the assembled catalogue, naming the policy file and the
  entry (`auth_policy.yaml: roles.viewer.paths.files.*: ...`).

A language a package lacks is filled from the reference language, entry by entry, and reported as a warning.

**Structural values are resolved at build time.** Each mount is a stem: the package's block placed under its scope,
read from the package's own file (the reference language below the language's own file); the application's overrides
are the last stem, and for the authorization file the policy. Values that begin with `@` are carried out:

| Value | In a package's resource file |
| --- | --- |
| `"@ref:.sibling"`, `"@ref:..up"`, `"@ref:app.main.title"` | the value at that key of the assembled file: relative to the key that holds it, or absolute across mounts (by the scopes) |
| `"@file:mails/welcome.tpl"` | the file's text, beside the package's resource file |
| `"@tree:shared/address.yaml"` | the file's tree (JSON or YAML), beside the package's resource file |
| `"...": "@ref:..buttons"` | the entries of that map added to this one; its own keys win |
| `"@remove"` | the key deleted from the stems below (in an overrides file: from the packages' texts) |
| `"@raw:…"` | a raw text: kept as written in the shipped file; every reader delivers it without the prefix, unrendered |
| `"@@…"` | a text that begins with `@` |

A missing target or file and a cycle fail the command, naming the language, the key and the file. Context stems
(`forge_app@EU`) are not assembled: they come from a source the application reads at run time. Neither are named
hierarchies: an assembly holds only its mounts, so `@ref:key@tom_default` is a missing target, and a text that imports
from one (`@{key@tom_default}`) is reported by the check below.

### The resource check

After the assembly, and with `--check` too, every text of every language is checked; an error fails the command and
nothing is written:

| Finding | Level | When |
| --- | --- | --- |
| `malformed_text` | error | a text that does not parse in the text language |
| `unknown_function` | error | a function that neither Tom Core's registry (`TomTextFunctions`) nor `functions:` names |
| `script_without_evaluator` | error | a `!{ … }` script while `script-evaluator` is not `true` |
| `named_hierarchy` | warning | a text that imports from a named hierarchy (`@{key@tom_default}`): the assembled file does not hold it, so the application must read it from a source at run time |
| `parameter_not_passed` | error | a translation or an override that uses a `${name}` the package's reference text does not: the code renders the package's text with the reference text's parameters, so the value is never passed |
| `parameter_unused` | warning | a translation or an override that leaves out a parameter the reference text uses |
| `raw_mismatch` | warning | a translation or an override that is a raw text (`@raw:`) where the reference text is not, or the reverse: one is rendered, the other shown as written. A raw text is otherwise not checked: it is never parsed and passes no parameter |
| `required_key_missing` | error | an element of a Tom widget lacks a key the widget requires |
| `key_not_read` | warning | an element of a Tom widget holds a text no widget with that id reads (widgets sharing an id, such as a menu item and its text, read their keys together) |

The parameters are compared with the package's reference text because that is the code's contract: the package's own
coverage test (`tom_resource_testing`) holds its reference texts to the calls that render them.

The widget keys come from `tom_flutter_ui`'s catalogues (`tomWrapperTextKeys`, `tomFormFieldTextKeys`), which it
ships as data in `lib/resources/tom_flutter_ui_text_keys.json`; the check runs when the application depends on
`tom_flutter_ui`. The mounted packages' `lib/` is read lexically for Tom widgets built with a literal `tomId`
(`TomTextField(tomId: 'nameField', …)`, at the call's own level, not in a nested widget), and every element under the
package's scope whose path ends in that `tomId` is held to the widget's keys. A widget whose element kind has a key list
of its own (`tomWrapperTextKeysBySuffix`, `wrappersBySuffix` in the data file) is held to that list when the last
segment of its `tomId` ends in the kind's suffix: `TomTextField(tomId: 'querySearchField')` is a search box, which
requires its `hint` and reads no `label`.

| Option | Description |
| --- | --- |
| `--check` | Write nothing; exit 1 when a committed file (texts or authorization) differs from a fresh assembly, or the resource check finds an error |

Run it by hand, as part of `:build`, or as a pipeline step; it is never scheduled.

## The tom-resource-export and tom-resource-import commands

Translation tools (Crowdin, Phrase, Lokalise, Weblate, Trados, memoQ) do not know the text language's markers, and
some read them wrongly (`%{if …}` looks like Ruby's `%{name}`). The two commands hand a package's texts to them as
**XLIFF 2.0**, the OASIS exchange format they all read, with every marker an **inline code**: a protected token the
translator can move inside the sentence but not edit. `:tom-resource-export` writes the files, the translator works in
the tool, and `:tom-resource-import` takes the files back into the package's language files.

```bash
resourcekit -p rename_demo :tom-resource-export                     # into build/translations/ of the package
resourcekit -p rename_demo :tom-resource-export translations/out    # into a folder of your choice
resourcekit -p rename_demo :tom-resource-export --languages de,fr
resourcekit -p rename_demo :tom-resource-import                     # every rename_demo_<language>.xlf there
resourcekit -p rename_demo :tom-resource-import translations/in/rename_demo_de.xlf
resourcekit -p rename_demo :tom-resource-import translations/in --dry-run
```

A folder or file given as the argument is relative to the folder `bk` is started in. A file of another package is
left to that package's run. The texts are the package's own (`lib/resources/<package>_<language>.json`). An
application's own texts are its package's file. The packages it mounts are exported in their own packages.

The package's `buildkit.yaml` may say which languages it is translated into (schema:
`.tom/json-schema/buildkit/buildkit.schema.json`, `tom-resource-translation`):

```yaml
tom-resource-translation:
  reference: en               # the language the texts are written in (default: tom-resources' first, else en)
  languages: [de, fr, pl]     # default: tom-resources' other languages, else the language files the package has
  dir: build/translations     # the exchange folder, relative to the package (the default)
```

| Option | Command | Description |
| --- | --- | --- |
| `--dir <dir>` | both | The exchange folder, relative to the folder `bk` is started in (also the export's first argument) |
| `--languages de,fr` | export | The target languages, instead of the configuration's |
| `--reference en` | export | The reference language, instead of the configuration's |
| `--dry-run` | import | Check every unit and run the resource check, write nothing |

### What the export writes

One file per target language, `<dir>/<package>_<language>.xlf`, with one `<file id="<package>">` whose units are the
reference texts in file order:

- **A unit per text, its id the key** (`renameDialog.title`). A key that is no XML name token (`zoneName.Europe/Berlin`)
  gets an id with the other characters written `_xHHHH_`, and the key as its `name`. `canResegment="no"` keeps the
  sentence in one segment.
- **Notes** for the translator: `tom:suffix` is the element's type suffix (`Dialog`). `tom:element` says what the text is
  (*the title of the Dialog "renameDialog"*). `tom:parameters` lists the reference text's parameters. A count's form
  gets `tom:form`, and `tom:source-form` when the reference lacks that form. A raw text gets `tom:raw`. An existing
  translation whose markers differ from the reference gets `tom:previous`.
- **Markers as inline codes.** The markers themselves travel in `<originalData>` (`dataRef`), so the codes carry the
  exact marker back:

| Marker | Code |
| --- | --- |
| `${name}`, `${order.total\|number}`, `${f(${x})}`, `#{tenant}` | `<ph equiv="name" disp="${name}"/>`, `subType` `tom:parameter` or `tom:context` |
| `@{.other.key}`, `!{ … }` | `<ph/>`, `tom:import` or `tom:script` |
| `%{if …}…%{endif}`, `%{for …}…%{endfor}` | `<pc dispStart="%{if …}" dispEnd="%{endif}">…</pc>` around what the block holds (`tom:if`, `tom:for`) |
| `%{elseif …}`, `%{else}` | `<ph/>` inside the `<pc>` of their condition (`tom:elseif`, `tom:else`) |

  Every code is `canCopy="no" canDelete="no"` and may be reordered. A doubled prefix (`$${name}`) is plain text there
  (`${name}`). A raw text (`@raw:`) is plain text without codes.

- **Counts:** a count text (`{"one": …, "other": …}`) is one unit per plural form the target language needs
  (`TomPluralRules.formsOf`: Polish adds `few` and `many`), forms the reference lacks included. Their source is the
  reference's `other` text. A `zero` the reference words is exported too.
- **Existing translations** of the language are the units' targets (`state="translated"`) when they carry the same
  markers, so a tool shows what is already done.
- **Structure is not exported:** key directives (`<name>@<path>@<stem>`), the `...` spread, `@ref:` references,
  `@file:`, `@tree:` and `@remove` belong to the file's structure, not to its texts.

### What the import refuses

The import reads the files a tool returns: `<pc>` or `<sc/>`/`<ec/>` pairs, several segments, `<mrk>` annotations and
`<cp/>` characters. It puts each code's marker where the translator left it, writes the text between codes with any
marker opening escaped, and lays the texts over `lib/resources/<package>_<language>.json` in the reference's order.
Texts without a target are left out (the assembly fills them from the reference language). Entries the import does not
touch, such as structure and texts it holds no unit for, are kept.

It **refuses** a file, naming every unit and writing nothing, when:

- a code of the source is missing from the target, is there twice, or a code is added;
- a block's code is not a paired code, or a code is moved out of the block it belongs to (an `%{else}` outside its
  `%{if}`, a parameter moved out of a `%{for}`): the pairing is broken;
- an `<sc/>` has no `<ec/>` in the element it opens in;
- a count lacks a translated form the language needs;
- the text a unit becomes does not parse.

A unit the reference no longer has, and a reference text that changed since the export, are reported as warnings.
Then the **resource check** of `:tom-resources` ([The resource check](#the-resource-check)) runs on the result, with
the package mounted under its own name. An error writes nothing, and the import fails.

Run both by hand; they are never scheduled.
