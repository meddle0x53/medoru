import Character from './Character.js'
import { ITEMS } from '../data/items.js'
import { splitActions, getMaxActiveActions, getMaxBattlePoolActions, getMaxOverallAbilities, ALL_ACTIONS } from '../data/actions.js'
import { getCharmById, canEquipCharm, CHARM_TYPES, CHARMS } from '../data/charms.js'
import { gradeForSchedule, getSocketCharmById, ALL_SOCKET_CHARMS } from '../data/socketCharms.js'
import metaUnlocks from '../data/metaUnlocks.json'
import { generateMap } from '../systems/MapGenerator.js'
import { getMapDefinition, MAP_DEFINITIONS } from '../data/maps/index.js'
import { clearTags, expireStates } from '../systems/CombatStateSystem.js'
import { seedRunRng, setRunRngCounter, getRunRngCounter, isRunRngSeeded, clearRunRng, runRandom } from '../systems/RunRng.js'
import { sendRunResult, uploadSaveData } from '../api.js'

export function loadoutKey() {
  return window.gameData?.devMode ? 'medoru_loadout_v1' : 'medoru_loadout_public_v1'
}
const MAP_VERSION = 7

// Roll prices by currency (Rolls meta-progression; see docs/PLAN-roguelike-implementation.md)
export const ROLL_TIERS = ['common', 'uncommon', 'rare', 'epic']
export const ROLL_PRICES = {
  scales: { common: 5, uncommon: 10, rare: 18, epic: 25 },
  gold: { common: 50, uncommon: 100, rare: 180, epic: 250 },
}

// Battle-drop card-screen tier anchors (revised D4), interpolated by map
// column 0-10 in rollBattleRewardTier(). Luck shifts a few points off the
// two lowest tiers onto rare/epic.
export const BATTLE_TIER_COL0 = { common: 70, uncommon: 22, rare: 7, epic: 1 }
export const BATTLE_TIER_COL10 = { common: 25, uncommon: 38, rare: 28, epic: 9 }
export const LUCK_SHIFT_MAX = 10
export const LUCK_SHIFT_REFERENCE = 50

// New run content seed. Daily runs key off the calendar date (UTC) so every
// attempt that day replays the same content; regular runs are random.
function newRunSeed() {
  if (window.gameData?.dailyChallengeMode) {
    const now = new Date()
    return (now.getUTCFullYear() * 10000 + (now.getUTCMonth() + 1) * 100 + now.getUTCDate()) >>> 0
  }
  return (Math.floor(Math.random() * 0x7ffffffe) + 1) >>> 0
}

// Kanji tier multipliers (D11): green is the default/absent tier.
export const KANJI_TIER_MULTIPLIERS = { green: 1, blue: 1.15, purple: 1.3, silver: 1.5 }
const KANJI_TIER_LADDER = ['green', 'blue', 'purple', 'silver']

// Scaling letter multipliers
export const SCALING_MULTIPLIERS = {
  S: 1.10,
  A: 0.90,
  B: 0.70,
  C: 0.50,
  D: 0.30,
  E: 0.15,
}

const GRADE_ORDER = ['S', 'A', 'B', 'C', 'D', 'E']

function createDefaultWeapon(permanentLevel = 0) {
  const level = Math.min(10, permanentLevel)
  return {
    name: 'Long Sword',
    nameJa: '長剣',
    baseDamage: 20 + level * 2,
    level,
    maxLevel: 10,
    scalingSchedule: {
      strength: { 0: 'C', 3: 'B', 9: 'A' },
      skill: { 0: 'D', 5: 'C' },
    },
    socketCharmIds: [null, null, null, null],
    kanjiPowerups: [
      { kanji: '力', name: 'chikara', learned: true, effect: 'flat_bonus', hint: { en: 'Make a POWERFUL swing.', ja: '強力な一振りを。' } },
    ],
    moveHints: {
      forward_slash: { en: 'Make a POWERFUL swing.', ja: '強力な一振りを。' },
    },
  }
}

function createDefaultShield(permanentLevel = 0) {
  const level = Math.min(10, permanentLevel)
  return {
    name: 'Wooden Shield',
    nameJa: '木盾',
    baseDefense: 5 + level * 1,
    level,
    maxLevel: 10,
    scalingSchedule: {
      strength: { 0: 'D', 5: 'C', 9: 'B' },
    },
    socketCharmIds: [null, null, null, null],
    kanjiPowerup: { kanji: '盾', name: 'tate', learned: true, effect: 'flat_defense', bonus: 3, hint: { en: 'Raise your GUARD.', ja: '盾を構えろ。' } },
    moveHint: { en: 'Raise your GUARD.', ja: '盾を構えろ。' },
    // Base pool for Setup Defence kanji challenge. Charms can extend this.
    kanjiPool: ['守', '防', '盾', '硬', '堅'],
  }
}

function getLockedIds(category, field = 'locked') {
  const list = metaUnlocks[category]?.[field] || []
  return new Set(list.map(entry => (typeof entry === 'string' ? entry : entry.id)).filter(Boolean))
}

function getDefaultUnlockedSocketCharmIds() {
  const locked = getLockedIds('socketCharms')
  const eventLocked = getLockedIds('socketCharms', 'eventLocked')
  // Fresh profiles start with no socket charms; all slot-1 weapon/shield charms unlock through victories/events.
  return ALL_SOCKET_CHARMS.filter(
    c => c.equipmentType === 'secondary_weapon' && !locked.has(c.id) && !eventLocked.has(c.id)
  ).map(c => c.id)
}

function getDefaultUnlockedHeroCharmIds() {
  const locked = getLockedIds('heroCharms')
  const eventLocked = getLockedIds('heroCharms', 'eventLocked')
  return CHARMS.filter(
    c =>
      c.type === CHARM_TYPES.HERO &&
      !locked.has(c.id) &&
      !eventLocked.has(c.id) &&
      !c.firstDefeatReward &&
      !c.unlockCondition
  ).map(c => c.id)
}

function getDefaultUnlockedAbilityIds() {
  const locked = new Set([
    ...Array.from(getLockedIds('abilities')),
    ...Array.from(getLockedIds('abilities', 'eventLocked')),
  ])
  return ALL_ACTIONS.filter(a => a.id !== 'use_item' && !locked.has(a.id)).map(a => a.id)
}

export function getUpgradeCost(level) {
  if (level >= 9) return 500
  if (level >= 6) return 200
  if (level >= 3) return 100
  return 50
}

function getBaseScaling(equipment) {
  if (!equipment || !equipment.scalingSchedule) return {}
  const level = equipment.level || 0
  const scaling = {}
  for (const [stat, schedule] of Object.entries(equipment.scalingSchedule)) {
    scaling[stat] = gradeForSchedule(schedule, level)
  }
  return scaling
}

function applySocketScaling(baseScaling, equipment) {
  const sockets = equipment?.socketCharmIds || []
  for (let i = 0; i < sockets.length; i++) {
    const charmId = sockets[i]
    if (!charmId) continue
    const charm = getSocketCharmById(charmId)
    if (!charm || !charm.scaling) continue
    for (const [stat, rule] of Object.entries(charm.scaling)) {
      if (rule === null) {
        delete baseScaling[stat]
      } else if (typeof rule === 'string') {
        baseScaling[stat] = rule
      } else if (rule.fixed) {
        baseScaling[stat] = rule.fixed
      } else if (rule.milestones) {
        baseScaling[stat] = gradeForSchedule(rule.milestones, equipment.level || 0)
      }
    }
  }
  return baseScaling
}

export function getEffectiveScaling(equipment) {
  const base = getBaseScaling(equipment)
  return applySocketScaling(base, equipment)
}

// Soft-cap stat factor: returns 0.0–1.0 based on stat value
export function getStatFactor(stat) {
  if (stat <= 0) return 0
  if (stat <= 25) {
    // 0–25: grows from 0.0 to 0.5
    return 0.5 * (stat / 25)
  } else if (stat <= 50) {
    // 26–50: grows from 0.5 to 0.85
    return 0.5 + 0.35 * ((stat - 25) / 25)
  } else {
    // 51–99: grows from 0.85 to 1.0
    return 0.85 + 0.15 * (Math.min(stat, 99) - 50) / 49
  }
}

