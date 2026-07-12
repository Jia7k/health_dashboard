import { api } from "./js/api.js";
import { createBootstrap } from "./js/bootstrap.js";
import { createDashboardLoader } from "./js/dashboard-loader.js";
import { formatDateLabel } from "./js/format.js";
import {
  clampSleepTarget,
  dashboardForDate,
  formatCacheAge,
  isFutureDate,
  markDateRestoreStale,
  resetPhraseForScope,
  shiftISODate
} from "./js/ui-model.js";
import { renderQuests, renderSettings, renderSleep, renderToday, renderTrends } from "./js/views.js";

const VIEWS = ["today", "quests", "sleep", "trends", "settings"];
const browserDate = localISODate(new Date());
const bootstrap = createBootstrap({ api, storage: globalThis.localStorage });

const state = {
  activeView: viewFromHash(),
  activeDate: browserDate,
  serverDate: null,
  dateBoundaryReady: false,
  trendDays: 14,
  dashboard: null,
  source: "unavailable",
  cacheAgeMs: null,
  cachedAt: null,
  staleReason: null,
  loading: true,
  mutating: false,
  mutation: null
};

const elements = {
  root: document.querySelector("#viewRoot"),
  nav: [...document.querySelectorAll("nav [data-nav-view]")],
  topbarDate: document.querySelector("#topbarDate"),
  topbarStatus: document.querySelector("#topbarStatus"),
  globalRefresh: document.querySelector("#globalRefresh"),
  questDialog: document.querySelector("#questDialog"),
  questForm: document.querySelector("#questForm"),
  questDialogTitle: document.querySelector("#questDialogTitle"),
  questId: document.querySelector("#questId"),
  questName: document.querySelector("#questName"),
  questCategory: document.querySelector("#questCategory"),
  questNameError: document.querySelector("#questNameError"),
  questCategoryError: document.querySelector("#questCategoryError"),
  saveQuest: document.querySelector("#saveQuest"),
  confirmDialog: document.querySelector("#confirmDialog"),
  confirmForm: document.querySelector("#confirmForm"),
  confirmTitle: document.querySelector("#confirmDialogTitle"),
  confirmDescription: document.querySelector("#confirmDialogDescription"),
  confirmPhraseLabel: document.querySelector("#confirmPhraseLabel"),
  confirmPhrase: document.querySelector("#confirmPhrase"),
  confirmPhraseError: document.querySelector("#confirmPhraseError"),
  submitReset: document.querySelector("#submitReset"),
  toastRegion: document.querySelector("#toastRegion")
};

let dialogReturnFocus = null;
let resetScope = null;
let toastTimer = null;
let lastStableState = null;

const dashboardLoader = createDashboardLoader({
  loadDashboard: (date) => bootstrap.loadDashboard(date, 60),
  getActiveDate: () => state.activeDate,
  install: installDashboardResult,
  restore: restoreDashboardState,
  unavailable: ({ date }) => {
    if (state.activeDate !== date) return;
    state.dashboard = null;
    state.source = "unavailable";
    state.cacheAgeMs = null;
    state.cachedAt = null;
    state.staleReason = null;
  }
});

elements.nav.forEach((control) => control.addEventListener("click", (event) => {
  event.preventDefault();
  setView(control.dataset.navView);
}));
elements.globalRefresh.addEventListener("click", () => refreshDashboard({ announce: true, focusKey: "global-refresh" }));
elements.globalRefresh.dataset.focusKey = "global-refresh";

bindDialogDismiss(elements.questDialog, ["#closeQuestDialog", "#cancelQuestDialog"]);
bindDialogDismiss(elements.confirmDialog, ["#closeConfirmDialog", "#cancelConfirmDialog"]);
elements.questDialog.addEventListener("close", restoreDialogFocus);
elements.confirmDialog.addEventListener("close", restoreDialogFocus);
elements.questForm.addEventListener("submit", submitQuest);
elements.confirmForm.addEventListener("submit", submitReset);
window.addEventListener("hashchange", () => {
  const next = viewFromHash();
  if (next !== state.activeView) setView(next, { updateHash: false });
});

