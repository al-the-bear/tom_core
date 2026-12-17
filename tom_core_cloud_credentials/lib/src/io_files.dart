// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// Reading a small text file from disk — a projected token, an
/// authorization token file — the default of every `readFile` parameter.
library;

import 'dart:io';

/// The text of the file at [path].
Future<String> tomReadTextFile(String path) => File(path).readAsString();