export default class Player extends Character {
  constructor(userData = {}) {
    // Base character stats (Dark Souls style)
    const shirtDefense = 5  // Traveler Shirt
    const baseStats = {
      vitality: 20,
      stamina: 10,
      capacity: 5,
      skill: 10,
      strength: 12,
      mana: 5,
      luck: 5,
    }

    const weapon = createDefaultWeapon()
    const shield = createDefaultShield()

    // Calculate max HP from vitality (charm multiplier applied after loadout)
    const baseMaxHp = 80 + baseStats.vitality * 5
    const maxStamina = 8 + Math.floor(baseStats.stamina / 3)

    super({
      name: userData.name || 'The Anomaly',
      nameJa: '異常存在',
      maxHp: baseMaxHp,
      maxStamina,
      defense: shirtDefense,
      strength: baseStats.strength,
      skill: baseStats.skill,
      mana: baseStats.mana,
      luck: baseStats.luck,
      capacity: baseStats.capacity,
      armor: 1,
      equippedSkills: [],
      weapon,
      armorItem: { name: 'Shirt', bonus: 1 },
      shirt: { name: 'Traveler Shirt', defense: 5 },
      shield: null,
    })

    this.baseStats = baseStats
    this.startingBaseStats = { ...baseStats }
    this.level = userData.level || 1
    this.potionUsesLeft = 3
    this.userData = userData

    // Equipment
    this.shield = shield

    // Loadout: persistent battle preparation state
    const starterActionIds = [
      'forward_slash', 'setup_defence', 'shield_parry', 'use_item',
    ]
    this.loadout = this.loadLoadout() || {
      class: 'warrior',
      // Meta-currency and permanent unlocks
      ouroScales: this.level,
      savedSiteLevel: this.level,
      ouroSource: 0,
      ouroEssence: 0,
      startingOuroEssenceForRun: 0,
      dailyRunActive: false,
      ngPlusLevel: 0,
      startingGoldBonus: 0,
      startingPotionBonus: 0,
      lifetimeNormalEnemiesDefeated: 0,
      lifetimeMiniBossesDefeated: 0,
      bossesDefeated: 0,
      unlockedSocketCharmIds: getDefaultUnlockedSocketCharmIds(),
      unlockedHeroCharmIds: getDefaultUnlockedHeroCharmIds(),
      unlockedAbilityIds: getDefaultUnlockedAbilityIds(),
      permanentWeaponLevel: 0,
      permanentShieldLevel: 0,
      // Rolls inventory is meta-progression: persists across runs/death.
      rollInventory: { common: 0, uncommon: 0, rare: 0, epic: 0 },
      // Run-scoped state (reset every run)
      activeItemIds: [],
      heroCharmIds: [],
      weaponCharmIds: [],
      shieldCharmIds: [],
      knownActionIds: starterActionIds.filter(id => id !== 'use_item'),
      selectedActionIds: [...starterActionIds],
      activeActionIds: ['forward_slash', 'setup_defence', 'shield_parry', 'use_item'],
      // Roguelike upgrade system (run-scoped; see systems/UpgradeEngine.js)
      runUpgrades: [],
      staminaFlatBonus: 0,
      activeSlotBonus: 0,
      weaponProfileOverride: null,
      shieldProfileOverride: null,
      kanjiTiers: {},
      gold: 0,
      inventory: {},
      ownedCharmIds: [],
      ownedSocketCharmIds: [],
      beingLearnedWords: [],
      foughtEnemyIds: [],
      mapState: null,
      mapVersion: MAP_VERSION,
      focusKanji: null,
      focusKanjiData: null,
      kanjiChallengeMode: 'default',
      freeKanjiLevels: [5],
      freeKanjiRunPools: null,
    }

    // Load persisted equipment or fall back to defaults.
    this.weapon = this.loadout.weapon || weapon
    this.shield = this.loadout.shield || shield
    this.loadout.weapon = this.weapon
    this.loadout.shield = this.shield

    // Recalculate derived stats
    this.recalcMaxHp()
    this.hp = this.maxHp
    this.recalcMaxStamina()
    this.stamina = this.maxStamina

    // Active / inactive action management
    this.activeActionIds = this.loadout.activeActionIds
    this.refreshActions()
    if ((this.loadout.activeSlotBonus || 0) > 0) {
      console.log(`[Player] constructed with activeSlotBonus=${this.loadout.activeSlotBonus}, maxActiveSlots=${this.maxActiveSlots}, runUpgrades=${(this.loadout.runUpgrades || []).map(u => u.upgradeId || u.id).join(',')}`)
    }

    // Tag ledger for this turn's combo sequencing
    this.turnTagLedger = []
    this.turnSkillLedger = []

    // Current kanji powerup state during a move
    this.activeKanjiBonus = 0
    this.activeBasePowerBonus = 0
    this.activeShieldBonus = 0
    this.activeKanjiTierMult = 1
    this.lastKanjiStrokes = 0

    // Readiness: 0 = distracted, 1 = focused (set after End Turn word challenge)
    this.readiness = 0

    // Stance multipliers: persist for the whole battle and stack multiplicatively.
    // Taunt raises both; Zen lowers both.
    this.stanceOutgoingMultiplier = 1
    this.stanceIncomingMultiplier = 1

    // Dash reflex: bonus miss chance added per non-Dash ability used in a player turn.
    // The bonus itself stacks for the whole battle; the accumulated miss chance resets each player turn.
    this.dashBonusPerAbility = 0
    this.turnMissChance = 0

    // Berserk lifesteal percentage stacks for the whole battle.
    this.berserkLifestealPercent = 0

    // Reaction multiplier: applied during enemy attacks when a reaction challenge triggers
    // 1 = no effect, 2 = correct reaction (doubles readiness effect), 0.5 = wrong reaction (halves it)
    this.reactionMultiplier = 1

    // Track if last reaction challenge was answered correctly (for parry bonus)
    this.lastReactionCorrect = false

    // Word list for readiness challenge
    this.wordList = userData.word_list || []

    // Unknown vocabulary pool for events.
    this.vocabulary = userData.vocabulary || []

    // Inventory (demo: health potion + stone)
    this.inventory = [...ITEMS]

    // Current item effect modifier from kanji challenge (-2, 0, +2)
    this.itemEffectModifier = 0

    // Parry setup: array of charge qualities ('perfect', 'sloppy', 'fail')
    this.parryCharges = []
    this.parryKanjiQuality = null
    this.parryComboBonus = null // legacy field kept for compatibility
    this.parryComboBonus = null // sequence-combo payoff stored for the next counter

    // Cache computed charm stats so we don't recompute every frame
    this._charmEffects = null

    // Apply any max-HP charm multipliers now that loadout is available.
    this.recalcMaxHp()

    // Kanji list for item challenges
    this.kanjiList = userData.kanji_list || []
  }

  // ---------- Weapon Damage Calculation ----------

  // Base scaling for the weapon: when a weapon_profile upgrade card overrides
  // the weapon profile, resolve the override charm's scaling block instead of
  // the weapon's own schedule (mirrors applySocketScaling charm rules).
  getBaseScaling() {
    const overrideId = this.loadout?.weaponProfileOverride
    if (overrideId) {
      const charm = getSocketCharmById(overrideId)
      if (charm?.scaling) {
        return applySocketScaling({}, { socketCharmIds: [overrideId], level: this.weapon?.level || 0 })
      }
    }
    return getBaseScaling(this.weapon)
  }

  // Effective weapon scaling: base (possibly overridden) plus socket charms.
  getEffectiveScaling() {
    return applySocketScaling(this.getBaseScaling(), this.weapon)
  }

  // Shield counterpart of getEffectiveScaling(): a shield_profile upgrade
  // card overrides the shield's base scaling with the charm's block.
  getEffectiveShieldScaling() {
    const overrideId = this.loadout?.shieldProfileOverride
    if (overrideId) {
      const charm = getSocketCharmById(overrideId)
      if (charm?.scaling) {
        return applySocketScaling({}, { socketCharmIds: [overrideId], level: this.shield?.level || 0 })
      }
    }
    return getEffectiveScaling(this.shield)
  }

  calculateWeaponDamage(action = null) {
    const w = this.weapon
    if (!w) return 0

    const base = w.baseDamage
    let bonus = 0

    // Apply effective scaling (profile override + socket charm overrides)
    for (const [stat, grade] of Object.entries(this.getEffectiveScaling())) {
      const multiplier = SCALING_MULTIPLIERS[grade] || 0
      const statValue = this.getStatValue(stat)
      const factor = getStatFactor(statValue)
      bonus += base * multiplier * factor
    }

    // Add active kanji bonus (flat)
    bonus += this.activeKanjiBonus

    let total = base + bonus

    // Apply action-specific power modifier (e.g. Heavy Slash = 2x Forward Slash base)
    if (action && action.basePower) {
      const effectiveBasePower = action.basePower + (this.activeBasePowerBonus || 0)
      const actionMultiplier = effectiveBasePower / 8 // 8 is Forward Slash basePower
      total = total * actionMultiplier
    }

    // Apply charm damage bonus (percent)
    const charmEffects = this.getCharmEffects()
    if (charmEffects.damageBonus) {
      total *= (1 + charmEffects.damageBonus)
    }

    return Math.floor(total)
  }

  // ---------- Kanji Powerups ----------

  setKanjiBonus(amount) {
    this.activeKanjiBonus = amount
  }

  clearKanjiBonus() {
    this.activeKanjiBonus = 0
    this.lastKanjiWrongStrokes = 0
    this.lastKanjiStrokes = 0
  }

  setKanjiResult(wrongStrokes) {
    this.lastKanjiWrongStrokes = wrongStrokes
  }

  setKanjiStrokeCount(count) {
    this.lastKanjiStrokes = count
  }

  setBasePowerBonus(amount) {
    this.activeBasePowerBonus = amount
  }

  clearBasePowerBonus() {
    this.activeBasePowerBonus = 0
  }

  // ---------- Utility ----------

  usePotion() {
    if (this.potionUsesLeft > 0) {
      this.potionUsesLeft--
      return true
    }
    return false
  }

  getWeaponBonus() {
    return this.weapon ? this.weapon.baseDamage : 0
  }

  getShieldBonus() {
    return this.shield ? (this.shield.bonus || 0) : 0
  }

  // ---------- Shield Defence Calculation ----------

  calculateShieldDefense() {
    const s = this.shield
    if (!s) return 0

    const base = s.baseDefense
    let bonus = 0

    // Apply effective scaling (base + socket charm overrides)
    for (const [stat, grade] of Object.entries(this.getEffectiveShieldScaling())) {
      const multiplier = SCALING_MULTIPLIERS[grade] || 0
      const statValue = this.getStatValue(stat)
      const factor = getStatFactor(statValue)
      bonus += base * multiplier * factor
    }

    // Add active kanji bonus (flat)
    bonus += this.activeShieldBonus

    return Math.floor(base + bonus)
  }

  setShieldBonus(amount) {
    this.activeShieldBonus = amount
  }

  clearShieldBonus() {
    this.activeShieldBonus = 0
  }

  // Total defense = base + shield base/scaling + shield kanji bonus + readiness bonus + charm bonus
  // NOTE: tempDefense is now a damage-absorption pool, not part of the damage-reduction formula.
  getTotalDefense() {
    const readinessBonus = Math.floor((this.readiness || 0) * 7)
    const charmEffects = this.getCharmEffects()
    const charmDefense = charmEffects.defense || 0
    return this.baseDefense + this.calculateShieldDefense() + readinessBonus + charmDefense
  }

  // Compute how much temporary defence Setup Defence should grant.
  // It scales with the shield's effective scaling schedule (charms can change this).
  computeSetupDefenceAmount(skill, multiplier = 1) {
    const shield = this.shield
    const baseBlock = skill?.baseBlock || 0
    if (!shield) return Math.floor(baseBlock * multiplier)

    const shieldBase = shield.baseDefense || 0
    let scaling = 0
    for (const [stat, grade] of Object.entries(this.getEffectiveShieldScaling())) {
      const multiplierGrade = SCALING_MULTIPLIERS[grade] || 0
      const statValue = this.getStatValue(stat)
      const factor = getStatFactor(statValue)
      scaling += shieldBase * multiplierGrade * factor
    }

    return Math.floor((baseBlock + scaling) * multiplier)
  }

  resetReadiness() {
    this.readiness = 0
  }

  setReadiness(value) {
    this.readiness = Math.max(0, Math.min(1, value))
  }

  addReadiness(delta) {
    this.setReadiness((this.readiness || 0) + delta)
  }

  resetStanceMultipliers() {
    this.stanceOutgoingMultiplier = 1
    this.stanceIncomingMultiplier = 1
  }

  multiplyStanceOutgoing(factor) {
    this.stanceOutgoingMultiplier = (this.stanceOutgoingMultiplier || 1) * factor
  }

  multiplyStanceIncoming(factor) {
    this.stanceIncomingMultiplier = (this.stanceIncomingMultiplier || 1) * factor
  }

  resetDashBonus() {
    this.dashBonusPerAbility = 0
  }

  addDashBonus(delta) {
    this.dashBonusPerAbility = Math.max(0, (this.dashBonusPerAbility || 0) + delta)
  }

