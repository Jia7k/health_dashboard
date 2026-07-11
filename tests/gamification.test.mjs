import test from "node:test";
import assert from "node:assert/strict";
import {
  calculateProgress,
  convertLegacyBrowserState,
  normalizeHabit,
  normalizeHabitEntry,
  progressFromXP,
  streakForHabit
} from "../lib/gamification.mjs";

test("normalizeHabit returns the persisted quest shape without mutating its input", () => {
  const input = {
    id: "morning-walk",
    name: "Morning walk",
    category: "Movement",
    active: true,
    createdAt: "2026-07-11T00:00:00.000Z",
    archivedAt: null
  };
  const before = structuredClone(input);

  assert.deepEqual(normalizeHabit(input), input);
  assert.deepEqual(input, before);
});

test("normalizeHabitEntry deduplicates completion and active IDs in first-seen order without mutation", () => {
  const input = {
    date: "2024-02-29",
    completedHabitIds: ["morning-walk", "hydrate", "morning-walk"],
    activeHabitIds: ["morning-walk", "morning-walk", "hydrate"]
  };
  const before = structuredClone(input);

  assert.deepEqual(normalizeHabitEntry(input), {
    date: "2024-02-29",
    completedHabitIds: ["morning-walk", "hydrate"],
    activeHabitIds: ["morning-walk", "hydrate"]
  });
  assert.deepEqual(input, before);
});

test("habit and entry normalizers reject semantic dates and timestamps", () => {
  assert.throws(() => normalizeHabit({
    id: "morning-walk",
    name: "Morning walk",
    category: "Movement",
    active: true,
    createdAt: "2024-02-30T00:00:00.000Z",
    archivedAt: null
  }), (error) => error.statusCode === 400 && /timestamp/i.test(error.message));

  assert.throws(() => normalizeHabitEntry({
    date: "2024-02-30",
    completedHabitIds: [],
    activeHabitIds: []
  }), (error) => error.statusCode === 400 && /YYYY-MM-DD/.test(error.message));
});

test("habit and entry normalizers reject non-plain and oversized input cleanly", () => {
  const inheritedHabit = Object.assign(Object.create({ inherited: true }), {
    id: "morning-walk",
    name: "Morning walk",
    category: "Movement",
    active: true,
    createdAt: "2026-07-11T00:00:00.000Z",
    archivedAt: null
  });

  assert.throws(() => normalizeHabit(inheritedHabit), (error) => error.statusCode === 400);
  assert.throws(() => normalizeHabitEntry({
    date: "2026-07-11",
    completedHabitIds: Array.from({ length: 1_001 }, (_, index) => `quest-${index}`),
    activeHabitIds: []
  }), (error) => error.statusCode === 400 && /1,000/.test(error.message));
});

test("calculateProgress awards 25 XP for one unique known completion despite Health-like entry metadata", () => {
  const progress = calculateProgress([
    habit("morning-walk"),
    habit("hydrate")
  ], [{
    date: "2026-07-11",
    completedHabitIds: ["morning-walk", "morning-walk", "unknown"],
    activeHabitIds: ["morning-walk", "hydrate", "morning-walk"],
    sleepMinutes: 480,
    steps: 12000,
    exerciseMinutes: 60
  }], "2026-07-11");

  assert.deepEqual(progress, {
    totalXP: 25,
    level: 1,
    xpIntoLevel: 25,
    xpToNextLevel: 1475,
    rank: "Newcomer"
  });
});

test("calculateProgress awards the nonempty full-board bonus only when every snapshotted ID is known and complete", () => {
  const habits = [habit("morning-walk"), habit("hydrate")];

  assert.equal(calculateProgress(habits, [{
    date: "2026-07-11",
    completedHabitIds: ["morning-walk", "hydrate"],
    activeHabitIds: ["morning-walk", "hydrate"]
  }], "2026-07-11").totalXP, 75);

  assert.equal(calculateProgress(habits, [{
    date: "2026-07-11",
    completedHabitIds: ["morning-walk", "hydrate", "unknown"],
    activeHabitIds: ["morning-walk", "hydrate", "unknown"]
  }], "2026-07-11").totalXP, 50);

  assert.equal(calculateProgress(habits, [{
    date: "2026-07-11",
    completedHabitIds: [],
    activeHabitIds: []
  }], "2026-07-11").totalXP, 0);
});

