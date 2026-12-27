# Tom ResourceKit — Test Coverage

The tests of resourcekit's commands, run with `testkit :test` in this package.

## Overview

| # | Feature Area | Test IDs | Test File |
| --- | --- | --- | --- |
| 1 | [`:tom-resources`](#1-tom-resources) | 23 | `tom_resources_test.dart` |
| 2 | [Resolution and the resource check](#2-resolution-and-the-resource-check) | 20 | `tom_resources_resolve_check_test.dart` |
| 3 | [`:tom-resource-export` and `:tom-resource-import`](#3-tom-resource-export-and-tom-resource-import) | 25 | `tom_resource_translation_test.dart` |
| — | **Total** | **68** | |

## 1. `:tom-resources`

**Test file:** `test/tom_resources_test.dart` (RK-TOMRES-1..13 and 17..22 call the assembly on fixture packages written under `.dart_tool`; 14..15 and 23..24 run `bin/resourcekit.dart` on them)

| ID | Feature | Status | How to Test |
| --- | --- | --- | --- |
| RK-TOMRES-1 | Mounts and output | ✅ | The application's own texts and a package under their scopes, written to the default output in the mounts' order, each block in its file's order. |
| RK-TOMRES-2 | Two scopes, a nested scope | ✅ | A package mounted twice appears twice; `workbench.explorer` nests one level deeper. |
| RK-TOMRES-3 | Stable output, `check` | ✅ | A second run writes nothing; the check passes, then reports a changed file and writes nothing. |
| RK-TOMRES-4 | Overrides | ✅ | An override replaces a text; Tom Core's `form` captions are added. |
| RK-TOMRES-5 | A missing language | ✅ | A package without the language and one lacking entries are filled from English, in English's order, each with a warning. |
| RK-TOMRES-6 | The Dart source | ✅ | `dart:` writes `textResources` with every language's map. |
| RK-TOMRES-7 | Dart escaping | ✅ | Quotes, dollars and line breaks are escaped. |
| RK-TOMRES-8 | No reference file | ✅ | A mounted package without its English file is reported with package and scope. |
| RK-TOMRES-9 | The same scope twice | ✅ | Reported, naming both packages. |
| RK-TOMRES-10 | A scope that is another package's entry | ✅ | Reported in either order of the mounts. |
| RK-TOMRES-11 | Inside another block, no such entry | ✅ | Allowed: the package is placed beside the block's own entries. |
| RK-TOMRES-12 | An override for nothing | ✅ | Reported with its path. |
| RK-TOMRES-13 | Malformed input | ✅ | Scopes Tom Core refuses, an unknown key, no mounts, a package that is no dependency. |
| RK-TOMRES-14 | The command | ✅ | `:tom-resources` writes the file; `--check` passes, then fails once the file is changed. |
| RK-TOMRES-15 | A report fails the command | ✅ | Exit 1 with the message. |
| RK-TOMRES-17 | The authorization file | ✅ | Each package's `_auth.json` under its scopes (twice for a package mounted twice), a package without one skipped, no `policy` key without a policy; the text files hold none of it. |
| RK-TOMRES-18 | Nothing to authorize | ✅ | No package file and no policy: no authorization file. |
| RK-TOMRES-19 | The policy, stable output, other paths | ✅ | The policy follows the catalogue as written (key order kept); a second run leaves the file unchanged; `auth-output` and `auth-policy` move both files. |
| RK-TOMRES-20 | Collisions | ✅ | Two mounts at one scope, a mount inside another's entry: the texts' rules and messages. |
| RK-TOMRES-21 | A package file Tom Core refuses | ✅ | The message names the package's file and the entry. |
| RK-TOMRES-22 | The policy checked | ✅ | An unknown tag, an unknown grade, a role without a fallback, a pattern matching no element (a typo, a package without elements, a section), each naming the policy file and the entry. |
| RK-TOMRES-23 | `--check` and the authorization file | ✅ | Passes after a run, fails once the policy changes, naming the file. |
| RK-TOMRES-24 | A refused policy fails the command | ✅ | Exit 1 with the policy file and entry. |

## 2. Resolution and the resource check

**Test file:** `test/tom_resources_resolve_check_test.dart` (fixture packages written under `.dart_tool`; 36 runs `bin/resourcekit.dart`)

| ID | Feature | Status | How to Test |
| --- | --- | --- | --- |
| RK-TOMRES-25 | Key directives resolved | ✅ | `@ref` (relative, absolute, across mounts), the `...` spread and `@remove` resolved; the files hold none. |
| RK-TOMRES-26 | `@file` and `@tree` | ✅ | Read beside the package. |
| RK-TOMRES-27 | A missing `@ref` target | ✅ | Fails, naming the key and the package file. |
| RK-TOMRES-28 | A cycle | ✅ | Fails. |
| RK-TOMRES-29 | The authorization file resolved | ✅ | `@ref` in a package file resolved too. |
| RK-TOMRES-30 | Functions | ✅ | An unknown function is an error and nothing is written; one the application declares is known. |
| RK-TOMRES-31 | Scripts | ✅ | A `!{ }` script needs a declared evaluator; a text that does not parse is an error. |
| RK-TOMRES-32 | Parameters | ✅ | A parameter the code never passes is an error; one left out a warning. |
| RK-TOMRES-33 | A widget with a literal `tomId` | ✅ | Its required keys must be there; a text it does not read is reported. |
| RK-TOMRES-34 | Reading the code | ✅ | Comments, strings, interpolation and nested widgets do not mislead it. |
| RK-TOMRES-35 | Configuration | ✅ | `functions` and `script-evaluator` validated. |
| RK-TOMRES-36 | The command | ✅ | A check error fails `:tom-resources` and `--check` with its finding. |
| RK-TOMRES-37 | Shared `tomId` | ✅ | Widgets sharing one read their keys together. |
| RK-TOMRES-38 | Named hierarchies | ✅ | No stem of an assembly: `@ref` into one fails, an import from one is a warning. |
| RK-TOMRES-39 | A package below another | ✅ | Mounted below another package, resolved in place. |
| RK-TOMRES-40 | Element suffix key lists | ✅ | A widget whose suffix has its own key list is checked against it. |
| RK-TOMRES-41 | Deferred references | ✅ | Key directives resolved at build time; deferred references stay as written. |
| RK-TOMRES-42 | A deferred reference without a literal alternative | ✅ | A warning; its marker the code never passes a warning too. |
| RK-TOMRES-43 | A broken deferred reference | ✅ | A missing literal alternative or an unknown mode fails the assembly. |
| RK-TOMRES-44 | Raw texts | ✅ | Shipped as written and never checked; a translation differing in being raw is a warning. |

## 3. `:tom-resource-export` and `:tom-resource-import`

**Test file:** `test/tom_resource_translation_test.dart` (RK-TOMXL-1..41 call the library on a fixture package written under `.dart_tool`; 50..51 run `bin/resourcekit.dart` on it)

| ID | Feature | Status | How to Test |
| --- | --- | --- | --- |
| RK-TOMXL-1 | A parameter | ✅ | A `<ph/>` naming it, its marker kept: the text comes back as it was. |
| RK-TOMXL-2 | Blocks | ✅ | `%{if}` and `%{for}` are `<pc>`; `%{elseif}`, `%{else}` and a parameter inside are codes of their block. |
| RK-TOMXL-3 | A doubled prefix | ✅ | `$${name}` is plain `${name}` in XLIFF and doubled again on the way back. |
| RK-TOMXL-4 | Writing and reading | ✅ | A document written and read keeps its codes, their markers and the target language. |
| RK-TOMXL-10 | The export | ✅ | One file per language, a unit per text in file order; key directives and `@ref:` left out. |
| RK-TOMXL-11 | Notes and codes | ✅ | `tom:suffix`, `tom:element`, `tom:parameters`; the `<ph/>` and `<pc>` as written. |
| RK-TOMXL-12 | Plural forms | ✅ | Polish gets `one`, `few`, `many`, `other`; a form the reference lacks takes its `other` text, with a note. |
| RK-TOMXL-13 | Existing translations | ✅ | The target when the markers match; a `tom:previous` note when they do not. |
| RK-TOMXL-20 | The round trip | ✅ | Reordered placeholders and a moved condition come back and render; raw and escaped texts kept; an untranslated text left out. |
| RK-TOMXL-21 | A tool's file | ✅ | `<sc/>`/`<ec/>` pairs and two segments are read as one text. |
| RK-TOMXL-22 | An existing language file | ✅ | What the import does not touch, structure included, is kept. |
| RK-TOMXL-23 | Nothing translated | ✅ | No language file is written. |
| RK-TOMXL-30 | A missing placeholder | ✅ | Refused, naming the unit; nothing written. |
| RK-TOMXL-31 | An added placeholder | ✅ | Refused. |
| RK-TOMXL-32 | A placeholder twice | ✅ | Refused. |
| RK-TOMXL-33 | An `%{else}` out of its condition | ✅ | Refused: the pairing is broken. |
| RK-TOMXL-34 | A block as a standalone code | ✅ | Refused. |
| RK-TOMXL-35 | An `<sc/>` without `<ec/>` | ✅ | The file is refused, naming the unit. |
| RK-TOMXL-36 | A count without a needed form | ✅ | Refused, naming the forms. |
| RK-TOMXL-37 | Another package's file | ✅ | Refused. |
| RK-TOMXL-40 | Configuration | ✅ | `tom-resource-translation:` languages and dir, the language files without it, `--languages`; an unknown key. |
| RK-TOMXL-41 | Unit ids | ✅ | A key that is no XML name token gets an encoded id and its key as `name`. |
| RK-TOMXL-50 | The commands | ✅ | `:tom-resource-export <dir>` writes there; `:tom-resource-import <file>` takes only that file back. |
| RK-TOMXL-51 | A refused unit | ✅ | Fails `:tom-resource-import`, naming the unit. |
| RK-TOMXL-52 | Chained by buildkit | ✅ | Run with `--nested` in the package folder and `TOM_NESTED_HOST_DIR` set: a positional folder and `--dir` are the host start folder's, not the package's. |
