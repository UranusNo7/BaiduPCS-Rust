/// Scenarios that the in-memory repositories can replay without a Core.
enum DemoScenario {
  /// A small, realistic data set.
  normal,

  /// Valid but empty responses: every list shows its empty state.
  empty,

  /// Every data request fails with a retryable [CoreException], so loading
  /// skeleton → error state → retry flows can be exercised.
  error,
}