test("calculateProgress keeps historical snapshots stable, ignores future dates, uses one entry per date, and removes XP after undo", () => {
  const habits = [habit("morning-walk", {
    name: "Renamed walk",
    active: false,
    archivedAt: "2026-07-12T00:00:00.000Z"
  })];
  const entries = [{
    date: "2026-07-10",
    completedHabitIds: ["morning-walk"],
    activeHabitIds: ["morning-walk"]
  }, {
    date: "2026-07-10",
    completedHabitIds: ["morning-walk"],
    activeHabitIds: ["morning-walk"]
  }, {
    date: "2026-07-12",
    completedHabitIds: ["morning-walk"],
    activeHabitIds: ["morning-walk"]
  }];

  assert.equal(calculateProgress(habits, entries, "2026-07-11").totalXP, 50);
  assert.equal(calculateProgress(habits, [], "2026-07-11").totalXP, 0);
});

test("progressFromXP honors exact level and rank boundaries", () => {
  assert.deepEqual(progressFromXP(0), {
    totalXP: 0,
    level: 1,
    xpIntoLevel: 0,
    xpToNextLevel: 1500,
    rank: "Newcomer"
  });
  assert.deepEqual(progressFromXP(1499), {
    totalXP: 1499,
    level: 1,
    xpIntoLevel: 1499,
    xpToNextLevel: 1,
    rank: "Newcomer"
  });
  assert.deepEqual(progressFromXP(1500), {
    totalXP: 1500,
    level: 2,
    xpIntoLevel: 0,
    xpToNextLevel: 1500,
    rank: "Newcomer"
  });
  assert.deepEqual(pickLevelAndRank(progressFromXP(5999)), { level: 4, rank: "Newcomer" });
  assert.deepEqual(pickLevelAndRank(progressFromXP(6000)), { level: 5, rank: "Steady Pathfinder" });
  assert.deepEqual(pickLevelAndRank(progressFromXP(13499)), { level: 9, rank: "Steady Pathfinder" });
  assert.deepEqual(pickLevelAndRank(progressFromXP(13500)), { level: 10, rank: "Guild Keeper" });
  assert.deepEqual(pickLevelAndRank(progressFromXP(20999)), { level: 14, rank: "Guild Keeper" });
  assert.deepEqual(pickLevelAndRank(progressFromXP(21000)), { level: 15, rank: "Master of Rhythm" });
});

test("streakForHabit uses distinct valid dates through the active date across leap and month boundaries", () => {
  const entries = [{
    date: "2024-02-28",
    completedHabitIds: ["morning-walk"],
    activeHabitIds: ["morning-walk"]
  }, {
    date: "2024-02-29",
    completedHabitIds: ["morning-walk"],
    activeHabitIds: ["morning-walk"]
  }, {
    date: "2024-03-01",
    completedHabitIds: ["morning-walk"],
    activeHabitIds: ["morning-walk"]
  }, {
    date: "2024-03-01",
    completedHabitIds: ["morning-walk"],
    activeHabitIds: ["morning-walk"]
  }, {
    date: "2024-03-02",
    completedHabitIds: ["morning-walk"],
    activeHabitIds: []
  }, {
    date: "2024-03-03",
    completedHabitIds: ["morning-walk"],
    activeHabitIds: ["morning-walk"]
  }, {
    date: "2024-03-04",
    completedHabitIds: ["morning-walk"],
    activeHabitIds: ["morning-walk"]
  }];

  assert.deepEqual(streakForHabit(entries, "morning-walk", "2024-03-03"), { current: 1, best: 3 });
  assert.deepEqual(streakForHabit(entries, "morning-walk", "2024-03-02"), { current: 0, best: 3 });
});

