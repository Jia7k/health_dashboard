import test from "node:test";
import assert from "node:assert/strict";
import {
  escapeText,
  formatDateLabel,
  formatDuration,
  formatNumber,
  formatTimestampClock
} from "../public/js/format.js";

test("formatDuration keeps a valid zero while rejecting missing, negative, and non-finite values", () => {
  assert.equal(formatDuration(0), "0h 00m");
  assert.equal(formatDuration(407), "6h 47m");
  assert.equal(formatDuration(90.5), "1h 31m");
  assert.equal(formatDuration(-1), "No data");
  assert.equal(formatDuration(null), "No data");
  assert.equal(formatDuration(Number.NaN), "No data");
  assert.equal(formatDuration(Number.POSITIVE_INFINITY), "No data");
  assert.equal(formatDuration(100000), "1666h 40m");
});

test("formatNumber never invents a zero for invalid values", () => {
  assert.equal(formatNumber(0), "0");
  assert.equal(formatNumber(-42.5), "-42.5");
  assert.equal(formatNumber(6115), "6,115");
  assert.equal(formatNumber(null), "No data");
  assert.equal(formatNumber(Number.NaN), "No data");
});

test("formatDateLabel validates calendar dates without timezone shifts", () => {
  assert.equal(formatDateLabel("2026-07-11"), "Jul 11, 2026");
  assert.equal(formatDateLabel("2024-02-29"), "Feb 29, 2024");
  assert.equal(formatDateLabel("2026-02-30"), "No data");
  assert.equal(formatDateLabel("not-a-date"), "No data");
  assert.equal(formatDateLabel(null), "No data");
});

test("formatTimestampClock preserves the clock fields embedded in offset timestamps", () => {
  assert.equal(formatTimestampClock("2026-07-10T23:15:00+09:00"), "11:15 PM");
  assert.equal(formatTimestampClock("2026-07-11T07:05:00-04:00"), "7:05 AM");
  assert.equal(formatTimestampClock("2026-07-11T00:00:00Z"), "12:00 AM");
  assert.equal(formatTimestampClock("bad"), "No data");
});

test("escapeText encodes every HTML-significant character", () => {
  assert.equal(
    escapeText("<img src=\"x\" onerror='alert(1)'>&"),
    "&lt;img src=&quot;x&quot; onerror=&#039;alert(1)&#039;&gt;&amp;"
  );
});
