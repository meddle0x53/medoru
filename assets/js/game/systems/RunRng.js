/**
 * Run-scoped seeded RNG (mulberry32).
 *
 * Drives all *content* randomness — map layout, enemy picks, upgrade/card
 * offers, drops, chests, shops, events, kanji pools — so a run seed replays
 * the same content. Combat-time randomness (crits, misses, status procs,
 * challenge words) deliberately stays on Math.random: battles are
 * input-driven, and test harnesses stub Math.random for deterministic
 * combat.
 *
 * When no seed is active every helper transparently falls back to
 * Math.random, so unseeded contexts (tests, non-map flows) behave exactly
 * as before.
 */

let counter = null

export function seedRunRng(seed) {
  counter = (seed >>> 0) || 1
}

export function clearRunRng() {
  counter = null
}

export function isRunRngSeeded() {
  return counter !== null
}

export function getRunRngCounter() {
  return counter
}

export function setRunRngCounter(value) {
  counter = value == null ? null : ((value >>> 0) || 1)
}

export function runRandom() {
  if (counter === null) return Math.random()
  counter = (counter + 0x6D2B79F5) | 0
  let t = counter
  t = Math.imul(t ^ (t >>> 15), t | 1)
  t ^= t + Math.imul(t ^ (t >>> 7), t | 61)
  return ((t ^ (t >>> 14)) >>> 0) / 4294967296
}

export function runRandInt(min, max) {
  return Math.floor(runRandom() * (max - min + 1)) + min
}

export function runPick(array) {
  if (!array || array.length === 0) return undefined
  return array[Math.floor(runRandom() * array.length)]
}

export function runShuffle(array) {
  const arr = [...array]
  for (let i = arr.length - 1; i > 0; i--) {
    const j = Math.floor(runRandom() * (i + 1))
    ;[arr[i], arr[j]] = [arr[j], arr[i]]
  }
  return arr
}
