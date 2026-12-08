import 'dart:io';

import 'package:ar_rest_api_client/ar_rest_api_client.dart';
import 'package:test/test.dart';

void main() {
  test('package version matches pubspec.yaml', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    expect(pubspec, contains('name: $packageName'));
    expect(pubspec, contains('version: $packageVersion'));
  });
}
