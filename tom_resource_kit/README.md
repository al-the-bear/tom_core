# Tom Resource Kit

`resourcekit`: a Tom Core application's resource files assembled from the packages it uses and checked, and a
package's texts handed to translation tools as XLIFF 2.0 and taken back.

| Command | What it does |
| --- | --- |
| `:tom-resources` | Assemble an application's texts (one file per language) and its authorization file from the packages its `buildkit.yaml` `tom-resources:` section mounts, each under its scope, with Tom Core's structural resolver; then the resource check. `--check` writes nothing and fails when a committed file is stale |
| `:tom-resource-export` | One XLIFF 2.0 file per target language from a package's reference texts: every marker an inline code, every plural form the language needs a unit |
| `:tom-resource-import` | Translated XLIFF files back into the package's language files; a unit with a code missing, added or moved, or a count lacking a plural form, refuses the file |

It reads the files as the application does at run time: Tom Core's resource hierarchy (`TomResourceHierarchy`), text
language (`TomTextTemplate`, `TomTextFunctions`, `TomPluralRules`) and authorization parser
(`TomCatalogueAuthorization`), from `tom_core_kernel_base`. That is why it is part of Tom Core and not of buildkit,
whose packages depend on nothing outside the tom_basics repository.

buildkit still offers the commands: `buildkit :tom-resources`, `:tom-resource-export` and `:tom-resource-import` run
resourcekit as a chained tool, and `buildkit :build` runs `resourcekit :tom-resources` first.

```bash
resourcekit -p my_app :tom-resources            # assemble and write
resourcekit -p my_app :tom-resources --check    # write nothing; exit 1 when a committed file differs
resourcekit -p rename_demo :tom-resource-export --languages de,fr
resourcekit -p rename_demo :tom-resource-import translations/in/rename_demo_de.xlf
```

The configuration, the assembly, the resource check and the XLIFF mapping:
[doc/resourcekit_user_guide.md](doc/resourcekit_user_guide.md).
