import 'dart:async';
import 'dart:convert';

/// One event of a `text/event-stream` (server-sent events).
final class ServerSentEvent {
  /// Creates an event.
  const new({this.data = '', this.event = defaultType, this.id, this.retry});

  /// Event type a stream uses when it names none.
  static const defaultType = 'message';

  /// The `data` lines, joined with `\n`.
  final String data;

  /// The `event` field, [defaultType] if the server named none.
  final String event;

  /// The last event id seen on the stream when this event was dispatched,
  /// `null` if the server never sent one.
  final String? id;

  /// Reconnection time the server asked for with this event, if any.
  final Duration? retry;

  /// [data] decoded as JSON.
  ///
  /// Throws a [FormatException] if [data] is not JSON.
  Object? get json => jsonDecode(data);

  /// The event in the wire format, ending with an empty line.
  String encode() {
    final buffer = StringBuffer();
    if (event != defaultType) buffer.writeln('event: $event');
    if (id case final id?) buffer.writeln('id: $id');
    if (retry case final retry?) {
      buffer.writeln('retry: ${retry.inMilliseconds}');
    }
    for (final line in const LineSplitter().convert(data)) {
      buffer.writeln('data: $line');
    }
    if (data.isEmpty) buffer.writeln('data:');
    buffer.writeln();
    return buffer.toString();
  }

  @override
  String toString() => 'ServerSentEvent($event, id: $id)';
}

/// Parses a byte stream in the `text/event-stream` format into events,
/// following the WHATWG HTML event stream rules: UTF-8 with an optional
/// byte order mark, `\r\n`, `\r` or `\n` line ends, comments (`:`), the
/// fields `data`, `event`, `id` and `retry`, and an empty line that
/// dispatches the event. A block without `data` dispatches nothing.
///
/// [lastEventId] is the id the stream starts with, for example the one sent
/// in `Last-Event-ID` when reconnecting. [onActivity] is called for every
/// line, comments included, so a caller can watch for a silent connection.
/// [onRetry] is called as soon as a `retry` field arrives, even in a block
/// that dispatches no event.
Stream<ServerSentEvent> parseServerSentEvents(
  Stream<List<int>> bytes, {
  String? lastEventId,
  void Function()? onActivity,
  void Function(Duration retry)? onRetry,
}) async* {
  var id = lastEventId;
  String? type;
  Duration? retry;
  final data = StringBuffer();
  var hasData = false;
  var first = true;

  final lines = bytes
      .transform(const Utf8Decoder(allowMalformed: true))
      .transform(const LineSplitter());
  await for (var line in lines) {
    onActivity?.call();
    if (first) {
      first = false;
      if (line.startsWith('\uFEFF')) line = line.substring(1);
    }
    if (line.isEmpty) {
      if (hasData) {
        yield ServerSentEvent(
          data: data.toString(),
          event: type == null || type.isEmpty
              ? ServerSentEvent.defaultType
              : type,
          id: id,
          retry: retry,
        );
      }
      data.clear();
      hasData = false;
      type = null;
      retry = null;
      continue;
    }
    if (line.startsWith(':')) continue;
    final colon = line.indexOf(':');
    final field = colon < 0 ? line : line.substring(0, colon);
    var value = colon < 0 ? '' : line.substring(colon + 1);
    if (value.startsWith(' ')) value = value.substring(1);
    switch (field) {
      case 'data':
        if (hasData) data.write('\n');
        data.write(value);
        hasData = true;
      case 'event':
        type = value;
      case 'id':
        if (!value.contains('\u0000')) id = value.isEmpty ? null : value;
      case 'retry':
        if (RegExp(r'^\d+$').hasMatch(value)) {
          retry = Duration(milliseconds: int.parse(value));
          onRetry?.call(retry);
        }
    }
  }
  // An unterminated block at the end of the stream is dropped (WHATWG).
}