test("convertLegacyBrowserState preserves valid browser data with stable active snapshots", () => {
  const legacy = {
    habits: [
      { id: "morning-walk", name: "Morning walk", category: "Movement" },
      { id: "morning-walk", name: "Duplicate", category: "Focus" },
      { id: "hydrate", name: "Hydrate", category: "Nutrition" },
      { id: "", name: "Invalid", category: "Focus" }
    ],
    entries: {
      "2024-02-29": { "morning-walk": true, hydrate: 0, unknown: true },
      "2024-02-30": { "morning-walk": true },
      "2024-03-01": { hydrate: "yes" }
    }
  };
  const before = structuredClone(legacy);

  assert.deepEqual(convertLegacyBrowserState(legacy), {
    habits: [
      habit("morning-walk", {
        name: "Morning walk",
        category: "Movement",
        createdAt: "1970-01-01T00:00:00.000Z"
      }),
      habit("hydrate", {
        name: "Hydrate",
        category: "Nutrition",
        createdAt: "1970-01-01T00:00:00.000Z"
      })
    ],
    entries: [
      {
        date: "2024-02-29",
        completedHabitIds: ["morning-walk"],
        activeHabitIds: ["morning-walk", "hydrate"]
      },
      {
        date: "2024-03-01",
        completedHabitIds: ["hydrate"],
        activeHabitIds: ["morning-walk", "hydrate"]
      }
    ]
  });
  assert.deepEqual(legacy, before);
});

test("convertLegacyBrowserState preserves legacy metadata and defaults only absent metadata", () => {
  const legacy = {
    habits: [
      { id: "simple", name: "Simple", category: "Focus" },
      {
        id: "archived",
        name: "Archived",
        category: "Focus",
        createdAt: "2025-01-02T03:04:05.000Z",
        active: true,
        archivedAt: "2026-01-02T03:04:05.000Z"
      },
      {
        id: "inactive",
        name: "Inactive",
        category: "Focus",
        createdAt: "2025-02-03T04:05:06.000Z",
        active: false,
        archivedAt: null
      }
    ],
    entries: {}
  };
  const before = structuredClone(legacy);

  assert.deepEqual(convertLegacyBrowserState(legacy).habits, [
    habit("simple", {
      name: "Simple",
      category: "Focus",
      createdAt: "1970-01-01T00:00:00.000Z"
    }),
    habit("archived", {
      name: "Archived",
      category: "Focus",
      createdAt: "2025-01-02T03:04:05.000Z",
      active: false,
      archivedAt: "2026-01-02T03:04:05.000Z"
    }),
    habit("inactive", {
      name: "Inactive",
      category: "Focus",
      createdAt: "2025-02-03T04:05:06.000Z",
      active: false
    })
  ]);
  assert.deepEqual(legacy, before);
});

test("convertLegacyBrowserState snapshots and completes only unarchived active legacy habits", () => {
  const legacy = {
    habits: [
      { id: "simple", name: "Simple", category: "Focus" },
      {
        id: "archived",
        name: "Archived",
        category: "Focus",
        active: true,
        archivedAt: "2026-01-02T03:04:05.000Z"
      },
      { id: "inactive", name: "Inactive", category: "Focus", active: false }
    ],
    entries: {
      "2026-01-03": { simple: true, archived: true, inactive: true }
    }
  };
  const before = structuredClone(legacy);
  const converted = convertLegacyBrowserState(legacy);

  assert.deepEqual(converted.entries, [{
    date: "2026-01-03",
    completedHabitIds: ["simple"],
    activeHabitIds: ["simple"]
  }]);
  assert.equal(calculateProgress(converted.habits, converted.entries, "2026-01-03").totalXP, 50);
  assert.deepEqual(legacy, before);
});

function habit(id, overrides = {}) {
  return {
    id,
    name: id,
    category: "Test",
    active: true,
    createdAt: "2026-07-11T00:00:00.000Z",
    archivedAt: null,
    ...overrides
  };
}

function pickLevelAndRank(progress) {
  return { level: progress.level, rank: progress.rank };
}
