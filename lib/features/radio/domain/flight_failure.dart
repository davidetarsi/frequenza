/// Why the last attempt of a flight failed.
enum FlightFailure {
  /// No catalog server answered in time: no internet, or a network that
  /// blocks it.
  network,

  /// The catalog answered with an error.
  catalog,

  /// The catalog had no station to offer.
  noStation,

  /// The station did not play. A chosen station skips the catalog, so
  /// without internet it fails here too.
  stream,
}