await initialize();

async function initialize() {
  updateShell();
  try {
    const startup = await bootstrap.start({ activeDate: state.activeDate, days: 60 });
    if (dashboardForDate(startup.dashboard, state.activeDate)) installDashboardResult(startup);
    const discoveredServerDate = startup.dashboard?.sync?.serverDate;
    if (isDateString(discoveredServerDate) && discoveredServerDate !== state.activeDate) {
      state.serverDate = discoveredServerDate;
      state.dateBoundaryReady = false;
      state.activeDate = discoveredServerDate;
      state.dashboard = null;
      await dashboardLoader.request(discoveredServerDate);
    }
    if (startup.migration?.status === "failed") showToast("Legacy browser data could not be migrated. Existing local data was left unchanged.", "error");
  } catch (error) {
    state.source = "unavailable";
    showToast(errorMessage(error, "The dashboard could not start."), "error");
  } finally {
    state.loading = false;
    render();
    globalThis.habitDashboardState = state;
    document.dispatchEvent(new CustomEvent("habit-dashboard-ready", { detail: state }));
  }
}

function render({ focusView = false } = {}) {
  updateShell();
  const context = {
    ...state,
    dashboard: dashboardForDate(state.dashboard, state.activeDate),
    today: state.serverDate
  };
  const actions = {
    onView: setView,
    onRefresh: () => refreshDashboard({ announce: true }),
    onDateShift: moveDate,
    onDateSelect: selectDate,
    onToggleQuest: toggleQuest,
    onAddQuest: (event) => openQuestDialog(null, event?.currentTarget),
    onEditQuest: openQuestDialog,
    onArchiveQuest: archiveQuest,
    onTrendDays: (days) => {
      state.trendDays = days;
      render();
    },
    onSaveTarget: saveSleepTarget,
    onExport: exportData,
    onReset: openResetDialog
  };
  const renderers = {
    today: renderToday,
    quests: renderQuests,
    sleep: renderSleep,
    trends: renderTrends,
    settings: renderSettings
  };
  renderers[state.activeView](elements.root, context, actions);
  elements.root.setAttribute("aria-busy", String(state.loading));
  elements.root.classList.remove("view-enter");
  requestAnimationFrame(() => elements.root.classList.add("view-enter"));
  if (focusView) elements.root.querySelector("[data-view-heading]")?.focus({ preventScroll: true });
}

function updateShell() {
  elements.topbarDate.textContent = formatDateLabel(state.activeDate);
  const status = sourceStatus();
  elements.topbarStatus.textContent = status;
  elements.topbarStatus.dataset.source = state.source;
  elements.globalRefresh.disabled = state.loading || state.mutating;
  elements.nav.forEach((control) => {
    const active = control.dataset.navView === state.activeView;
    control.classList.toggle("is-active", active);
    if (active) control.setAttribute("aria-current", "page");
    else control.removeAttribute("aria-current");
  });
  document.title = `${capitalize(state.activeView)} · The Good Day Guild`;
}

function setView(view, { updateHash = true } = {}) {
  if (!VIEWS.includes(view)) return;
  const changed = state.activeView !== view;
  state.activeView = view;
  if (updateHash && window.location.hash !== `#${view}`) history.pushState(null, "", `#${view}`);
  render({ focusView: changed });
}

async function selectDate(value) {
  if (state.mutating || !state.dateBoundaryReady || !value || isFutureDate(value, state.serverDate)) return;
  const previousState = lastStableState ?? dashboardSnapshot();
  state.activeDate = value;
  state.loading = true;
  render();
  const result = await dashboardLoader.request(value, { previousState, restoreOnFailure: true });
  if (result.status === "restored") {
    restoreDashboardState(markDateRestoreStale(dashboardSnapshot()));
    showToast(`Could not load ${formatDateLabel(value)}. The previous date is restored.`, "error");
  }
  if (state.activeDate === value || result.status === "restored") state.loading = false;
  render();
}

