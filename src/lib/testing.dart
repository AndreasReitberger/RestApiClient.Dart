/// Test helpers for code that uses `ar_rest_api_client`: answer requests
/// from recorded fixtures and record anonymised fixtures from real servers.
///
/// Uses `dart:io` to read and write fixture files, so it is meant for VM
/// tests only. Do not import it from library code.
library;

export 'src/testing/fixture.dart';
export 'src/testing/fixture_client.dart';
export 'src/testing/recording_client.dart';
