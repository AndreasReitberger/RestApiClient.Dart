import 'dart:typed_data';

/// A file in a multipart upload, see `RestApiClient.upload`.
final class RestFile {
  /// A file from memory.
  new bytes(
    this.field,
    Uint8List bytes, {
    required this.filename,
    this.contentType = 'application/octet-stream',
  }) : stream = Stream.value(bytes),
       length = bytes.length;

  /// A file read from [stream] with a known [length] in bytes.
  const new stream(
    this.field,
    this.stream, {
    required this.length,
    required this.filename,
    this.contentType = 'application/octet-stream',
  });

  /// Name of the form field, for example `file`.
  final String field;

  /// File name sent to the server.
  final String filename;

  /// MIME type of the file.
  final String contentType;

  /// The file content.
  final Stream<List<int>> stream;

  /// Length of the content in bytes.
  final int length;
}
