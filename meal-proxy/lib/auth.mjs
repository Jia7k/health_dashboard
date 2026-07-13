import { createHash, timingSafeEqual } from "node:crypto";

export function tokenDigest(token) {
  return createHash("sha256").update(typeof token === "string" ? token : "").digest();
}

export function isAuthorizedBearer(authorization, expectedToken) {
  const match = typeof authorization === "string"
    ? /^Bearer ([^\s]+)$/.exec(authorization)
    : null;
  const candidate = match?.[1] ?? "";
  const expected = typeof expectedToken === "string" ? expectedToken : "";
  const candidateDigest = tokenDigest(candidate);
  const expectedDigest = tokenDigest(expected);
  const equal = timingSafeEqual(candidateDigest, expectedDigest);

  return match !== null && expected.length > 0 && equal;
}