  resetTurnMissChance() {
    this.turnMissChance = 0
  }

  addTurnMissChance(delta) {
    this.turnMissChance = Math.max(0, Math.min(1, (this.turnMissChance || 0) + delta))
  }

  resetBerserkLifesteal() {
    this.berserkLifestealPercent = 0
  }

  addBerserkLifesteal(percent) {
    this.berserkLifestealPercent = Math.max(0, Math.min(100, (this.berserkLifestealPercent || 0) + percent))
  }

  getBerserkLifestealPercent() {
    return this.berserkLifestealPercent || 0
  }

  resetForTurn() {
    super.resetForTurn()
    // Clear the per-turn tag ledger and expire states that last only until the next turn.
    clearTags(this)
    expireStates(this, 'start_of_player_turn', (msg) => {
      if (this.onCombatLog) this.onCombatLog(msg)
    })
  }

  getOutgoingDamageMultiplier() {
    return super.getOutgoingDamageMultiplier() * (this.stanceOutgoingMultiplier || 1)
  }

  getIncomingDamageMultiplier() {
    return super.getIncomingDamageMultiplier() * (this.stanceIncomingMultiplier || 1)
  }

  // ---------- Action Management ----------

  refreshActions() {
    const { active, inactive } = splitActions(this)
    this.activeActions = active
    this.inactiveActions = inactive
    this.equippedSkills = active
    this.maxActiveSlots = getMaxActiveActions(this.getEffectiveCapacity()) + (this.loadout?.activeSlotBonus || 0)
  }

  setActiveActionIds(ids) {
    this.activeActionIds = ids
    // Keep the persistent loadout in sync so splitActions() and saves use the new set.
    if (this.loadout) {
      this.loadout.activeActionIds = ids
      this.saveLoadout()
    }
    this.refreshActions()
  }

  swapActions(activeId, inactiveId) {
    const newActive = this.activeActionIds.filter(id => id !== activeId)
    newActive.push(inactiveId)
    this.setActiveActionIds(newActive)
  }

  // ---------- Skill Availability ----------

  // Why a skill cannot be used right now, or null if it can.
  skillUnavailableReason(skill) {
    // Socket-gated abilities are usable with the charm in socket 0 OR the
    // matching run-unlock upgrade card (see hasRunUnlock).
    if (skill.id === 'quick_stab' &&
        this.weapon?.socketCharmIds?.[0] !== 'sharp_charm_sword' &&
        !this.hasRunUnlock('sharp_charm_sword')) {
      return 'Quick Stab requires the Sharp Charm in the sword\'s first socket'
    }
    if (skill.id === 'guard_break' &&
        this.weapon?.socketCharmIds?.[0] !== 'heavy_charm_sword' &&
        !this.hasRunUnlock('heavy_charm_sword')) {
      return 'Guard Break requires the Heavy Charm in the sword\'s first socket'
    }
    const eff = this.getEffectiveAbility(skill)
    if (this.stamina < eff.staminaCost) return 'Not enough stamina'
    return null
  }

  canUseSkill(skill) {
    return this.skillUnavailableReason(skill) === null
  }

  // True when an unlock_ability upgrade card granted the socket-charm gate.
  hasRunUnlock(charmId) {
    return (this.loadout?.runUpgrades || [])
      .some(u => u.type === 'unlock_ability' && u.effect?.charmId === charmId)
  }

  /**
   * Resolve an ability definition into its effective form for this run by
   * merging ability_modifier upgrade cards from loadout.runUpgrades.
   * Returns { staminaCost (min 1), damageMultiplier, critChanceBonus,
   * critDamageBonus, onHitEffects, executeBonus, doubleHit }.
   */
  getEffectiveAbility(action) {
    const eff = {
      staminaCost: action?.staminaCost ?? 0,
      damageMultiplier: 1,
      critChanceBonus: 0,
      critDamageBonus: 0,
      onHitEffects: [],
      executeBonus: 0,
      doubleHit: false,
    }
    if (!action) return eff
    for (const upgrade of this.loadout?.runUpgrades || []) {
      if (upgrade.type !== 'ability_modifier') continue
      const mod = upgrade.effect || {}
      if (mod.abilityId !== action.id) continue
      if (typeof mod.staminaCostDelta === 'number') eff.staminaCost += mod.staminaCostDelta
      if (typeof mod.damageMultiplier === 'number') eff.damageMultiplier += mod.damageMultiplier
      if (typeof mod.critChanceBonus === 'number') eff.critChanceBonus += mod.critChanceBonus
      if (typeof mod.critDamageBonus === 'number') eff.critDamageBonus += mod.critDamageBonus
      if (typeof mod.executeBonus === 'number') eff.executeBonus += mod.executeBonus
      if (Array.isArray(mod.onHitEffects)) eff.onHitEffects.push(...mod.onHitEffects)
      if (mod.doubleHit) eff.doubleHit = true
    }
    eff.staminaCost = Math.max(1, Math.round(eff.staminaCost))
    return eff
  }

  // ---------- Kanji Tiers (D11) ----------

  // Tier of a kanji within an ability pool for this run; 'green' when unraised.
  getKanjiTier(abilityId, char) {
    const tier = this.loadout?.kanjiTiers?.[abilityId]?.[char]
    return KANJI_TIER_LADDER.includes(tier) ? tier : 'green'
  }

  setKanjiTierMultiplier(mult) {
    this.activeKanjiTierMult = mult
  }

  clearKanjiTierMultiplier() {
    this.activeKanjiTierMult = 1
  }

  // ---------- Parry System ----------

  hasActiveParry() {
    return this.parryCharges.length > 0
  }

  getParryChance() {
    if (!this.hasActiveParry()) return 0
    const quality = this.parryCharges[0]
    const parryAction = this.activeActions.find(a => a.type === 'parry')
    const base = parryAction?.baseParryChance || 0.15
    const luckBonus = this.getStatValue('luck') / 100
    const readinessBonus = (this.readiness || 0) * 0.20
    const quizBonus = this.lastReactionCorrect ? 0.10 : 0
    let chance = base + luckBonus + readinessBonus + quizBonus
    // Kanji quality bonus for the next charge
    if (quality === 'perfect') chance += 0.15
    else if (quality === 'fail') chance -= 0.10
    // Electrified nervous system throws off timing.
    if (this.getEffectEntry('electrified')) chance -= 0.15
    return Math.min(0.60, Math.max(0.05, chance))
  }

  addParryCharge(quality) {
    this.parryCharges.push(quality)
    this.parryKanjiQuality = this.parryCharges[this.parryCharges.length - 1]
  }

  consumeParryCharge() {
    const quality = this.parryCharges.shift()
    this.parryKanjiQuality = this.parryCharges[this.parryCharges.length - 1] || null
    return quality
  }

  // ---------- Item System ----------

  calculateStoneDamage() {
    const base = 5
    let bonus = 0
    const stoneScaling = { strength: 'D' }
    for (const [stat, grade] of Object.entries(stoneScaling)) {
      const multiplier = SCALING_MULTIPLIERS[grade] || 0
      const statValue = this.getStatValue(stat)
      const factor = getStatFactor(statValue)
      bonus += base * multiplier * factor
    }
    return Math.floor(base + bonus)
  }

  setItemEffectModifier(value) {
    this.itemEffectModifier = value
  }

  clearItemEffectModifier() {
    this.itemEffectModifier = 0
  }

  getItemHealAmount(baseValue) {
    return Math.max(1, baseValue + this.itemEffectModifier)
  }

  getItemDamage(baseValue) {
    const stoneDmg = this.calculateStoneDamage()
    return Math.max(1, stoneDmg + this.itemEffectModifier)
  }

  // ---------- Loadout Persistence ----------