function moveDate(amount) {
  const next = shiftISODate(state.activeDate, amount);
  if (next && !isFutureDate(next, state.serverDate)) selectDate(next);
}

async function refreshDashboard({ announce = false, focusKey } = {}) {
  if (state.loading && !state.dashboard) return;
  const requestedDate = state.activeDate;
  const previousState = lastStableState ?? dashboardSnapshot();
  state.loading = true;
  updateShell();
  const result = await dashboardLoader.request(requestedDate, {
    previousState,
    restoreOnFailure: Boolean(previousState.dashboard)
  });
  if (result.status === "restored") {
    state.source = "stale";
    state.staleReason = "Refresh needed";
    showToast("Refresh failed. The date-matched dashboard is still shown and marked stale.", "error");
  } else if (result.status === "installed" && announce) {
    showToast(result.result.source === "cached"
      ? `Showing cached data from ${formatCacheAge(result.result.cacheAgeMs)}.`
      : "Dashboard refreshed.");
  }
  if (state.activeDate === requestedDate) state.loading = false;
  render();
  restoreFocusKey(focusKey);
}

async function toggleQuest(quest, trigger) {
  if (!state.dateBoundaryReady || isFutureDate(state.activeDate, state.serverDate)) {
    showToast("Quest completion is unavailable after today.", "error");
    return;
  }
  await mutate({
    trigger,
    focusKey: `quest-toggle-${quest.id}`,
    pendingLabel: quest.completed ? "Undoing…" : "Completing…",
    successMessage: quest.completed ? "Quest completion undone." : "Quest completed. Progress updated.",
    operation: () => api.setCompletion(state.activeDate, quest.id, !quest.completed)
  });
}

function openQuestDialog(quest, trigger) {
  dialogReturnFocus = trigger instanceof HTMLElement ? trigger : document.activeElement;
  elements.questForm.reset();
  elements.questNameError.textContent = "";
  elements.questCategoryError.textContent = "";
  elements.questDialogTitle.textContent = quest ? "Edit quest" : "Add quest";
  elements.questId.value = quest?.id ?? "";
  elements.questName.value = quest?.name ?? "";
  elements.questCategory.value = quest?.category ?? "Recovery";
  elements.saveQuest.textContent = quest ? "Save changes" : "Add quest";
  elements.questDialog.showModal();
  requestAnimationFrame(() => elements.questName.focus());
}

async function submitQuest(event) {
  event.preventDefault();
  const name = elements.questName.value.trim();
  const category = elements.questCategory.value.trim();
  elements.questNameError.textContent = name ? "" : "Enter a quest name.";
  elements.questCategoryError.textContent = category ? "" : "Enter a category.";
  if (!name || !category) {
    (name ? elements.questCategory : elements.questName).focus();
    return;
  }
  const id = elements.questId.value;
  const focusKey = id ? `quest-edit-${id}` : "add-quest";
  const result = await mutate({
    trigger: elements.saveQuest,
    focusKey,
    pendingLabel: "Saving…",
    successMessage: id ? "Quest updated." : "Quest added.",
    operation: () => id ? api.updateHabit(id, { name, category }) : api.createHabit({ name, category }),
    closeDialog: elements.questDialog,
    routeToServerDate: !id
  });
  if (result.saved && !id) setView("quests");
}

async function archiveQuest(quest, trigger) {
  await mutate({
    trigger,
    focusKey: "add-quest",
    pendingLabel: "Archiving…",
    successMessage: "Quest archived. Its history is preserved.",
    operation: () => api.updateHabit(quest.id, { active: false })
  });
}

async function saveSleepTarget(value, trigger) {
  const sleepTargetMinutes = clampSleepTarget(value);
  await mutate({
    trigger,
    focusKey: "save-target",
    pendingLabel: "Saving…",
    successMessage: `Sleep target saved at ${sleepTargetMinutes} minutes.`,
    operation: () => api.updateProfile({ sleepTargetMinutes })
  });
}

