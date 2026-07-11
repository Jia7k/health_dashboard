const consistencyFactor = 0.6744897501960817;

export function median(values) {
  const numbers = finiteValues(values);
  if (numbers.length === 0) throw new TypeError("median requires at least one finite value");

  const sorted = [...numbers].sort((a, b) => a - b);
  const middle = Math.floor(sorted.length / 2);
  return sorted.length % 2 === 0
    ? finiteMidpoint(sorted[middle - 1], sorted[middle])
    : sorted[middle];
}

export function medianAbsoluteDeviation(values) {
  const numbers = finiteValues(values);
  if (numbers.length === 0) throw new TypeError("medianAbsoluteDeviation requires finite values");

  const center = median(numbers);
  return median(numbers.map((value) => Math.abs(value - center)));
}

export function robustZScore(value, values) {
  if (!Number.isFinite(value)) return null;

  const numbers = finiteValues(values);
  if (numbers.length === 0) return null;

  const deviation = medianAbsoluteDeviation(numbers);
  if (deviation === 0) return null;
  return consistencyFactor * (value - median(numbers)) / deviation;
}

export function spearmanCorrelation(xs, ys) {
  if (!Array.isArray(xs) || !Array.isArray(ys) || xs.length !== ys.length || xs.length < 2) return null;
  if (!xs.every(Number.isFinite) || !ys.every(Number.isFinite)) return null;

  const xRanks = averageRanks(xs);
  const yRanks = averageRanks(ys);
  return pearsonCorrelation(xRanks, yRanks);
}

export function bootstrapSpearman(pairs, { iterations = 1000, seed = 1 } = {}) {
  const validPairs = Array.isArray(pairs)
    ? pairs.filter((pair) => Array.isArray(pair) && Number.isFinite(pair[0]) && Number.isFinite(pair[1]))
    : [];

  if (validPairs.length < 3) return null;
  if (spearmanCorrelation(...transposePairs(validPairs)) === null) return null;

  const count = Math.floor(iterations);
  if (!Number.isFinite(count) || count < 1) return null;

  const random = mulberry32(seed);
  const correlations = [];
  for (let iteration = 0; iteration < count; iteration += 1) {
    const sample = Array.from(
      { length: validPairs.length },
      () => validPairs[Math.floor(random() * validPairs.length)]
    );
    const correlation = spearmanCorrelation(...transposePairs(sample));
    if (correlation !== null) correlations.push(correlation);
  }

  if (correlations.length === 0) return null;
  correlations.sort((a, b) => a - b);
  const lowIndex = Math.floor((correlations.length - 1) * 0.025);
  const highIndex = Math.floor((correlations.length - 1) * 0.975);
  return { low: correlations[lowIndex], high: correlations[highIndex] };
}

function finiteValues(values) {
  if (!Array.isArray(values)) return [];
  return values.filter(Number.isFinite);
}

function finiteMidpoint(lower, upper) {
  return (lower < 0) === (upper < 0)
    ? lower + (upper - lower) / 2
    : (lower + upper) / 2;
}

function averageRanks(values) {
  const order = values.map((value, index) => ({ value, index })).sort((a, b) => a.value - b.value);
  const ranks = Array(values.length);

  let start = 0;
  while (start < order.length) {
    let end = start + 1;
    while (end < order.length && order[end].value === order[start].value) end += 1;
    const rank = (start + 1 + end) / 2;
    for (let index = start; index < end; index += 1) ranks[order[index].index] = rank;
    start = end;
  }

  return ranks;
}

function pearsonCorrelation(xs, ys) {
  const xMean = xs.reduce((sum, value) => sum + value, 0) / xs.length;
  const yMean = ys.reduce((sum, value) => sum + value, 0) / ys.length;
  let numerator = 0;
  let xVariance = 0;
  let yVariance = 0;

  for (let index = 0; index < xs.length; index += 1) {
    const xDelta = xs[index] - xMean;
    const yDelta = ys[index] - yMean;
    numerator += xDelta * yDelta;
    xVariance += xDelta ** 2;
    yVariance += yDelta ** 2;
  }

  if (xVariance === 0 || yVariance === 0) return null;
  return Math.max(-1, Math.min(1, numerator / Math.sqrt(xVariance * yVariance)));
}

function transposePairs(pairs) {
  return [pairs.map(([x]) => x), pairs.map(([, y]) => y)];
}

function mulberry32(seed) {
  let state = Number(seed) >>> 0;
  return () => {
    state += 0x6d2b79f5;
    let value = state;
    value = Math.imul(value ^ (value >>> 15), value | 1);
    value ^= value + Math.imul(value ^ (value >>> 7), value | 61);
    return ((value ^ (value >>> 14)) >>> 0) / 4294967296;
  };
}
