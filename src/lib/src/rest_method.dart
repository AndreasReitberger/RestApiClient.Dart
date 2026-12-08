/// HTTP methods supported by `RestApiClient`.
enum RestMethod {
  /// `GET`
  get('GET'),

  /// `POST`
  post('POST'),

  /// `PUT`
  put('PUT'),

  /// `PATCH`
  patch('PATCH'),

  /// `DELETE`
  delete('DELETE'),

  /// `HEAD`
  head('HEAD');

  new(this.verb);

  /// The method name as sent on the wire, for example `GET`.
  final String verb;

  /// Whether repeating the request has the same effect as sending it once.
  bool get isIdempotent => this != post && this != patch;
}