async function exportData(event) {
  const trigger = event?.currentTarget;
  const original = trigger?.textContent;
  if (trigger) {
    trigger.disabled = true;
    trigger.textContent = "Preparing…";
  }
  try {
    const data = await api.getExport();
    const blob = new Blob([JSON.stringify(data, null, 2)], { type: "application/json" });
    const url = URL.createObjectURL(blob);
    const link = document.createElement("a");
    link.href = url;
    link.download = `good-day-guild-export-${state.serverDate ?? browserDate}.json`;
    document.body.append(link);
    link.click();
    link.remove();
    setTimeout(() => URL.revokeObjectURL(url), 0);
    showToast("JSON export prepared.");
  } catch (error) {
    showToast(errorMessage(error, "Export failed. Try again while the server is reachable."), "error");
  } finally {
    if (trigger) {
      trigger.disabled = false;
      trigger.textContent = original;
      trigger.focus();
    }
  }
}

function openResetDialog(scope, trigger) {
  resetScope = scope;
  const phrase = resetPhraseForScope(scope);
  dialogReturnFocus = trigger instanceof HTMLElement ? trigger : document.activeElement;
  elements.confirmForm.reset();
  elements.confirmPhraseError.textContent = "";
  elements.confirmTitle.textContent = scope === "quests" ? "Reset quests" : "Reset all data";
  elements.confirmDescription.textContent = scope === "quests"
    ? "This removes quests and completion history while preserving every Health import and profile setting."
    : "This removes quests, completions, Health imports, and profile settings from this local app.";
  elements.confirmPhraseLabel.textContent = `Type ${phrase} to continue`;
  elements.submitReset.textContent = scope === "quests" ? "Reset quests" : "Reset all data";
  elements.confirmDialog.showModal();
  requestAnimationFrame(() => elements.confirmPhrase.focus());
}

async function submitReset(event) {
  event.preventDefault();
  const phrase = resetPhraseForScope(resetScope);
  if (elements.confirmPhrase.value !== phrase) {
    elements.confirmPhraseError.textContent = `Enter the exact phrase: ${phrase}`;
    elements.confirmPhrase.focus();
    return;
  }
  await mutate({
    trigger: elements.submitReset,
    focusKey: `reset-${resetScope}`,
    pendingLabel: "Resetting…",
    successMessage: resetScope === "quests" ? "Quests and completions reset." : "All local app data reset.",
    operation: () => api.reset({ scope: resetScope, confirmation: phrase }),
    closeDialog: elements.confirmDialog,
    destructive: true
  });
}

async function mutate({
  trigger,
  focusKey,
  pendingLabel,
  successMessage,
  operation,
  closeDialog,
  destructive = false,
  routeToServerDate = false
}) {
  if (state.mutating) return { saved: false, refreshed: false };
  const previousState = lastStableState ?? dashboardSnapshot();
  const originalLabel = trigger?.textContent;
  state.mutating = true;
  state.mutation = focusKey;
  if (trigger) {
    trigger.disabled = true;
    trigger.textContent = pendingLabel;
  }
  updateShell();
  let saved = false;
  try {
    await operation();
    saved = true;
    if (closeDialog?.open) closeDialog.close();
  } catch (error) {
    restoreDashboardState(previousState);
    showToast(errorMessage(error, "The change was not saved. The previous dashboard is still shown."), "error");
    state.mutating = false;
    state.mutation = null;
    if (trigger?.isConnected) {
      trigger.disabled = false;
      trigger.textContent = originalLabel;
    }
    render();
    restoreFocusKey(focusKey);
    return { saved: false, refreshed: false };
  }

  const refreshDate = routeToServerDate && state.serverDate ? state.serverDate : state.activeDate;
  if (routeToServerDate && state.serverDate) state.activeDate = state.serverDate;
  if (destructive) {
    state.dashboard = null;
    state.source = "stale";
    state.staleReason = "Refresh needed after reset";
  }
  const refreshResult = await dashboardLoader.request(refreshDate, {
    previousState: destructive || routeToServerDate ? null : previousState,
    restoreOnFailure: !destructive && !routeToServerDate
  });
  const refreshed = refreshResult.status === "installed" && refreshResult.result?.source === "live";
  if (!refreshed) {
    if (destructive) state.dashboard = null;
    state.source = "stale";
    state.staleReason = "Saved change not yet reflected";
    if (dashboardForDate(state.dashboard, state.activeDate)) lastStableState = dashboardSnapshot();
    showToast("The change was saved, but the dashboard could not refresh. Refresh again to see the latest state.", "warning");
  } else {
    showToast(successMessage);
  }
  state.mutating = false;
  state.mutation = null;
  if (trigger?.isConnected) {
    trigger.disabled = false;
    trigger.textContent = originalLabel;
  }
  render();
  restoreFocusKey(focusKey);
  return { saved, refreshed };
}

