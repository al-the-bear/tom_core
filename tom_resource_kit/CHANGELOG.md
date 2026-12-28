# Changelog

## 1.0.0

### Added

- `resourcekit`, on tom_build_base: the commands `:tom-resources` (with
  `--check`), `:tom-resource-export` and `:tom-resource-import`, moved from
  buildkit (tom_build_kit 1.98.0) unchanged, with their tests (RK-TOMRES,
  RK-TOMXL; formerly BK-TOMRES, BK-TOMXL). They read the resource files with
  Tom Core's own resolver, text language and authorization parser, so they
  belong to Tom Core; buildkit runs them as a chained tool.
- Chained by buildkit, a relative folder or file the user gave is the one
  under the folder buildkit was started in (`TOM_NESTED_HOST_DIR`, on
  tom_build_base 2.80.2). RK-TOMXL-52.
