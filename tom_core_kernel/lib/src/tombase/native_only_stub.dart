/// What `tom_core_kernel.dart` exports in place of `tom_core_kernel_io.dart`
/// on a platform without `dart:io`: nothing.
///
/// The barrel exports the io library conditionally, so released dependants
/// that take a native-only name from the barrel keep compiling natively. On
/// the web this empty library is what the barrel exports instead, and a
/// native-only name used there is a compile error.
library;
