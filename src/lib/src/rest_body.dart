import 'dart:convert';
import 'dart:typed_data';

/// Body of a request.
sealed class RestBody {
  const new();

  /// Encodes [value] as JSON (`application/json; charset=utf-8`).
  const factory json(Object? value) = JsonBody;

  /// Sends [text] as UTF-8 text with the given [contentType].
  const factory text(String text, {String contentType}) = TextBody;

  /// Sends raw [bytes] with the given [contentType].
  const factory bytes(Uint8List bytes, {String contentType}) = BytesBody;

  /// Sends [fields] URL encoded (`application/x-www-form-urlencoded`).
  const factory form(Map<String, String> fields) = FormBody;

  /// The value of the `content-type` header.
  String get contentType;

  /// The encoded body.
  Uint8List encode();
}

/// A JSON body, see [RestBody.json].
final class JsonBody extends RestBody {
  /// Creates a JSON body.
  const new(this.value);

  /// The value that is encoded with `jsonEncode`.
  final Object? value;

  @override
  String get contentType => 'application/json; charset=utf-8';

  @override
  Uint8List encode() => utf8.encode(jsonEncode(value));
}

/// A text body, see [RestBody.text].
final class TextBody extends RestBody {
  /// Creates a text body.
  const new(this.text, {this.contentType = 'text/plain; charset=utf-8'});

  /// The text that is sent UTF-8 encoded.
  final String text;

  @override
  final String contentType;

  @override
  Uint8List encode() => utf8.encode(text);
}

/// A binary body, see [RestBody.bytes].
final class BytesBody extends RestBody {
  /// Creates a binary body.
  const new(this.bytes, {this.contentType = 'application/octet-stream'});

  /// The bytes that are sent unchanged.
  final Uint8List bytes;

  @override
  final String contentType;

  @override
  Uint8List encode() => bytes;
}

/// A URL encoded form body, see [RestBody.form].
final class FormBody extends RestBody {
  /// Creates a form body.
  const new(this.fields);

  /// The form fields.
  final Map<String, String> fields;

  @override
  String get contentType => 'application/x-www-form-urlencoded; charset=utf-8';

  @override
  Uint8List encode() => utf8.encode(
    fields.entries
        .map(
          (e) =>
              '${Uri.encodeQueryComponent(e.key)}='
              '${Uri.encodeQueryComponent(e.value)}',
        )
        .join('&'),
  );
}
