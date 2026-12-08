import 'dart:typed_data';

/// A file in a multipart upload, see `RestApiClient.upload`.
final class RestFile {
  /// A file from memory. It can be sent again, for example after a token
  /// refresh.
  new bytes(
    this.field,
    Uint8List bytes, {
    required this.filename,
    this.contentType = 'application/octet-stream',
  }) : _bytes = bytes,
       _stream = null,
       length = bytes.length;

  /// A file read once from [stream] with a known [length] in bytes.
  ///
  /// Requests with stream files are not repeated after a token refresh.
  const new stream(
    this.field,
    Stream<List<int>> stream, {
    required this.length,
    required this.filename,
    this.contentType = 'application/octet-stream',
  }) : _stream = stream,
       _bytes = null;

  /// Name of the form field, for example `file`.
  final String field;

  /// File name sent to the server.
  final String filename;

  /// MIME type of the file.
  final String contentType;

  /// Length of the content in bytes.
  final int length;

  final Uint8List? _bytes;
  final Stream<List<int>>? _stream;

  /// Whether the content can be read more than once.
  bool get isRepeatable => _bytes != null;

  /// The file content.
  Stream<List<int>> openRead() =>
      _bytes != null ? Stream.value(_bytes) : _stream!;
}