  loadLoadout() {
    try {
      const raw = localStorage.getItem(loadoutKey())
      if (raw) {
        const loadout = JSON.parse(raw)
        // Direct cutover: the stat-point system and single-use charges are
        // deleted; stale saves are invalidated via the MAP_VERSION bump.
        delete loadout.permanentStatPointBonus
        // Migration: ensure new rogue-like fields exist
        if (!loadout.class) loadout.class = 'warrior'
        if (typeof loadout.gold !== 'number') loadout.gold = 0
        if (!loadout.inventory || typeof loadout.inventory !== 'object') {
          loadout.inventory = { health_potion: 2, stone: 1 }
        }
        if (!Array.isArray(loadout.ownedCharmIds)) {
          loadout.ownedCharmIds = []
        }
        // Fresh profiles start with shield socket charms only; weapon charms are unlocked later.
        // Starter charms are filtered so anything that has been moved into the locked/eventLocked
        // lists is no longer given for free.
        const socketLocked = getLockedIds('socketCharms')
        const socketEventLocked = getLockedIds('socketCharms', 'eventLocked')
        const starterSocketCharmIds = [
          'sturdy_charm_shield',
          'thorn_shell_charm_shield',
          'steady_guard_charm_shield',
        ].filter(id => !socketLocked.has(id) && !socketEventLocked.has(id))
        if (!Array.isArray(loadout.ownedSocketCharmIds)) {
          loadout.ownedSocketCharmIds = starterSocketCharmIds
        } else {
          for (const id of starterSocketCharmIds) {
            if (!loadout.ownedSocketCharmIds.includes(id)) {
              loadout.ownedSocketCharmIds.push(id)
            }
          }
        }

        // One-time cleanup: old saves may have charms marked as unlocked/owned before they were
        // moved to the eventLocked lists. Remove them so the new lock state applies.
        const CHARM_LOCK_VERSION = 1
        if ((loadout.charmLockVersion || 0) < CHARM_LOCK_VERSION) {
          const heroEventLocked = getLockedIds('heroCharms', 'eventLocked')
          loadout.unlockedSocketCharmIds = (loadout.unlockedSocketCharmIds || [])
            .filter(id => !socketEventLocked.has(id))
          loadout.ownedSocketCharmIds = (loadout.ownedSocketCharmIds || [])
            .filter(id => !socketEventLocked.has(id))
          loadout.unlockedHeroCharmIds = (loadout.unlockedHeroCharmIds || [])
            .filter(id => !heroEventLocked.has(id))
          loadout.ownedCharmIds = (loadout.ownedCharmIds || [])
            .filter(id => !heroEventLocked.has(id))
          loadout.permanentSocketCharmIds = (loadout.permanentSocketCharmIds || [])
            .filter(id => !socketEventLocked.has(id))
          loadout.permanentCharmIds = (loadout.permanentCharmIds || [])
            .filter(id => !heroEventLocked.has(id))
          loadout.charmLockVersion = CHARM_LOCK_VERSION
        }
        if (!Array.isArray(loadout.knownActionIds)) {
          loadout.knownActionIds = (loadout.selectedActionIds || []).filter(id => id !== 'use_item')
        }
        // Migration: older versions could store the same ability id twice.
        loadout.knownActionIds = [...new Set(loadout.knownActionIds)]
        // Roguelike upgrade system run-state backfills (direct cutover: the
        // old singleUseCharges/statAllocations keys are simply dropped).
        delete loadout.singleUseCharges
        delete loadout.statAllocations
        delete loadout.statPoints
        if (!Array.isArray(loadout.runUpgrades)) loadout.runUpgrades = []
        if (typeof loadout.staminaFlatBonus !== 'number') loadout.staminaFlatBonus = 0
        if (typeof loadout.activeSlotBonus !== 'number') loadout.activeSlotBonus = 0
        if (loadout.weaponProfileOverride === undefined) loadout.weaponProfileOverride = null
        if (loadout.shieldProfileOverride === undefined) loadout.shieldProfileOverride = null
        delete loadout.activeRoll
        if (!loadout.kanjiTiers || typeof loadout.kanjiTiers !== 'object') loadout.kanjiTiers = {}
        if (!loadout.rollInventory || typeof loadout.rollInventory !== 'object') {
          loadout.rollInventory = { common: 0, uncommon: 0, rare: 0, epic: 0 }
        }
        for (const tier of ['common', 'uncommon', 'rare', 'epic']) {
          if (typeof loadout.rollInventory[tier] !== 'number') loadout.rollInventory[tier] = 0
        }
        // Refill model: home-shop (scales) purchases are permanent — the
        // inventory refills to this baseline every run. Pre-refill saves only
        // had the inventory, so seed the baseline from it.
        if (!loadout.purchasedRolls || typeof loadout.purchasedRolls !== 'object') {
          loadout.purchasedRolls = { ...loadout.rollInventory }
        }
        for (const tier of ['common', 'uncommon', 'rare', 'epic']) {
          if (typeof loadout.purchasedRolls[tier] !== 'number') loadout.purchasedRolls[tier] = 0
        }
        // Migration: ensure Use Item is active by default (it has its own slot).
        if (!Array.isArray(loadout.activeActionIds)) {
          loadout.activeActionIds = ['forward_slash', 'setup_defence', 'shield_parry', 'use_item']
        } else if (!loadout.activeActionIds.includes('use_item')) {
          loadout.activeActionIds.push('use_item')
        }
        if (!loadout.mapState || typeof loadout.mapState !== 'object') {
          loadout.mapState = null
        }
        // Resume the run's content-RNG stream (seed + position) mid-run.
        if (typeof loadout.runSeed === 'number') {
          seedRunRng(loadout.runSeed)
          if (typeof loadout.rngState === 'number') setRunRngCounter(loadout.rngState)
        }
        if (loadout.focusKanji === undefined) {
          loadout.focusKanji = null
        }
        if (loadout.focusKanjiData === undefined) {
          loadout.focusKanjiData = null
        }
        // Free kanji mode settings (persist across runs; pools are per-run).
        if (loadout.kanjiChallengeMode === undefined) {
          loadout.kanjiChallengeMode = 'default'
        }
        if (!Array.isArray(loadout.freeKanjiLevels) || loadout.freeKanjiLevels.length === 0) {
          loadout.freeKanjiLevels = [5]
        }
        if (loadout.freeKanjiRunPools === undefined) {
          loadout.freeKanjiRunPools = null
        }
        // Migration: persisted weapon/shield support.
        if (!loadout.weapon || typeof loadout.weapon !== 'object') {
          loadout.weapon = createDefaultWeapon()
        }
        if (!loadout.shield || typeof loadout.shield !== 'object') {
          loadout.shield = createDefaultShield()
        }
        // Migration: move old flat `scaling` field to `scalingSchedule`.
        if (loadout.weapon.scaling && !loadout.weapon.scalingSchedule) {
          loadout.weapon.scalingSchedule = {
            strength: { 0: 'C', 3: 'B', 9: 'A' },
            skill: { 0: 'D', 5: 'C' },
          }
          delete loadout.weapon.scaling
        }
        if (loadout.shield.scaling && !loadout.shield.scalingSchedule) {
          loadout.shield.scalingSchedule = {
            strength: { 0: 'D', 5: 'C', 9: 'B' },
          }
          delete loadout.shield.scaling
        }
        if (!Array.isArray(loadout.weapon.socketCharmIds)) {
          loadout.weapon.socketCharmIds = [null, null, null, null]
        }
        if (!Array.isArray(loadout.shield.socketCharmIds)) {
          loadout.shield.socketCharmIds = [null, null, null, null]
        }
        // Migration: meta-currency and permanent unlocks.
        // Legacy `gameTokens` and `rareGameTokens` become `ouroScales` and `ouroSource`.
        if (typeof loadout.ouroScales !== 'number') {
          loadout.ouroScales = typeof loadout.gameTokens === 'number' ? loadout.gameTokens : this.level
        }
        if (typeof loadout.gameTokens === 'number') {
          delete loadout.gameTokens
        }
        if (typeof loadout.savedSiteLevel !== 'number') {
          loadout.savedSiteLevel = this.level
        }
        if (typeof loadout.ouroSource !== 'number') {
          loadout.ouroSource = typeof loadout.rareGameTokens === 'number' ? loadout.rareGameTokens : 0
        }
        if (typeof loadout.rareGameTokens === 'number') {
          delete loadout.rareGameTokens
        }
        if (typeof loadout.ouroEssence !== 'number') {
          loadout.ouroEssence = 0
        }
        if (typeof loadout.startingGoldBonus !== 'number') {
          loadout.startingGoldBonus = 0
        }
        if (typeof loadout.startingPotionBonus !== 'number') {
          loadout.startingPotionBonus = 0
        }
        if (typeof loadout.lifetimeNormalEnemiesDefeated !== 'number') {
          loadout.lifetimeNormalEnemiesDefeated = 0
        }
        if (typeof loadout.lifetimeMiniBossesDefeated !== 'number') {
          loadout.lifetimeMiniBossesDefeated = 0
        }
        if (typeof loadout.bossesDefeated !== 'number') {
          loadout.bossesDefeated = 0
        }
        if (!Array.isArray(loadout.unlockedSocketCharmIds)) {
          loadout.unlockedSocketCharmIds = getDefaultUnlockedSocketCharmIds()
        }
        if (!Array.isArray(loadout.unlockedHeroCharmIds)) {
          loadout.unlockedHeroCharmIds = getDefaultUnlockedHeroCharmIds()
        }
        if (!Array.isArray(loadout.ownedCharmIds)) {
          loadout.ownedCharmIds = []
        }
        if (!Array.isArray(loadout.permanentCharmIds)) {
          loadout.permanentCharmIds = []
        }
        if (!Array.isArray(loadout.permanentSocketCharmIds)) {
          loadout.permanentSocketCharmIds = []
        }
        if (!Array.isArray(loadout.unlockedAbilityIds)) {
          loadout.unlockedAbilityIds = getDefaultUnlockedAbilityIds()
        }
        if (typeof loadout.permanentWeaponLevel !== 'number') {
          loadout.permanentWeaponLevel = 0
        }
        if (typeof loadout.permanentShieldLevel !== 'number') {
          loadout.permanentShieldLevel = 0
        }
        if (typeof loadout.ngPlusLevel !== 'number') {
          loadout.ngPlusLevel = 0
        }
        if (!Array.isArray(loadout.beingLearnedWords)) {
          loadout.beingLearnedWords = []
        }
        if (!Array.isArray(loadout.foughtEnemyIds)) {
          loadout.foughtEnemyIds = []
        }
        // Reset the map when the generation logic changes so players see the new layout.
        if (loadout.mapVersion !== MAP_VERSION) {
          loadout.mapState = null
          loadout.mapVersion = MAP_VERSION
        }
        return loadout
      }
    } catch (e) {
      console.warn('[Player] Failed to load loadout:', e)
    }
    return null
  }

  saveLoadout() {
    try {
      this.loadout.weapon = this.weapon
      this.loadout.shield = this.shield
      this.loadout.localSavedAt = Date.now()
      // Persist the content-RNG stream position so a mid-run reload resumes
      // the same sequence instead of replaying it from the start.
      if (isRunRngSeeded()) this.loadout.rngState = getRunRngCounter()
      localStorage.setItem(loadoutKey(), JSON.stringify(this.loadout))
    } catch (e) {
      console.warn('[Player] Failed to save loadout:', e)
    }
  }

  async uploadSave() {
    try {
      this.saveLoadout()
      const result = await uploadSaveData(this.loadout)
      if (result.ok) {
        this.loadout.serverUpdatedAt = result.data.updated_at
        this.saveLoadout()
        return { ok: true }
      }
      return { ok: false, error: result.error }
    } catch (e) {
      console.warn('[Player] Failed to upload save:', e)
      return { ok: false, error: e.message }
    }
  }

  // ---------- Charm System ----------

  getHeroCharmSlots() {
    return 4
  }

  getWeaponCharmSlots() {
    const level = this.weapon?.level || 0
    if (level >= 9) return 4
    if (level >= 6) return 3
    if (level >= 3) return 2
    if (level >= 1) return 1
    return 0
  }

  getShieldCharmSlots() {
    const level = this.shield?.level || 0
    if (level >= 9) return 4
    if (level >= 6) return 3
    if (level >= 3) return 2
    if (level >= 1) return 1
    return 0
  }

  getEquippedCharms() {
    return [
      ...this.loadout.heroCharmIds.map(id => ({ id, slot: 'hero' })),
      ...this.loadout.weaponCharmIds.map(id => ({ id, slot: 'weapon' })),
      ...this.loadout.shieldCharmIds.map(id => ({ id, slot: 'shield' })),
    ]
      .map(({ id, slot }) => {
        const charm = getCharmById(id)
        return charm ? { ...charm, slot } : null
      })
      .filter(Boolean)
  }

  canEquipCharm(charmId, slotType) {
    const charm = getCharmById(charmId)
    const heroUsed = this.loadout.heroCharmIds.length
    const weaponUsed = this.loadout.weaponCharmIds.length
    const shieldUsed = this.loadout.shieldCharmIds.length
    return canEquipCharm(charm, heroUsed, weaponUsed, shieldUsed, this.weapon?.level || 0, this.shield?.level || 0)
  }

