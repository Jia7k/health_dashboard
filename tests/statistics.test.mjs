import test from "node:test";
import assert from "node:assert/strict";
import {
  bootstrapSpearman,
  median,
  medianAbsoluteDeviation,
  robustZScore,
  spearmanCorrelation
} from "../lib/statistics.mjs";

test("median and MAD are deterministic", () => {
  assert.equal(median([4, 1, 3, 2]), 2.5);
  assert.equal(medianAbsoluteDeviation([1, 1, 2, 2, 4]), 1);
});

test("median midpoint stays finite at numeric extremes", () => {
  assert.equal(median([Number.MAX_VALUE, Number.MAX_VALUE]), Number.MAX_VALUE);
  assert.equal(median([-Number.MAX_VALUE, -Number.MAX_VALUE]), -Number.MAX_VALUE);
  assert.equal(median([-Number.MAX_VALUE, Number.MAX_VALUE]), 0);
  assert.equal(medianAbsoluteDeviation([Number.MAX_VALUE, Number.MAX_VALUE]), 0);
});

test("robust z score uses scaled MAD", () => {
  const result = robustZScore(3, [1, 1, 2, 2, 4]);
  assert.ok(Math.abs(result - 0.67449) < 0.0001);
  assert.equal(robustZScore(2, [2, 2, 2]), null);
});

test("Spearman detects inverse ranking", () => {
  assert.equal(spearmanCorrelation([1, 2, 3, 4], [4, 3, 2, 1]), -1);
});

test("Spearman uses average ranks for ties", () => {
  assert.equal(
    spearmanCorrelation([1, 2, 2, 3], [1, 2, 3, 4]),
    0.9486832980505138
  );
});

test("Spearman returns null for zero variance", () => {
  assert.equal(spearmanCorrelation([2, 2, 2], [1, 2, 3]), null);
  assert.equal(spearmanCorrelation([1, 2, 3], [4, 4, 4]), null);
});

test("bootstrap returns null with fewer than three valid pairs", () => {
  assert.equal(
    bootstrapSpearman([[1, 2], [2, 4], [3, Number.NaN], ["invalid", 8]], { iterations: 100, seed: 42 }),
    null
  );
});

test("bootstrap returns null for zero-variance pairs", () => {
  assert.equal(
    bootstrapSpearman([[1, 1], [1, 2], [1, 3]], { iterations: 100, seed: 42 }),
    null
  );
});

test("statistical primitives do not mutate caller inputs", () => {
  const values = [4, 1, 3, 2];
  const valuesBefore = [...values];
  median(values);
  assert.deepEqual(values, valuesBefore);

  const madValues = [1, 1, 2, 2, 4];
  const madValuesBefore = [...madValues];
  medianAbsoluteDeviation(madValues);
  assert.deepEqual(madValues, madValuesBefore);

  const robustValues = [1, 1, 2, 2, 4];
  const robustValuesBefore = [...robustValues];
  robustZScore(3, robustValues);
  assert.deepEqual(robustValues, robustValuesBefore);

  const xs = [1, 2, 3, 4];
  const ys = [4, 1, 3, 2];
  const xsBefore = [...xs];
  const ysBefore = [...ys];
  spearmanCorrelation(xs, ys);
  assert.deepEqual(xs, xsBefore);
  assert.deepEqual(ys, ysBefore);

  const pairs = [[1, 5], [2, 1], [3, 4], [4, 2], [5, 3], [6, 6], [7, 0]];
  const pairsBefore = pairs.map((pair) => [...pair]);
  bootstrapSpearman(pairs, { iterations: 50, seed: 17 });
  assert.deepEqual(pairs, pairsBefore);
});

test("bootstrap uses seeded sampling and floor percentile indices", () => {
  const pairs = [[1, 5], [2, 1], [3, 4], [4, 2], [5, 3], [6, 6], [7, 0]];
  const first = bootstrapSpearman(pairs, { iterations: 200, seed: 17 });
  const second = bootstrapSpearman(pairs, { iterations: 200, seed: 17 });
  const expected = { low: -1, high: 0.8846153846153846 };

  assert.deepEqual(first, expected);
  assert.deepEqual(second, expected);
});