function installDashboardResult(result) {
  const dashboard = dashboardForDate(result?.dashboard, state.activeDate);
  if (!dashboard) return;
  state.dashboard = dashboard;
  state.source = result.source;
  state.cacheAgeMs = result.cacheAgeMs ?? null;
  state.cachedAt = result.cachedAt ?? null;
  state.staleReason = null;
  if (isDateString(dashboard.sync?.serverDate)) {
    state.serverDate = dashboard.sync.serverDate;
    state.dateBoundaryReady = true;
  }
  lastStableState = dashboardSnapshot();
}

function dashboardSnapshot() {
  return {
    activeDate: state.activeDate,
    dashboard: state.dashboard,
    source: state.source,
    cacheAgeMs: state.cacheAgeMs,
    cachedAt: state.cachedAt,
    staleReason: state.staleReason
  };
}

function restoreDashboardState(snapshot) {
  Object.assign(state, snapshot);
  if (dashboardForDate(snapshot.dashboard, snapshot.activeDate)) lastStableState = { ...snapshot };
}

function sourceStatus() {
  if (state.loading) return "Refreshing";
  if (!state.dateBoundaryReady) return "Checking server date";
  if (state.source === "live") return "Live";
  if (state.source === "cached") return `Cached · offline · ${formatCacheAge(state.cacheAgeMs)}`;
  if (state.source === "stale") return `Stale · ${state.staleReason ?? "refresh needed"}`;
  return "Unavailable";
}

function bindDialogDismiss(dialog, selectors) {
  selectors.forEach((selector) => document.querySelector(selector)?.addEventListener("click", () => dialog.close()));
  dialog.addEventListener("click", (event) => {
    if (event.target === dialog) dialog.close();
  });
}

function restoreDialogFocus() {
  if (dialogReturnFocus?.isConnected) dialogReturnFocus.focus();
  dialogReturnFocus = null;
}

function restoreFocusKey(key) {
  if (!key) return;
  requestAnimationFrame(() => {
    const target = document.querySelector(`[data-focus-key="${CSS.escape(key)}"]`);
    (target ?? elements.root.querySelector("[data-view-heading]"))?.focus({ preventScroll: true });
  });
}

function showToast(message, tone = "success") {
  clearTimeout(toastTimer);
  elements.toastRegion.replaceChildren();
  const toast = document.createElement("div");
  toast.className = "toast";
  toast.dataset.tone = tone;
  toast.textContent = message;
  elements.toastRegion.append(toast);
  toastTimer = setTimeout(() => toast.remove(), 4500);
}

function viewFromHash() {
  const value = window.location.hash.slice(1).toLowerCase();
  return VIEWS.includes(value) ? value : "today";
}

function localISODate(date) {
  const local = new Date(date.getTime() - date.getTimezoneOffset() * 60000);
  return local.toISOString().slice(0, 10);
}

function capitalize(value) {
  return value.charAt(0).toUpperCase() + value.slice(1);
}

function errorMessage(error, fallback) {
  return typeof error?.message === "string" && error.message.trim() ? error.message : fallback;
}

function isDateString(value) {
  return typeof value === "string" && /^\d{4}-\d{2}-\d{2}$/.test(value);
}