  equipCharm(charmId, slotType) {
    const charm = getCharmById(charmId)
    if (!charm) return { ok: false, reason: 'Charm not found.' }
    if (charm.type !== slotType) {
      return { ok: false, reason: 'This charm cannot go in that slot type.' }
    }
    if (slotType === CHARM_TYPES.HERO) {
      if (this.loadout.heroCharmIds.length >= this.getHeroCharmSlots()) {
        return { ok: false, reason: 'No free hero charm slots.' }
      }
      if (this.loadout.heroCharmIds.includes(charmId)) {
        return { ok: false, reason: 'Already equipped.' }
      }
      this.loadout.heroCharmIds.push(charmId)
    } else if (slotType === CHARM_TYPES.WEAPON) {
      if (this.loadout.weaponCharmIds.length >= this.getWeaponCharmSlots()) {
        return { ok: false, reason: 'No free weapon charm slots.' }
      }
      if (this.loadout.weaponCharmIds.includes(charmId)) {
        return { ok: false, reason: 'Already equipped.' }
      }
      this.loadout.weaponCharmIds.push(charmId)
    } else if (slotType === CHARM_TYPES.SHIELD) {
      if (this.loadout.shieldCharmIds.length >= this.getShieldCharmSlots()) {
        return { ok: false, reason: 'No free shield charm slots.' }
      }
      if (this.loadout.shieldCharmIds.includes(charmId)) {
        return { ok: false, reason: 'Already equipped.' }
      }
      this.loadout.shieldCharmIds.push(charmId)
    }
    this._charmEffects = null
    this.recalcMaxHp()
    this.recalcMaxStamina()
    this.refreshActions()
    this.saveLoadout()
    return { ok: true }
  }

  unequipCharm(charmId, slotType) {
    if (slotType === CHARM_TYPES.HERO) {
      this.loadout.heroCharmIds = this.loadout.heroCharmIds.filter(id => id !== charmId)
    } else if (slotType === CHARM_TYPES.WEAPON) {
      this.loadout.weaponCharmIds = this.loadout.weaponCharmIds.filter(id => id !== charmId)
    } else if (slotType === CHARM_TYPES.SHIELD) {
      this.loadout.shieldCharmIds = this.loadout.shieldCharmIds.filter(id => id !== charmId)
    }
    this._charmEffects = null
    this.recalcMaxHp()
    this.recalcMaxStamina()
    this.refreshActions()
    this.saveLoadout()
  }

  unequipAllCharms() {
    this.loadout.heroCharmIds = []
    this.loadout.weaponCharmIds = []
    this.loadout.shieldCharmIds = []
    this._charmEffects = null
    this.recalcMaxHp()
    this.saveLoadout()
  }

  getEquippedSocketCharms() {
    const charms = []
    for (const equipment of [this.weapon, this.shield]) {
      if (!equipment) continue
      for (const charmId of equipment.socketCharmIds || []) {
        if (!charmId) continue
        const charm = getSocketCharmById(charmId)
        if (charm) charms.push(charm)
      }
    }
    return charms
  }

  recalcMaxHp() {
    const base = 80 + this.getStatValue('vitality') * 5
    const multiplier = 1 + (this.getCharmEffects().maxHpMultiplier || 0)
    const newMax = Math.floor(base * multiplier)
    const oldMax = this.maxHp || newMax
    this.maxHp = newMax
    // Heal the same amount the max increased so current HP keeps its ratio.
    this.hp = Math.min(this.maxHp, Math.max(1, this.hp + (newMax - oldMax)))
  }

  recalcMaxStamina() {
    // The previously dead `staminaRegen` charm key (Kitsune Tail Charm,
    // Charm of Water) is converted to bonus max Energy per turn — stamina
    // already refills to full at turn start, so a literal regen proc would
    // be a no-op (design delta #11).
    const regenBonus = this.getCharmEffects().staminaRegen || 0
    this.maxStamina = 8 + Math.floor(this.getStatValue('stamina') / 3) + (this.loadout?.staminaFlatBonus || 0) + regenBonus
  }

  // Stats are canonical in baseStats (allocations are folded into it).
  // Reading this[statName] is unsafe for stamina: this.stamina is the
  // per-battle resource, not the stat, so a mid-battle charm recalc would
  // compute max stamina from the *current* stamina and collapse it.
  getStatValue(statName) {
    const fromStats = this.baseStats ? this.baseStats[statName] : undefined
    let base = typeof fromStats === 'number' ? fromStats : (this[statName] || 0)
    const charmEffects = this.getCharmEffects()
    if (charmEffects && charmEffects[statName]) {
      base += charmEffects[statName]
    }
    return base
  }

  // Returns a plain object of accumulated charm effects, e.g.
  // { strength: 2, skill: 2, critChance: 0.05, damageBonus: 0.18 }
  // Capacity including hero/socket charm bonuses (e.g. Backpack Charm +7).
  // Slot math must use this instead of the raw this.capacity field.
  getEffectiveCapacity() {
    return this.getStatValue('capacity') || 3
  }

  getCharmEffects() {
    if (this._charmEffects) return this._charmEffects
    const effects = {}
    for (const charm of this.getEquippedCharms()) {
      this.applyCharmEffect(effects, charm.effect)
    }
    for (const charm of this.getEquippedSocketCharms()) {
      this.applyCharmEffect(effects, charm.effect)
    }
    this._charmEffects = effects
    return effects
  }

  applyCharmEffect(effects, effect) {
    if (!effect || effect.value === undefined) return
    if (Array.isArray(effect.stats)) {
      for (const stat of effect.stats) {
        effects[stat] = (effects[stat] || 0) + effect.value
      }
    } else if (effect.stat) {
      effects[effect.stat] = (effects[effect.stat] || 0) + effect.value
    }
  }

  // ---------- Conditional hero charm unlocks ----------

  unlockHeroCharm(charmId) {
    if (!Array.isArray(this.loadout.unlockedHeroCharmIds)) {
      this.loadout.unlockedHeroCharmIds = getDefaultUnlockedHeroCharmIds()
    }
    if (!this.loadout.unlockedHeroCharmIds.includes(charmId)) {
      this.loadout.unlockedHeroCharmIds.push(charmId)
      this.saveLoadout()
      return true
    }
    return false
  }

  unlockCharmsForBossReached() {
    this.unlockHeroCharm('ancient_void_charm')
  }

  unlockCharmsForBossDefeated() {
    this.loadout.bossesDefeated = (this.loadout.bossesDefeated || 0) + 1
    this.unlockHeroCharm('abyss_charm')
    if (this.loadout.bossesDefeated >= 2) {
      this.unlockHeroCharm('backpack_charm')
    }
    this.saveLoadout()
  }

  unlockCharmsForColumnReached(columnIndex) {
    if (columnIndex >= 5) {
      this.unlockHeroCharm('charm_of_the_sword')
    }
    if (columnIndex >= 7) {
      this.unlockHeroCharm('wind_charm')
    }
  }

  // ---------- Inventory & Gold ----------

  addGold(amount) {
    this.loadout.gold = Math.max(0, (this.loadout.gold || 0) + Math.floor(amount))
    this.saveLoadout()
  }

  addItem(itemId, count = 1) {
    if (!this.loadout.inventory) this.loadout.inventory = {}
    this.loadout.inventory[itemId] = (this.loadout.inventory[itemId] || 0) + count
    this.saveLoadout()
  }

  hasItem(itemId) {
    return (this.loadout.inventory?.[itemId] || 0) > 0
  }

  consumeItem(itemId, count = 1) {
    if (!this.hasItem(itemId)) return false
    this.loadout.inventory[itemId] -= count
    if (this.loadout.inventory[itemId] <= 0) {
      delete this.loadout.inventory[itemId]
    }
    this.saveLoadout()
    return true
  }

  /**
   * Consume one use of an equipped item. Infinite items are not consumed.
   * If the inventory count drops to zero, the item is automatically removed
   * from the active item list.
   */
  useEquippedItem(itemId) {
    const item = ITEMS.find(i => i.id === itemId)
    if (item?.infinite) return { consumed: false, remaining: Infinity }
    if (!this.consumeItem(itemId, 1)) return { consumed: false, remaining: 0 }
    const remaining = this.loadout.inventory[itemId] || 0
    if (remaining <= 0) {
      this.loadout.activeItemIds = this.loadout.activeItemIds.filter(id => id !== itemId)
    }
    this.saveLoadout()
    return { consumed: true, remaining }
  }

  addCharm(charmId) {
    const charm = getCharmById(charmId)
    if (!charm) return false

    if (!this.loadout.ownedCharmIds) this.loadout.ownedCharmIds = []
    if (!this.loadout.ownedCharmIds.includes(charmId)) {
      this.loadout.ownedCharmIds.push(charmId)
    }

    let equipped = false
    if (charm.type === 'hero' &&
        !this.loadout.heroCharmIds.includes(charmId) &&
        this.loadout.heroCharmIds.length < this.getHeroCharmSlots()) {
      this.loadout.heroCharmIds.push(charmId)
      equipped = true
    } else if (charm.type === 'weapon' &&
               !this.loadout.weaponCharmIds.includes(charmId) &&
               this.loadout.weaponCharmIds.length < this.getWeaponCharmSlots()) {
      this.loadout.weaponCharmIds.push(charmId)
      equipped = true
    } else if (charm.type === 'shield' &&
               !this.loadout.shieldCharmIds.includes(charmId) &&
               this.loadout.shieldCharmIds.length < this.getShieldCharmSlots()) {
      this.loadout.shieldCharmIds.push(charmId)
      equipped = true
    }

    if (equipped) {
      this._charmEffects = null
      this.recalcMaxHp()
      this.recalcMaxStamina()
      this.refreshActions()
    }
    this.saveLoadout()
    return { owned: true, equipped }
  }

  addSocketCharm(charmId) {
    const charm = getSocketCharmById(charmId)
    if (!charm) return false

    if (!this.loadout.ownedSocketCharmIds) this.loadout.ownedSocketCharmIds = []
    if (!this.loadout.ownedSocketCharmIds.includes(charmId)) {
      this.loadout.ownedSocketCharmIds.push(charmId)
    }
    this.saveLoadout()
    return true
  }

  // ---------- Equipment Upgrades ----------

  upgradeWeapon() {
    return this.upgradeEquipment(this.weapon, 'baseDamage')
  }

  upgradeShield() {
    return this.upgradeEquipment(this.shield, 'baseDefense')
  }

  upgradeEquipment(item, baseStatKey) {
    if (!item) return { ok: false, reason: 'No equipment.' }
    if (item.level >= item.maxLevel) return { ok: false, reason: 'Already at max level.' }

    const cost = getUpgradeCost(item.level)
    if ((this.loadout.gold || 0) < cost) {
      return { ok: false, reason: `Need ${cost} gold.` }
    }

    this.loadout.gold -= cost
    item.level += 1

    if (baseStatKey === 'baseDamage') {
      item.baseDamage += 2
    } else if (baseStatKey === 'baseDefense') {
      item.baseDefense += 1
    }

    // Base scaling is now derived from scalingSchedule at runtime, so no
    // per-grade mutation is needed here.

    this.saveLoadout()
    return { ok: true, cost, level: item.level, maxLevel: item.maxLevel }
  }

