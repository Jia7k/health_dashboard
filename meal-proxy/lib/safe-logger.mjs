export function logMealRequest(logger, values) {
  if (typeof logger?.info !== "function") return;

  const record = {
    requestId: values.requestId,
    status: values.status,
    latencyMs: values.latencyMs,
    responseBytes: values.responseBytes,
    modelIdentifier: values.modelIdentifier
  };
  try {
    logger.info(record);
  } catch {
    // Logging must never alter the response path.
  }
}
