import 'flight_failure.dart';
import 'radio_station.dart';

/// The catalog could not be read: [FlightFailure.network] when no server
/// answered, [FlightFailure.catalog] when one answered badly.
class CatalogException implements Exception {
  const CatalogException(this.reason, this.cause);

  final FlightFailure reason;
  final Object cause;

  @override
  String toString() => 'CatalogException(${reason.name}): $cause';
}

/// The caller gave up on a search before it ended.
class SearchCancelled implements Exception {
  const SearchCancelled();

  @override
  String toString() => 'SearchCancelled';
}

abstract interface class RadioRepository {
  /// Fetches candidates for a given country code (or random if null).
  /// Only HTTPS streams are returned.
  Future<List<RadioStation>> getCandidates({
    String? countryCode,
    int limit = 20,
  });

  /// A random station, among the chosen [countries] when given (one country
  /// is a group of one), preferring stations not in [avoid] (station ids).
  /// Once [cancel] completes the caller no longer wants the answer: the
  /// search stops asking and ends with [SearchCancelled].
  Future<RadioStation?> getRandomStation({
    Set<String>? countries,
    Set<String> avoid = const {},
    Future<void>? cancel,
  });
}