  equipSocketCharm(equipment, slotIndex, charmId) {
    if (!equipment) return { ok: false, reason: 'No equipment.' }
    const maxSlots = equipment === this.weapon ? this.getWeaponCharmSlots() : this.getShieldCharmSlots()
    if (slotIndex < 0 || slotIndex >= maxSlots) {
      return { ok: false, reason: 'Socket not unlocked yet.' }
    }
    if (charmId) {
      const charm = getSocketCharmById(charmId)
      if (!charm) return { ok: false, reason: 'Unknown charm.' }
      const type = equipment === this.weapon ? 'primary_weapon' : equipment === this.shield ? 'secondary_weapon' : null
      if (charm.equipmentType !== type) {
        return { ok: false, reason: 'Charm does not fit this equipment.' }
      }
    }
    if (!equipment.socketCharmIds) equipment.socketCharmIds = [null, null, null, null]
    equipment.socketCharmIds[slotIndex] = charmId || null
    this._charmEffects = null
    this.saveLoadout()
    return { ok: true }
  }

  unequipSocketCharm(equipment, slotIndex) {
    return this.equipSocketCharm(equipment, slotIndex, null)
  }

  getSocketCharmInSlot(equipment, slotIndex) {
    const id = equipment?.socketCharmIds?.[slotIndex]
    return id ? getSocketCharmById(id) : null
  }

  getEquipmentScaling(equipment) {
    return getEffectiveScaling(equipment)
  }

  hasSocketCharmEquipped(charmId) {
    const weaponIds = this.weapon?.socketCharmIds || []
    const shieldIds = this.shield?.socketCharmIds || []
    return [...weaponIds, ...shieldIds].filter(Boolean).includes(charmId)
  }

  getSocketCharmFamily(equipmentType) {
    const normalized = equipmentType === 'shield' || equipmentType === 'secondary_weapon'
      ? 'secondary_weapon'
      : 'primary_weapon'
    const equipment = normalized === 'secondary_weapon' ? this.shield : this.weapon
    const charmId = equipment?.socketCharmIds?.[0]
    return charmId ? getSocketCharmById(charmId)?.abilityFamily || null : null
  }

  getEquippedSocketCharmFamilies() {
    const families = []
    const weaponFamily = this.getSocketCharmFamily('weapon')
    if (weaponFamily) families.push(weaponFamily)
    const shieldFamily = this.getSocketCharmFamily('shield')
    if (shieldFamily) families.push(shieldFamily)
    return families
  }

  // ---------- Ability Learning ----------

  addToSelectedPool(actionId) {
    if (actionId === 'use_item') {
      if (!this.loadout.selectedActionIds.includes('use_item')) {
        this.loadout.selectedActionIds.push('use_item')
      }
      return
    }
    if (!this.loadout.selectedActionIds.includes(actionId)) {
      this.loadout.selectedActionIds.push(actionId)
    }
  }

  hasAbility(actionId) {
    if (actionId === 'use_item') return true
    return (this.loadout.knownActionIds || []).includes(actionId)
  }

  countCombatAbilities() {
    return (this.loadout.knownActionIds || []).length
  }

  addToBattlePool(actionId) {
    if (actionId === 'use_item') return { ok: true }
    if (!this.hasAbility(actionId)) return { ok: false, reason: 'Ability not known.' }
    if (this.loadout.selectedActionIds.includes(actionId)) return { ok: true }

    const maxBattle = getMaxBattlePoolActions(this.getEffectiveCapacity())
    const combatSelected = this.loadout.selectedActionIds.filter(id => id !== 'use_item')
    if (combatSelected.length >= maxBattle) {
      return { ok: false, reason: 'Battle pool is full.' }
    }

    this.loadout.selectedActionIds.push(actionId)
    this.refreshActions()
    this.saveLoadout()
    return { ok: true }
  }

  removeFromBattlePool(actionId) {
    if (actionId === 'use_item') return { ok: false, reason: 'Cannot remove Use Item.' }
    const selIdx = this.loadout.selectedActionIds.indexOf(actionId)
    if (selIdx >= 0) this.loadout.selectedActionIds.splice(selIdx, 1)
    const activeIdx = this.loadout.activeActionIds.indexOf(actionId)
    if (activeIdx >= 0) this.loadout.activeActionIds.splice(activeIdx, 1)
    this.refreshActions()
    this.saveLoadout()
    return { ok: true }
  }

  learnAbility(actionId) {
    if (actionId === 'use_item') return { ok: true, added: false }
    if (!this.loadout.knownActionIds) this.loadout.knownActionIds = []

    const action = ALL_ACTIONS.find(a => a.id === actionId)
    const isKnown = this.loadout.knownActionIds.includes(actionId)

    if (isKnown) {
      this.refreshActions()
      this.saveLoadout()
      return { ok: true, added: false, action }
    }

    const maxOverall = getMaxOverallAbilities(this.getEffectiveCapacity())
    if (this.loadout.knownActionIds.length >= maxOverall) {
      return { ok: false, reason: 'Overall ability cap reached.' }
    }

    this.loadout.knownActionIds.push(actionId)

    // Auto-add to battle pool if there is room
    const maxBattle = getMaxBattlePoolActions(this.getEffectiveCapacity())
    const combatSelected = this.loadout.selectedActionIds.filter(id => id !== 'use_item')
    if (combatSelected.length < maxBattle) {
      this.addToSelectedPool(actionId)
    }

    // Auto-equip into a free active slot if one is available (D10: learned
    // abilities are permanent for the run; stamina is the only use limiter).
    const maxActive = getMaxActiveActions(this.getEffectiveCapacity()) + (this.loadout.activeSlotBonus || 0)
    const combatActive = this.loadout.activeActionIds.filter(id => id !== 'use_item')
    if (combatActive.length < maxActive && !this.loadout.activeActionIds.includes(actionId)) {
      this.loadout.activeActionIds.push(actionId)
    }

    this.refreshActions()
    this.saveLoadout()
    return { ok: true, added: true, action }
  }

  replaceAbility(oldActionId, newActionId) {
    const knownIdx = this.loadout.knownActionIds.indexOf(oldActionId)
    if (knownIdx >= 0) {
      this.loadout.knownActionIds[knownIdx] = newActionId
    } else if (!this.loadout.knownActionIds.includes(newActionId)) {
      this.loadout.knownActionIds.push(newActionId)
    }

    const selIdx = this.loadout.selectedActionIds.indexOf(oldActionId)
    if (selIdx >= 0) {
      this.loadout.selectedActionIds[selIdx] = newActionId
    }

    const activeIdx = this.loadout.activeActionIds.indexOf(oldActionId)
    if (activeIdx >= 0) {
      this.loadout.activeActionIds[activeIdx] = newActionId
    }
    this.refreshActions()
    this.saveLoadout()
  }

  /**
   * Permanently forget an ability for this run: removes it from the known /
   * selected / active lists and purges every run upgrade bound to it
   * (modifiers, kanji attunements, and its unlock card so it can reappear in
   * rewards). Kanji tier progress for the ability is cleared too.
   * Returns { ok, removedUpgrades } or { ok: false, reason }.
   */
  forgetAbility(actionId) {
    if (actionId === 'use_item') return { ok: false, reason: 'Use Item cannot be forgotten.' }
    if (!this.hasAbility(actionId)) return { ok: false, reason: 'Ability not known.' }

    const action = ALL_ACTIONS.find(a => a.id === actionId)
    // Guard: forgetting must never leave the player without an attack.
    const remaining = (this.loadout.knownActionIds || []).filter(id => id !== actionId)
    const hasOtherAttack = remaining.some(id => ALL_ACTIONS.find(a => a.id === id)?.type === 'attack')
    if (action?.type === 'attack' && !hasOtherAttack) {
      return { ok: false, reason: 'You must know at least one attack ability.' }
    }

    const before = (this.loadout.runUpgrades || []).length
    this.loadout.runUpgrades = (this.loadout.runUpgrades || [])
      .filter(u => u.effect?.abilityId !== actionId && !(u.type === 'unlock_ability' && u.effect?.abilityId === actionId))
    const removedUpgrades = before - this.loadout.runUpgrades.length

    this.loadout.knownActionIds = remaining
    this.loadout.selectedActionIds = (this.loadout.selectedActionIds || []).filter(id => id !== actionId)
    this.loadout.activeActionIds = (this.loadout.activeActionIds || []).filter(id => id !== actionId)
    if (this.loadout.kanjiTiers) delete this.loadout.kanjiTiers[actionId]

    this.refreshActions()
    this.saveLoadout()
    return { ok: true, removedUpgrades, action }
  }

  // ---------- Map / Rogue-like State ----------

  // A run's content seed: same seed replays the same maps, enemies, offers
  // and drops. Daily runs derive the seed from the date so every attempt on
  // the same day sees the same content.
  ensureRunSeed() {
    if (typeof this.loadout.runSeed !== 'number') {
      this.loadout.runSeed = newRunSeed()
    }
    seedRunRng(this.loadout.runSeed)
    if (typeof this.loadout.rngState === 'number') {
      setRunRngCounter(this.loadout.rngState)
      this.loadout.rngState = undefined
    }
  }

  // Replace the run seed (custom/replay seeds from the hero-select screen).
  setRunSeed(seed) {
    this.loadout.runSeed = (seed >>> 0) || 1
    seedRunRng(this.loadout.runSeed)
    this.saveLoadout()
  }

  // Generate a map through the run RNG. The pre-generation stream position is
  // stored on the map (rngAnchor) so restartMap can reproduce the exact same
  // map by rewinding the stream first.
  createSeededMap(mapIndex, { reproducing = false } = {}) {
    this.ensureRunSeed()
    const ms = this.loadout.mapState
    const existing = ms.maps[mapIndex]
    if (reproducing && existing && typeof existing.rngAnchor === 'number') {
      setRunRngCounter(existing.rngAnchor)
    }
    const anchor = getRunRngCounter()
    const map = generateMap(mapIndex)
    map.rngAnchor = anchor
    ms.maps[mapIndex] = map
    return map
  }

