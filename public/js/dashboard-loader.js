import { createDashboardRequestGate } from "./ui-model.js";

export function createDashboardLoader({
  loadDashboard,
  getActiveDate,
  install,
  restore,
  unavailable
}) {
  const gate = createDashboardRequestGate();

  async function request(date, { previousState = null, restoreOnFailure = false } = {}) {
    const token = gate.begin(date);
    let result;
    try {
      result = await loadDashboard(date);
    } catch (error) {
      result = { dashboard: null, source: "unavailable", status: "error", error };
    }

    if (!gate.isCurrent(token, getActiveDate())) return { status: "stale" };
    if (gate.accepts(token, getActiveDate(), result?.dashboard)) {
      install(result);
      return { status: "installed", result };
    }
    if (restoreOnFailure && previousState) {
      restore(previousState);
      return { status: "restored", error: result?.error };
    }
    unavailable({ date, error: result?.error });
    return { status: "unavailable", error: result?.error };
  }

  return { request };
}
