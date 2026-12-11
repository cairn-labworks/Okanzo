import 'dart:io';

import 'package:integration_test/integration_test_driver_extended.dart';
import 'package:path/path.dart' as path;

Future<void> main() async {
  final String? serial = Platform.environment['ANDROID_SERIAL'];
  final String? directory = Platform.environment['CANVAS_EVIDENCE'];
  final String? sdk =
      Platform.environment['ANDROID_HOME'] ??
      Platform.environment['ANDROID_SDK_ROOT'];
  if (serial == null || !serial.startsWith('emulator-')) {
    throw StateError(
      'ANDROID_SERIAL must identify the dedicated tour emulator',
    );
  }
  if (directory == null || sdk == null) {
    throw StateError('CANVAS_EVIDENCE and ANDROID_HOME must be set');
  }
  final String adb = path.join(
    sdk,
    'platform-tools',
    Platform.isWindows ? 'adb.exe' : 'adb',
  );
  const String package = 'com.cairnlabworks.okanzo.debug';
  await Directory(directory).create(recursive: true);
  await integrationDriver(
    writeResponseOnFailure: true,
    responseDataCallback: (data) async {
      final Object? evidence = data?['tourEvidence'];
      if (evidence is! List<Object?>) {
        throw StateError('The tour did not return screenshot evidence');
      }
      for (final Object? record in evidence) {
        if (record is! Map<String, Object?>) {
          throw StateError('Invalid tour screenshot record');
        }
        final Object? name = record['name'];
        final Object? file = record['path'];
        if (name is! String ||
            !RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(name) ||
            file is! String ||
            !file.endsWith('/tour-evidence/$name.png')) {
          throw StateError('Invalid tour screenshot path');
        }
        final ProcessResult result = await Process.run(adb, <String>[
          '-s',
          serial,
          'exec-out',
          'run-as',
          package,
          'cat',
          file,
        ], stdoutEncoding: null);
        final Object? output = result.stdout;
        if (result.exitCode != 0 || output is! List<int>) {
          throw StateError('Could not pull screenshot $name: ${result.stderr}');
        }
        await File(path.join(directory, '$name.png')).writeAsBytes(output);
        final ProcessResult cleanup = await Process.run(adb, <String>[
          '-s',
          serial,
          'shell',
          'run-as',
          package,
          'rm',
          file,
        ]);
        if (cleanup.exitCode != 0) {
          throw StateError(
            'Could not clean screenshot $name: ${cleanup.stderr}',
          );
        }
      }
      await writeResponseData(data, destinationDirectory: directory);
    },
  );
}