  ensureMapState() {
    if (!this.loadout.mapState) {
      this.loadout.mapState = { currentMapIndex: 0, currentTileId: null, maps: [] }
    }
    const ms = this.loadout.mapState
    if (!ms.maps[ms.currentMapIndex]) {
      this.createSeededMap(ms.currentMapIndex)
    }
    // Backfill any new tile image fields added after the map was first
    // generated, so older saves pick them up without a full reset.
    const map = ms.maps[ms.currentMapIndex]
    const definition = getMapDefinition(map.index)
    const tileImages = definition.tileImages || {}
    const typeToField = {
      battle: 'battleTileImage',
      mini_boss: 'miniBossTileImage',
      boss: 'bossTileImage',
      chest: 'chestTileImage',
      shop: 'shopTileImage',
      memory: 'memoryTileImage',
      short_cascade: 'cascadeTileImage',
      rest_camp: 'restTileImage',
    }
    for (const [type, field] of Object.entries(typeToField)) {
      const image = tileImages[type]?.image
      if (image && !map[field]) {
        map[field] = image
      }
    }

    if (!ms.currentTileId) {
      ms.currentTileId = map.columns[0][0].id
    }
    this.saveLoadout()
    return this.loadout.mapState
  }

  setCurrentMap(map) {
    if (!this.loadout.mapState) {
      this.loadout.mapState = { currentMapIndex: 0, currentTileId: null, maps: [] }
    }
    this.loadout.mapState.currentMapIndex = map.index
    this.loadout.mapState.maps[map.index] = map
    this.loadout.mapState.currentTileId = map.columns[0][0].id
    this.saveLoadout()
  }

  getCurrentMap() {
    if (!this.loadout.mapState) return null
    return this.loadout.mapState.maps[this.loadout.mapState.currentMapIndex] || null
  }

  getCurrentTileId() {
    return this.loadout.mapState?.currentTileId || null
  }

  completeTile(tileId) {
    const map = this.getCurrentMap()
    if (!map) return
    const tile = map.columns.flat().find(t => t.id === tileId)
    if (tile) tile.completed = true

    // Keep the cursor on the completed tile. The outgoing connections of the
    // current (finished) tile are the valid choices, so the map must stay here
    // until the player picks the next branch. This also makes the call
    // idempotent when multiple scenes call it for the same tile.
    if (this.loadout.mapState.currentTileId === tileId) {
      this.loadout.mapState.currentTileId = tileId
    }
    this.saveLoadout()
  }

  advanceMap() {
    const ms = this.loadout.mapState
    if (!ms) return
    ms.currentMapIndex = (ms.currentMapIndex + 1) % MAP_DEFINITIONS.length
    const map = this.createSeededMap(ms.currentMapIndex)
    ms.currentTileId = map.columns[0][0].id
    this.saveLoadout()
  }

  restartMap() {
    const ms = this.loadout.mapState
    if (!ms) return
    const map = this.createSeededMap(ms.currentMapIndex, { reproducing: true })
    ms.currentTileId = map.columns[0][0].id
    this.saveLoadout()
  }

  resetToFreshHero(winner = null) {
    // Persist any words learned during the run before wiping run-scoped state.
    this.persistRunProgress(winner)
    clearRunRng()

    const starterActionIds = [
      'forward_slash', 'setup_defence', 'shield_parry', 'use_item',
    ]

    // Preserve meta-progression.
    const meta = {
      ouroScales: this.loadout?.ouroScales ?? this.loadout?.gameTokens ?? this.level,
      savedSiteLevel: this.loadout?.savedSiteLevel ?? this.level,
      ouroSource: this.loadout?.ouroSource ?? this.loadout?.rareGameTokens ?? 0,
      ouroEssence: this.loadout?.ouroEssence ?? 0,
      startingOuroEssenceForRun: this.loadout?.startingOuroEssenceForRun ?? 0,
      dailyRunActive: this.loadout?.dailyRunActive ?? false,
      ngPlusLevel: 0,
      startingGoldBonus: this.loadout?.startingGoldBonus ?? 0,
      startingPotionBonus: Math.min(4, this.loadout?.startingPotionBonus ?? 0),
      lifetimeNormalEnemiesDefeated: this.loadout?.lifetimeNormalEnemiesDefeated ?? 0,
      lifetimeMiniBossesDefeated: this.loadout?.lifetimeMiniBossesDefeated ?? 0,
      bossesDefeated: this.loadout?.bossesDefeated ?? 0,
      unlockedSocketCharmIds: this.loadout?.unlockedSocketCharmIds ?? getDefaultUnlockedSocketCharmIds(),
      unlockedHeroCharmIds: this.loadout?.unlockedHeroCharmIds ?? getDefaultUnlockedHeroCharmIds(),
      unlockedAbilityIds: this.loadout?.unlockedAbilityIds ?? getDefaultUnlockedAbilityIds(),
      permanentWeaponLevel: this.loadout?.permanentWeaponLevel ?? 0,
      permanentShieldLevel: this.loadout?.permanentShieldLevel ?? 0,
      // Roll refill model: home-shop purchases are permanent meta and the
      // inventory refills to that baseline every run; gold-bought rolls are
      // one-shot and do not refill.
      purchasedRolls: this.loadout?.purchasedRolls || { common: 0, uncommon: 0, rare: 0, epic: 0 },
      rollInventory: { ...(this.loadout?.purchasedRolls || { common: 0, uncommon: 0, rare: 0, epic: 0 }) },
      // Charms purchased with Ouro Essence (meta currency) persist across
      // runs; in-run gold purchases stay run-scoped.
      permanentCharmIds: this.loadout?.permanentCharmIds ?? [],
      permanentSocketCharmIds: this.loadout?.permanentSocketCharmIds ?? [],
      kanjiChallengeMode: this.loadout?.kanjiChallengeMode ?? 'default',
      freeKanjiLevels: this.loadout?.freeKanjiLevels ?? [5],
    }

    // Run-scoped being-learned words are reset after persistence.
    meta.beingLearnedWords = []

    const previousLevel = meta.savedSiteLevel || this.level
    const levelDiff = Math.max(0, this.level - previousLevel)
    if (levelDiff > 0) {
      meta.ouroScales += levelDiff
      meta.savedSiteLevel = this.level
    }

    this.loadout = {
      class: 'warrior',
      ...meta,
      // Run-scoped state is reset below.
      activeItemIds: [],
      heroCharmIds: [],
      weaponCharmIds: [],
      shieldCharmIds: [],
      knownActionIds: starterActionIds.filter(id => id !== 'use_item'),
      selectedActionIds: [...starterActionIds],
      activeActionIds: ['forward_slash', 'setup_defence', 'shield_parry', 'use_item'],
      // Roguelike upgrade system run-state (wiped every run).
      runUpgrades: [],
      staminaFlatBonus: 0,
      activeSlotBonus: 0,
      weaponProfileOverride: null,
      shieldProfileOverride: null,
      kanjiTiers: {},
      gold: meta.startingGoldBonus || 0,
      inventory: {},
      ownedCharmIds: [...(meta.permanentCharmIds || [])],
      ownedSocketCharmIds: [...(meta.permanentSocketCharmIds || [])],
      mapState: null,
      mapVersion: MAP_VERSION,
      foughtEnemyIds: [],
      freeKanjiRunPools: null,
      weapon: createDefaultWeapon(meta.permanentWeaponLevel),
      shield: createDefaultShield(meta.permanentShieldLevel),
    }

    this.weapon = this.loadout.weapon
    this.shield = this.loadout.shield

    this.activeActionIds = this.loadout.activeActionIds

    this.baseStats = { ...this.startingBaseStats }
    for (const stat of Object.keys(this.baseStats)) {
      this[stat] = this.baseStats[stat]
    }
    this.recalcMaxHp()
    this.hp = this.maxHp
    this.recalcMaxStamina()
    this.stamina = this.maxStamina

    this.buffs = []
    this.activeKanjiBonus = 0
    this.activeShieldBonus = 0
    this.activeKanjiTierMult = 1
    this.readiness = 0
    this.reactionMultiplier = 1
    this.lastReactionCorrect = false
    this.itemEffectModifier = 0
    this.parryCharges = []
    this.parryKanjiQuality = null
    this.potionUsesLeft = 3 + (meta.startingPotionBonus || 0)
    this._charmEffects = null
    this.clearAllAbilityInfusions()

    this.clearKanjiBonus()
    this.clearShieldBonus()
    this.refreshActions()
    this.saveLoadout()

    // Snapshot essence at the start of the next run so we can compute
    // how much was earned when the run ends.
    this.loadout.startingOuroEssenceForRun = this.loadout.ouroEssence || 0

    // Mark whether this run was started as a daily challenge so we don't
    // auto-abandon it on page reload.
    this.loadout.dailyRunActive = Boolean(window.gameData?.dailyChallengeMode)
  }

  hardReset() {
    this.loadout = {
      ...this.loadout,
      ouroScales: this.level,
      savedSiteLevel: this.level,
      ouroSource: 0,
      ouroEssence: 0,
      startingOuroEssenceForRun: 0,
      dailyRunActive: false,
      startingGoldBonus: 0,
      startingPotionBonus: 0,
      lifetimeNormalEnemiesDefeated: 0,
      lifetimeMiniBossesDefeated: 0,
      bossesDefeated: 0,
      unlockedSocketCharmIds: getDefaultUnlockedSocketCharmIds(),
      unlockedHeroCharmIds: getDefaultUnlockedHeroCharmIds(),
      unlockedAbilityIds: getDefaultUnlockedAbilityIds(),
      permanentWeaponLevel: 0,
      permanentShieldLevel: 0,
    }
    this.resetToFreshHero()
  }

  endRun(victory = true) {
    if (victory) {
      this.grantEndRunMetaRewards()
    }
    this.loadout.ngPlusLevel = 0
    this.resetToFreshHero(victory ? 'player' : 'enemy')
  }

  addOuroScales(amount) {
    this.loadout.ouroScales = (this.loadout.ouroScales || 0) + amount
    this.saveLoadout()
  }

  spendOuroScales(amount) {
    if ((this.loadout.ouroScales || 0) < amount) return false
    this.loadout.ouroScales -= amount
    this.saveLoadout()
    return true
  }

  addOuroSource(amount) {
    this.loadout.ouroSource = (this.loadout.ouroSource || 0) + amount
    this.saveLoadout()
  }

  spendOuroSource(amount) {
    if ((this.loadout.ouroSource || 0) < amount) return false
    this.loadout.ouroSource -= amount
    this.saveLoadout()
    return true
  }

  addOuroEssence(amount) {
    const actual = amount || 0
    this.loadout.ouroEssence = Math.max(0, (this.loadout.ouroEssence || 0) + actual)
    this.saveLoadout()
    return actual
  }

  spendOuroEssence(amount) {
    if ((this.loadout.ouroEssence || 0) < amount) return false
    this.loadout.ouroEssence -= amount
    this.saveLoadout()
    return true
  }

  // ---------- Vocabulary / Event Words ----------

