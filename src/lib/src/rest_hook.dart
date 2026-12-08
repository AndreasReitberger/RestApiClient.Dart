import 'package:ar_rest_api_client/src/rest_request.dart';
import 'package:ar_rest_api_client/src/rest_response.dart';

/// Observes requests and responses, for example for logging or metrics.
///
/// Hooks must not log header values or query parameters that may contain
/// secrets (API keys, tokens).
abstract class RestHook {
  /// Const constructor for subclasses.
  const new();

  /// Called right before [request] is sent.
  void onRequest(RestRequest request) {}

  /// Called when [response] was received, with the time since sending.
  void onResponse(RestResponse response, Duration elapsed) {}

  /// Called when sending [request] failed with [error] (no response).
  void onError(RestRequest request, Object error, StackTrace stackTrace) {}
}
