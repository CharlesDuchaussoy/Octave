import 'dart:ffi';

import 'package:path/path.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:sqlite3/open.dart';

/// The SQLite that comes with Windows 10 and 11.
void _useWindowsSqlite() {
  open.overrideFor(
    OperatingSystem.windows,
    () => DynamicLibrary.open('winsqlite3.dll'),
  );
}

/// sqflite has no Windows version: the library could not be saved there.
final DatabaseFactory windowsDatabaseFactory =
    createDatabaseFactoryFfi(ffiInit: _useWindowsSqlite);

/// Where the databases go on Windows: the folder of the app itself is
/// read-only once installed.
Future<String> windowsDatabasesPath() async =>
    join((await getApplicationSupportDirectory()).path, 'databases');