  getCandidateEventWords(maxCount = 4) {
    const knownIds = new Set((this.wordList || []).map(w => w.id || w.word))
    const knownWords = new Set((this.wordList || []).map(w => w.word).filter(Boolean))
    const beingLearnedIds = new Set((this.loadout.beingLearnedWords || []).map(w => w.id || w.word))

    const candidates = (this.vocabulary || [])
      .filter(w => {
        const key = w.id || w.word
        // Match by id AND by text: the known list is text-only while
        // vocabulary entries carry numeric ids, so an id-only check
        // would never exclude anything.
        return key &&
          !knownIds.has(key) && !knownWords.has(w.word) &&
          !beingLearnedIds.has(w.id) && !beingLearnedIds.has(w.word)
      })
      .slice(0, maxCount)

    return candidates
  }

  addBeingLearnedWord(word) {
    if (!word || !word.id) return false
    if (!Array.isArray(this.loadout.beingLearnedWords)) {
      this.loadout.beingLearnedWords = []
    }
    if (this.loadout.beingLearnedWords.some(w => w.id === word.id)) return false
    this.loadout.beingLearnedWords.push(word)
    this.saveLoadout()
    return true
  }

  getBeingLearnedWords() {
    return this.loadout.beingLearnedWords || []
  }

  getChallengeWordList() {
    return [...(this.wordList || []), ...(this.loadout.beingLearnedWords || [])]
  }

  persistRunProgress(winner = null) {
    // Don't report a "run end" when we are just initializing a fresh hero
    // before any map has been generated.
    if (!this.loadout?.mapState) return

    const learnedWordIds = (this.loadout.beingLearnedWords || [])
      .map(w => w.id)
      .filter(Boolean)

    const startingEssence = this.loadout.startingOuroEssenceForRun || 0
    const currentEssence = this.loadout.ouroEssence || 0
    const earnedOuroEssence = Math.max(0, currentEssence - startingEssence)

    sendRunResult({
      winner,
      learned_word_ids: learnedWordIds,
      focus_kanji: this.loadout.focusKanji || null,
      daily_challenge_mode: Boolean(window.gameData?.dailyChallengeMode),
      earned_ouro_essence: earnedOuroEssence,
      timestamp: new Date().toISOString(),
    })
  }

  // ---------- New Game+ ----------

  getNgPlusMultiplier() {
    return Math.pow(1.5, this.loadout?.ngPlusLevel || 0)
  }

  applyNgPlusMultiplier(value) {
    const mult = this.getNgPlusMultiplier()
    return Math.ceil((value || 0) * mult)
  }

  getNgPlusCost() {
    const level = this.loadout?.ngPlusLevel || 0
    return {
      essence: 10 * Math.pow(2, level),
      scales: 1 * Math.pow(2, level),
    }
  }

  resetMapState() {
    this.loadout.mapState = null
    this.loadout.mapVersion = MAP_VERSION
    this.saveLoadout()
  }

  enterNgPlus() {
    this.loadout.ngPlusLevel = (this.loadout.ngPlusLevel || 0) + 1
    this.resetMapState()

    // Fully restore the hero and clear any per-battle state before the next run.
    this.hp = this.maxHp
    this.stamina = this.maxStamina
    this.buffs = []
    this.clearActiveEffects()
    this.resetStanceMultipliers()
    this.resetDashBonus()
    this.resetTurnMissChance()
    this.resetBerserkLifesteal()
    this.clearAllAbilityInfusions()
    this.potionUsesLeft = 3 + (this.loadout.startingPotionBonus || 0)

    this.saveLoadout()
  }

  grantEndRunMetaRewards() {
    const mult = this.getNgPlusMultiplier()
    this.loadout.ouroScales = (this.loadout.ouroScales || 0) + this.applyNgPlusMultiplier(1)
    if (Math.random() < Math.min(1, 0.05 * mult)) {
      this.loadout.ouroSource = (this.loadout.ouroSource || 0) + this.applyNgPlusMultiplier(1)
    }
    this.unlockCharmsForBossDefeated()
    this.unlockNextLockedItems()
    this.saveLoadout()
  }

  // ---------- Rolls (meta progression; see docs/PLAN-roguelike-implementation.md) ----------

  // Buy a roll with the calling site's currency ('scales' or 'gold').
  buyRoll(tier, currency = 'scales') {
    if (!ROLL_TIERS.includes(tier)) return { ok: false, reason: 'Unknown roll tier.' }
    const price = ROLL_PRICES[currency]?.[tier]
    if (price == null) return { ok: false, reason: 'Unknown currency.' }

    let spent = false
    if (currency === 'gold') {
      if ((this.loadout.gold || 0) < price) return { ok: false, reason: `Need ${price} gold.` }
      this.loadout.gold -= price
      spent = true
    } else {
      spent = this.spendOuroScales(price)
      if (!spent) return { ok: false, reason: `Need ${price} scales.` }
    }

    if (!this.loadout.rollInventory || typeof this.loadout.rollInventory !== 'object') {
      this.loadout.rollInventory = { common: 0, uncommon: 0, rare: 0, epic: 0 }
    }
    this.loadout.rollInventory[tier] = (this.loadout.rollInventory[tier] || 0) + 1
    // Scales (home shop) purchases are permanent meta: they raise the
    // per-run refill baseline in addition to the current inventory. Gold
    // (rest camp) purchases are one-shot and stay run-scoped.
    if (currency === 'scales') {
      if (!this.loadout.purchasedRolls || typeof this.loadout.purchasedRolls !== 'object') {
        this.loadout.purchasedRolls = { common: 0, uncommon: 0, rare: 0, epic: 0 }
      }
      this.loadout.purchasedRolls[tier] = (this.loadout.purchasedRolls[tier] || 0) + 1
    }
    this.saveLoadout()
    return { ok: true, tier, price, currency }
  }

  // Trigger a roll (D12): consumes one roll from the inventory and opens its
  // card screen immediately. Returns { ok } or { ok: false, reason }.
  useRoll(tier) {
    if (!ROLL_TIERS.includes(tier)) return { ok: false, reason: 'Unknown roll tier.' }
    const inventory = this.loadout.rollInventory || { common: 0, uncommon: 0, rare: 0, epic: 0 }
    if ((inventory[tier] || 0) <= 0) return { ok: false, reason: 'No rolls of that tier in inventory.' }
    inventory[tier] -= 1
    this.saveLoadout()
    // Consumption must reach the server promptly: the server merges roll
    // counts with max, so a delayed upload from another device could
    // otherwise resurrect an already-spent roll.
    this.uploadSave()
    return { ok: true, tier }
  }

  // Tier of a battle-drop 3-card screen (revised D4): weights improve with
  // map column (0-10) and luck. Interpolation between the column anchors:
  //   col 0:  { common 70, uncommon 22, rare 7,  epic 1 }
  //   col 10: { common 25, uncommon 38, rare 28, epic 9 }
  // Luck then moves up to LUCK_SHIFT_MAX points from common/uncommon onto
  // rare/epic (scaled by luck / LUCK_SHIFT_REFERENCE).
  rollBattleRewardTier(column, luck = 0) {
    const t = Math.max(0, Math.min(1, (column || 0) / 10))
    const weights = {
      common: BATTLE_TIER_COL0.common + (BATTLE_TIER_COL10.common - BATTLE_TIER_COL0.common) * t,
      uncommon: BATTLE_TIER_COL0.uncommon + (BATTLE_TIER_COL10.uncommon - BATTLE_TIER_COL0.uncommon) * t,
      rare: BATTLE_TIER_COL0.rare + (BATTLE_TIER_COL10.rare - BATTLE_TIER_COL0.rare) * t,
      epic: BATTLE_TIER_COL0.epic + (BATTLE_TIER_COL10.epic - BATTLE_TIER_COL0.epic) * t,
    }
    const shift = Math.min(LUCK_SHIFT_MAX, Math.max(0, luck) / LUCK_SHIFT_REFERENCE * LUCK_SHIFT_MAX)
    weights.common = Math.max(0, weights.common - shift * 0.6)
    weights.uncommon = Math.max(0, weights.uncommon - shift * 0.4)
    weights.rare += shift * 0.6
    weights.epic += shift * 0.4

    let total = 0
    for (const tier of ROLL_TIERS) total += weights[tier]
    let roll = runRandom() * total
    for (const tier of ROLL_TIERS) {
      roll -= weights[tier]
      if (roll < 0) return tier
    }
    return 'common'
  }

  rollNormalBattleEssence() {
    this.loadout.lifetimeNormalEnemiesDefeated = (this.loadout.lifetimeNormalEnemiesDefeated || 0) + 1
    const roll = runRandom()
    let gained = 0
    if (roll < 0.20) {
      gained = 0
    } else if (roll < 0.70) {
      gained = 2
    } else {
      gained = 4
    }
    if (gained > 0) return this.addOuroEssence(this.applyNgPlusMultiplier(gained))
    return 0
  }

  rollMiniBossEssence() {
    this.loadout.lifetimeMiniBossesDefeated = (this.loadout.lifetimeMiniBossesDefeated || 0) + 1
    const roll = runRandom()
    let gained = 1
    if (roll < 0.20) {
      gained = 8
    } else if (roll < 0.70) {
      gained = 4
    } else if (roll < 0.90) {
      gained = 2
    }
    return this.addOuroEssence(this.applyNgPlusMultiplier(gained))
  }

  rollMapBossEssence(level) {
    let gained = 0
    if (level === 1) {
      const roll = runRandom()
      if (roll < 0.30) {
        gained = 6
      } else if (roll < 0.80) {
        gained = 8
      } else {
        gained = 10
      }
    }
    if (gained > 0) return this.addOuroEssence(this.applyNgPlusMultiplier(gained))
    return 0
  }

  unlockNextLockedItems() {
    this.unlockNextInCategory('socketCharms', 'unlockedSocketCharmIds', ALL_SOCKET_CHARMS)
    this.unlockNextInCategory('heroCharms', 'unlockedHeroCharmIds', CHARMS.filter(c => c.type === CHARM_TYPES.HERO))
    this.unlockNextInCategory('abilities', 'unlockedAbilityIds', ALL_ACTIONS.filter(a => a.id !== 'use_item'))
  }

  unlockNextInCategory(category, loadoutKey, fullPool) {
    const lockedList = metaUnlocks[category]?.locked || []
    const unlocked = new Set(this.loadout[loadoutKey] || [])
    const fullIds = new Set(fullPool.map(item => item.id))

    for (const entry of lockedList) {
      const id = typeof entry === 'string' ? entry : entry.id
      if (!id || unlocked.has(id)) continue
      if (!fullIds.has(id)) continue
      unlocked.add(id)
      this.loadout[loadoutKey] = Array.from(unlocked)
      break
    }
  }
}
