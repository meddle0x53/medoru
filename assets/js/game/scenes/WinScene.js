import { GAME_CONFIG, COLORS, FONTS } from '../config.js'
import { ALL_ACTIONS, getActionTypeColor, getAbilityRarityColor, getMaxOverallAbilities, getMaxBattlePoolActions } from '../data/actions.js'
import { ITEMS } from '../data/items.js'
import { getCharmById } from '../data/charms.js'
import { rollEnemyDrops } from '../data/enemies/index.js'
import { getRewardPool, pickRewardAbilities, pickUpgradeOffers, ABILITY_KNOWN_THRESHOLD } from '../data/abilityRewards.js'
import { apply } from '../systems/UpgradeEngine.js'
import WinChallengeSystem from '../systems/WinChallengeSystem.js'
import { getKnowledgeEffects } from '../systems/UpgradeGenerator.js'
import AbilityTooltip from '../ui/AbilityTooltip.js'
import { setupHighDPIWorld } from '../highDpi.js'
import { runRandom } from '../systems/RunRng.js'

export default class WinScene extends Phaser.Scene {
  constructor() {
    super({ key: 'WinScene' })
  }

  create() {
    setupHighDPIWorld(this)
    const data = this.scene.settings.data || {}
    this.player = data.player
    this.enemy = data.enemy
    this.tile = data.tile || null
    this.monster = this.enemy?.definition || null

    this.challengeSystem = null
    this.replaceDialog = null
    this.mapIndex = data.mapIndex ?? 0
    this.abilityTooltip = new AbilityTooltip(this)
    this.abilitySelected = false
    this.selectedAbilityAction = null
    this.bonusAbilityPending = false

    // Calculate base rewards (stat points are gone — gamble scales gold/essence only, D1)
    this.baseGold = Math.round((this.monster?.baseGold || 5) * (1 + (this.player.getStatValue('luck') || 0) / 200))
    this.goldReward = this.player.applyNgPlusMultiplier(this.baseGold)

    this.challengePlayed = false
    this.challengeMultiplier = 1
    this.essenceGained = data.essenceGained || 0

    // Roll drops immediately
    this.drops = rollEnemyDrops(this.enemy, this.player.loadout.class || 'warrior', this.player.getNgPlusMultiplier())
    this.applyDrops()

    // Pick ability rewards
    this.rewardAbilities = this.generateAbilityRewards()

    this.createBackground()
    this.createVictoryHeader()
    this.createRewardSummary()
    this.abilityRewardsContainer = this.add.container(0, 0)
    this.createAbilityRewards()
    this.createDropsSection()
    this.createChallengeSection()
    this.createContinueButton()
  }

  shutdown() {
    if (this.challengeSystem) {
      this.challengeSystem.destroy()
      this.challengeSystem = null
    }
    this.closeReplaceDialog()
  }

  // ---------- Reward generation ----------

  generateAbilityRewards() {
    const count = this.player.applyNgPlusMultiplier(3 + (runRandom() * 100 < (this.player.getStatValue('luck') || 0) ? 1 : 0))
    const n = Math.min(count, 6)
    // Build-deepening phase: at ABILITY_KNOWN_THRESHOLD+ known abilities, wins
    // offer upgrade cards (all types) instead of new abilities. Ability mode
    // returns string ids; upgrade mode returns card objects.
    this.rewardMode = ((this.player.loadout.knownActionIds || []).length >= ABILITY_KNOWN_THRESHOLD) ? 'upgrades' : 'abilities'
    if (this.rewardMode === 'upgrades') return pickUpgradeOffers(this.player, n)
    const pool = getRewardPool(this.player)
    return pickRewardAbilities(pool, n, this.player.loadout.knownActionIds || [], this.tile)
  }

  applyDrops() {
    for (const drop of this.drops) {
      if (drop.type === 'item') {
        this.player.addItem(drop.id, 1)
      } else if (drop.type === 'charm') {
        this.addCharmDrop(drop.id)
      }
    }
  }

  addCharmDrop(charmId) {
    this.player.addCharm(charmId)
  }

  // ---------- UI creation ----------

  createBackground() {
    this.add.rectangle(GAME_CONFIG.width / 2, GAME_CONFIG.height / 2, GAME_CONFIG.width, GAME_CONFIG.height, 0x0f1525)
  }

  createVictoryHeader() {
    this.add.text(GAME_CONFIG.width / 2, 50, 'VICTORY!', {
      ...FONTS.title,
      fontSize: '36px',
      color: '#2ecc71',
    }).setOrigin(0.5)

    const enemyName = this.enemy?.name || this.monster?.name || 'Enemy'
    this.add.text(GAME_CONFIG.width / 2, 95, `You defeated the ${enemyName}`, {
      ...FONTS.default,
      fontSize: '16px',
      color: '#ecf0f1',
    }).setOrigin(0.5)
  }

  createRewardSummary() {
    const y = 140
    const panelW = 420
    const hasEssence = this.essenceGained > 0
    const panelH = hasEssence ? 90 : 70
    const panel = this.add.rectangle(GAME_CONFIG.width / 2, y, panelW, panelH, 0x1a1a2e).setStrokeStyle(2, 0x3498db)

    const leftX = GAME_CONFIG.width / 2 - panelW / 2 + 30
    const textStyle = { ...FONTS.default, fontSize: '16px', color: '#f1c40f' }
    const iconTextStyle = { ...FONTS.default, fontSize: '12px', color: '#1a1a2e', fontStyle: 'bold' }

    const goldY = hasEssence ? y - 10 : y
    const essenceY = y + 20

    // Gold icon (gold coin with "$")
    this.add.circle(leftX, goldY, 11, 0xf1c40f).setStrokeStyle(2, 0xffffff)
    this.add.text(leftX, goldY, '$', iconTextStyle).setOrigin(0.5)
    this.goldText = this.add.text(leftX + 20, goldY, `+${this.goldReward}`, textStyle).setOrigin(0, 0.5)

    // Ouro Essence icon (real currency image)
    if (hasEssence) {
      this.essenceIcon = this.add.image(leftX, essenceY, 'ouro_essence').setDisplaySize(22, 22).setOrigin(0.5)
      this.essenceText = this.add.text(leftX + 20, essenceY, `+${this.essenceGained}`, {
        ...FONTS.default,
        fontSize: '16px',
        color: '#f1c40f',
        stroke: '#000000',
        strokeThickness: 3,
      }).setOrigin(0, 0.5)
    }
  }

  createAbilityRewards() {
    if (!this.abilityRewardsContainer) return
    this.abilityRewardsContainer.removeAll(true)

    const startY = 210

    if (this.abilitySelected) {
      this.abilityRewardsContainer.add(this.add.text(GAME_CONFIG.width / 2, startY, 'Ability reward claimed:', {
        ...FONTS.default,
        fontSize: '16px',
        color: '#3498db',
      }).setOrigin(0.5))
      const name = this.selectedAbilityName || 'Ability'
      this.abilityRewardsContainer.add(this.add.text(GAME_CONFIG.width / 2, startY + 40, name, {
        ...FONTS.default,
        fontSize: '18px',
        color: '#2ecc71',
      }).setOrigin(0.5))
      return
    }

    const headerText = this.rewardMode === 'upgrades'
      ? (this.bonusAbilityPending
        ? 'Choose an upgrade reward — you get a second one free!'
        : 'Choose an upgrade reward:')
      : (this.bonusAbilityPending
        ? 'Choose an ability reward — you get a second matching ability!'
        : 'Choose an ability reward:')
    this.abilityRewardsContainer.add(this.add.text(GAME_CONFIG.width / 2, startY, headerText, {
      ...FONTS.default,
      fontSize: '16px',
      color: '#3498db',
    }).setOrigin(0.5))

    if (this.rewardAbilities.length === 0) {
      this.abilityRewardsContainer.add(this.add.text(GAME_CONFIG.width / 2, startY + 40,
        this.rewardMode === 'upgrades' ? 'No applicable upgrades right now.' : 'No new abilities to learn.', {
        ...FONTS.default,
        fontSize: '14px',
        color: '#7f8c8d',
      }).setOrigin(0.5))
      return
    }

    const cardW = 160
    const cardH = 90
    const gap = 20
    const totalW = this.rewardAbilities.length * cardW + (this.rewardAbilities.length - 1) * gap
    const startX = (GAME_CONFIG.width - totalW) / 2 + cardW / 2

    this.rewardAbilities.forEach((entry, i) => {
      const x = startX + i * (cardW + gap)
      const y = startY + 60
      if (this.rewardMode === 'upgrades') {
        const card = this.createUpgradeOfferCard(x, y, cardW, cardH, entry)
        card.hitArea.on('pointerup', (pointer) => {
          const moveDist = Math.hypot(pointer.x - pointer.downX, pointer.y - pointer.downY)
          if (moveDist < 8) this.onUpgradeOfferSelected(entry)
        })
        this.abilityRewardsContainer.add(card.container)
      } else {
        const action = ALL_ACTIONS.find(a => a.id === entry)
        if (!action) return
        const card = this.createAbilityCard(x, y, cardW, cardH, action)
        this.abilityTooltip.attach(card.hitArea, action)
        card.hitArea.on('pointerup', (pointer) => {
          const moveDist = Math.hypot(pointer.x - pointer.downX, pointer.y - pointer.downY)
          if (card.hitArea.getData('abilityTooltipSuppressClick')) {
            card.hitArea.setData('abilityTooltipSuppressClick', false)
            return
          }
          if (moveDist < 8) this.onAbilitySelected(action)
        })
        this.abilityRewardsContainer.add(card.container)
      }
    })
  }

  // Compact upgrade card used when wins offer upgrade rewards (7+ abilities known).
  createUpgradeOfferCard(x, y, w, h, card) {
    const container = this.add.container(x, y)
    const RARITY_COLORS = { common: 0x7f8c8d, uncommon: 0x2ecc71, rare: 0x3498db, epic: 0x9b59b6 }
    const border = RARITY_COLORS[card.rarity] || 0x7f8c8d

    const bg = this.add.graphics()
    bg.fillStyle(0x16213e, 0.95)
    bg.fillRoundedRect(-w / 2, -h / 2, w, h, 10)
    bg.lineStyle(2, border, 0.9)
    bg.strokeRoundedRect(-w / 2, -h / 2, w, h, 10)
    container.add(bg)

    container.add(this.add.text(0, -h / 2 + 14, (card.rarity || 'common').toUpperCase(), {
      ...FONTS.default,
      fontSize: '9px',
      color: '#' + border.toString(16).padStart(6, '0'),
    }).setOrigin(0.5))

    container.add(this.add.text(0, -8, card.name, {
      ...FONTS.default,
      fontSize: '12px',
      color: '#ecf0f1',
      wordWrap: { width: w - 12 },
      align: 'center',
    }).setOrigin(0.5))

    container.add(this.add.text(0, 14, card.description, {
      ...FONTS.default,
      fontSize: '9px',
      color: '#95a5a6',
      wordWrap: { width: w - 12 },
      align: 'center',
    }).setOrigin(0.5))

    container.add(this.add.text(0, 34, 'Click to take', {
      ...FONTS.default,
      fontSize: '10px',
      color: '#2ecc71',
    }).setOrigin(0.5))

    const hitArea = this.add.rectangle(0, 0, w, h, 0x000000, 0).setInteractive({ useHandCursor: true })
    container.add(hitArea)

    return { container, bg, hitArea }
  }

  refreshAbilityRewards() {
    // Re-roll reward picks from the remaining unknown pool so the same
    // learned ability doesn't keep showing up.
    const count = this.rewardAbilities.length
    if (this.rewardMode === 'upgrades') {
      this.rewardAbilities = pickUpgradeOffers(this.player, count)
    } else {
      const pool = getRewardPool(this.player)
      this.rewardAbilities = pickRewardAbilities(pool, count, this.player.loadout.knownActionIds || [], this.tile)
    }
    this.createAbilityRewards()
  }

  markAbilitySelected(actionName, bonusName = null) {
    this.abilitySelected = true
    this.selectedAbilityName = bonusName ? `${actionName} + ${bonusName}` : actionName
    this.createAbilityRewards()
  }

  createAbilityCard(x, y, w, h, action) {
    const container = this.add.container(x, y)
    const colors = getAbilityRarityColor(action.rarity)

    const bg = this.add.graphics()
    bg.fillStyle(0x16213e, 0.95)
    bg.fillRoundedRect(-w / 2, -h / 2, w, h, 10)
    bg.lineStyle(2, colors.main, 0.8)
    bg.strokeRoundedRect(-w / 2, -h / 2, w, h, 10)
    container.add(bg)

    container.add(this.add.text(0, -h / 2 + 18, action.kanji || '', {
      fontFamily: FONTS.kanji.fontFamily,
      fontSize: '24px',
      color: '#ffffff',
    }).setOrigin(0.5))

    container.add(this.add.text(0, -5, action.name, {
      ...FONTS.default,
      fontSize: '13px',
      color: '#ecf0f1',
    }).setOrigin(0.5))

    container.add(this.add.text(0, 15, `${action.type.toUpperCase()} · ${action.rarity || 'normal'}`, {
      ...FONTS.default,
      fontSize: '10px',
      color: '#7f8c8d',
    }).setOrigin(0.5))

    const known = this.player.hasAbility(action.id)
    const rewardLabel = known ? 'Known' : 'Click to learn'
    const rewardColor = known ? '#e74c3c' : '#2ecc71'
    container.add(this.add.text(0, 32, rewardLabel, {
      ...FONTS.default,
      fontSize: '10px',
      color: rewardColor,
    }).setOrigin(0.5))

    const hitArea = this.add.rectangle(0, 0, w, h, 0x000000, 0).setInteractive({ useHandCursor: true })
    container.add(hitArea)

    return { container, bg, hitArea }
  }

  createDropsSection() {
    const startY = 330
    this.add.text(GAME_CONFIG.width / 2, startY, 'Loot:', {
      ...FONTS.default,
      fontSize: '16px',
      color: '#3498db',
    }).setOrigin(0.5)

    if (this.drops.length === 0) {
      this.add.text(GAME_CONFIG.width / 2, startY + 30, 'No drops this time.', {
        ...FONTS.default,
        fontSize: '14px',
        color: '#7f8c8d',
      }).setOrigin(0.5)
      return
    }

    let x = GAME_CONFIG.width / 2 - (this.drops.length * 110) / 2 + 55
    this.drops.forEach((drop) => {
      let label = ''
      let icon = ''
      if (drop.type === 'item') {
        const item = this.getItemData(drop.id)
        label = item?.name || drop.id
        icon = item?.icon || '📦'
      } else if (drop.type === 'charm') {
        const charm = getCharmById(drop.id)
        label = charm?.name || drop.id
        icon = charm?.kanji || '✨'
      }

      this.add.text(x, startY + 30, `${icon}\n${label}`, {
        ...FONTS.default,
        fontSize: '12px',
        color: '#ecf0f1',
        align: 'center',
      }).setOrigin(0.5)
      x += 110
    })
  }

  getItemData(itemId) {
    return ITEMS.find(i => i.id === itemId)
  }

  createChallengeSection() {
    const y = 430
    // D1: the gamble multiplies gold/essence only — stat points are being
    // cut over to upgrade cards and no longer scale with the gamble.
    this.challengeButton = this.createButton(GAME_CONFIG.width / 2, y, 'Gamble Gold & Essence', () => this.startChallenge(), 220, 40, 0x8e44ad, 0x9b59b6)
    this.challengeResultText = this.add.text(GAME_CONFIG.width / 2, y + 35, '', {
      ...FONTS.default,
      fontSize: '13px',
      color: '#ecf0f1',
    }).setOrigin(0.5)
  }

  // Revised D4: every battle win drops the 3-card screen; only its tier is
  // rolled (map column + luck). Column comes from the battle tile when
  // available, else the current map cursor, else the enemy level as a proxy.
  battleRewardColumn() {
    if (typeof this.tile?.col === 'number') return this.tile.col
    const map = this.player.getCurrentMap?.()
    const tileId = this.player.getCurrentTileId?.()
    const tile = map?.columns?.flat?.().find(t => t.id === tileId)
    if (typeof tile?.col === 'number') return tile.col
    return Math.max(0, Math.min(10, this.monster?.level || 1))
  }

  createContinueButton() {
    this.createButton(GAME_CONFIG.width / 2, 500, 'Continue', () => {
      this.player.addGold(this.goldReward)
      if (this.tile?.id) this.player.completeTile(this.tile.id)
      this.player.saveLoadout()
      const column = this.battleRewardColumn() + (getKnowledgeEffects(this.player).columnBonus || 0)
      const luck = this.player.getStatValue('luck') || 0
      const tier = this.player.rollBattleRewardTier(column, luck)
      this.scene.start('UpgradeScene', { player: this.player, returnScene: 'MapScene', mapIndex: this.mapIndex ?? 0, tier })
    }, 180, 44, 0x27ae60, 0x2ecc71)
  }

  // ---------- Interactions ----------

  onUpgradeOfferSelected(card) {
    if (this.abilitySelected) return
    const result = apply(this.player, card.id)
    if (!result.ok) {
      this.showToast(result.reason || 'Cannot take this upgrade.')
      return
    }
    let statusName = card.name
    // Gamble bonus in upgrade mode: a second upgrade of the same rarity, if any.
    if (this.bonusAbilityPending) {
      const bonus = pickUpgradeOffers(this.player, 1)[0]
      if (bonus && bonus.rarity === card.rarity) {
        const bres = apply(this.player, bonus.id)
        if (bres.ok) statusName = `${card.name} + ${bonus.name}`
      }
    }
    this.showToast(`${card.name} acquired!`)
    this.markAbilitySelected(statusName)
  }

  onAbilitySelected(action) {
    if (this.abilitySelected) return

    this.selectedAbilityAction = action

    if (this.player.hasAbility(action.id)) {
      this.showToast('You already know this ability')
      this.selectedAbilityAction = null
      return
    }

    const capacity = this.player.getEffectiveCapacity()
    const knownCount = this.player.countCombatAbilities()
    const maxOverall = getMaxOverallAbilities(capacity)

    if (knownCount >= maxOverall) {
      this.showReplaceDialog(action)
      return
    }

    const result = this.player.learnAbility(action.id)
    if (!result.ok) {
      this.showToast(result.reason)
      this.selectedAbilityAction = null
      return
    }

    const inBattle = this.player.loadout.selectedActionIds.includes(action.id)
    if (inBattle) {
      this.showToast(`${action.name} learned!`)
    } else {
      this.showToast(`${action.name} learned (added to reserve)`)
    }
    const bonusName = this.bonusAbilityPending ? this.grantBonusAbility(action.type) : null
    this.markAbilitySelected(action.name, bonusName)
  }

  /**
   * Grant a second ability of the chosen type as a gamble bonus.
   * Returns the bonus ability display name, or null if no match was possible.
   */
  grantBonusAbility(type) {
    const pool = this.rewardAbilities.filter(
      a => a.type === type && a.id !== this.selectedAbilityAction?.id
    )
    let bonus = pool.length > 0 ? pool[Math.floor(runRandom() * pool.length)] : null

    if (!bonus) {
      const fullPool = getRewardPool(this.player)
      const fallbackPool = [
        ...(fullPool.weapon || []),
        ...(fullPool.shield || []),
        ...(fullPool.class || []),
      ].filter(
        a => a.type === type && a.id !== this.selectedAbilityAction?.id && !this.player.hasAbility(a.id)
      )
      if (fallbackPool.length > 0) {
        bonus = fallbackPool[Math.floor(runRandom() * fallbackPool.length)]
      }
    }

    if (!bonus) {
      this.showToast('No matching bonus ability available')
      return null
    }

    if (this.player.hasAbility(bonus.id)) {
      this.showToast('Bonus ability already known')
      return null
    }

    const capacity = this.player.getEffectiveCapacity()
    const knownCount = this.player.countCombatAbilities()
    const maxOverall = getMaxOverallAbilities(capacity)

    if (knownCount >= maxOverall) {
      const knownIds = this.player.loadout.knownActionIds || []
      const replaceId = knownIds.find(id => id !== bonus.id && id !== 'use_item')
      if (replaceId) {
        this.player.replaceAbility(replaceId, bonus.id)
        this.showToast(`Bonus: ${bonus.name} learned (replaced)`)
        return bonus.name
      }
      this.showToast('No room for bonus ability')
      return null
    }

    const result = this.player.learnAbility(bonus.id)
    if (!result.ok) {
      this.showToast(result.reason)
      return null
    }
    this.showToast(`Bonus: ${bonus.name} learned!`)
    return bonus.name
  }

  closeReplaceDialog() {
    if (this.replaceDialog) {
      this.replaceDialog.destroy()
      this.replaceDialog = null
    }
    if (this.replaceWheelHandler) {
      this.game.canvas.removeEventListener('wheel', this.replaceWheelHandler)
      this.replaceWheelHandler = null
    }
    if (this.replaceDragCleanup) {
      this.replaceDragCleanup()
      this.replaceDragCleanup = null
    }
  }

  showReplaceDialog(newAction) {
    this.closeReplaceDialog()

    const dialog = this.add.container(GAME_CONFIG.width / 2, GAME_CONFIG.height / 2).setDepth(300)
    const backdrop = this.add.rectangle(0, 0, GAME_CONFIG.width, GAME_CONFIG.height, 0x000000, 0.7).setOrigin(0.5).setInteractive()
    backdrop.on('pointerdown', () => {}) // swallow clicks behind the dialog
    dialog.add(backdrop)
    dialog.add(this.add.rectangle(0, 0, 480, 500, 0x1a1a2e).setStrokeStyle(2, 0xe74c3c).setOrigin(0.5))
    dialog.add(this.add.text(0, -220, 'Ability Cap Reached', { ...FONTS.title, fontSize: '18px', color: '#e74c3c' }).setOrigin(0.5))
    dialog.add(this.add.text(0, -185, `Choose an ability to replace with ${newAction.name}:`, { ...FONTS.default, fontSize: '13px', color: '#ecf0f1' }).setOrigin(0.5))

    const listY = -160
    const listW = 440
    const listH = 330
    const rowH = 40

    const listContainer = this.add.container(0, listY)
    dialog.add(listContainer)

    // Clip rows to the visible list area
    const maskGraphics = this.make.graphics({ x: 0, y: 0, add: false })
    maskGraphics.fillStyle(0xffffff)
    maskGraphics.fillRect(
      GAME_CONFIG.width / 2 - listW / 2,
      GAME_CONFIG.height / 2 + listY,
      listW,
      listH,
    )
    listContainer.setMask(maskGraphics.createGeometryMask())

    const knownIds = this.player.loadout.knownActionIds || []
    const rowButtons = []
    knownIds.forEach((id, i) => {
      const action = ALL_ACTIONS.find(a => a.id === id)
      if (!action) return
      const onClick = () => {
        this.player.replaceAbility(id, newAction.id)
        this.showToast(`${newAction.name} learned!`)
        this.closeReplaceDialog()
        const bonusName = this.bonusAbilityPending ? this.grantBonusAbility(newAction.type) : null
        this.markAbilitySelected(newAction.name, bonusName)
      }
      const btn = this.createDialogButton(listContainer, 0, i * rowH, listW - 20, rowH - 4, `${action.kanji} ${action.name}`, 0x2c3e50, onClick)
      rowButtons.push({ ...btn, onClick })
    })

    // Invisible overlay for touch-drag scrolling (on top of the rows)
    const scrollHitArea = this.add.rectangle(0, listY + listH / 2, listW, listH, 0x000000, 0)
      .setInteractive({ useHandCursor: false })
    dialog.add(scrollHitArea)

    let scroll = 0
    const maxScroll = Math.max(0, knownIds.length * rowH - listH)
    const updateScroll = (target) => {
      scroll = Math.max(0, Math.min(maxScroll, target))
      listContainer.setY(listY - scroll)
      rowButtons.forEach(({ container, hitArea }) => {
        const relY = container.y - scroll
        const visible = relY + rowH > 0 && relY < listH
        container.setVisible(visible)
        if (hitArea.input) hitArea.input.enabled = visible
      })
    }

    this.replaceWheelHandler = (e) => {
      e.preventDefault()
      updateScroll(scroll + e.deltaY * 0.8)
    }
    this.game.canvas.addEventListener('wheel', this.replaceWheelHandler, { passive: false })

    // Touch-drag scrolling + tap-to-select
    let dragStartY = null
    let dragStartScroll = 0
    let dragged = false
    const DRAG_THRESHOLD = 8

    const onPointerDown = (pointer) => {
      dragStartY = pointer.y
      dragStartScroll = scroll
      dragged = false
    }
    const onPointerMove = (pointer) => {
      if (dragStartY === null) return
      const dy = pointer.y - dragStartY
      if (Math.abs(dy) > DRAG_THRESHOLD) dragged = true
      updateScroll(dragStartScroll - dy)
    }
    const onPointerUp = (pointer) => {
      if (dragStartY === null) return
      if (!dragged) {
        const relY = pointer.y - (listY - scroll)
        const index = Math.floor(relY / rowH)
        const row = rowButtons[index]
        if (row && row.onClick) row.onClick()
      }
      dragStartY = null
    }

    scrollHitArea.on('pointerdown', onPointerDown)
    scrollHitArea.on('pointermove', onPointerMove)
    scrollHitArea.on('pointerup', onPointerUp)
    scrollHitArea.on('pointerupoutside', onPointerUp)

    this.replaceDragCleanup = () => {
      scrollHitArea.off('pointerdown', onPointerDown)
      scrollHitArea.off('pointermove', onPointerMove)
      scrollHitArea.off('pointerup', onPointerUp)
      scrollHitArea.off('pointerupoutside', onPointerUp)
    }

    updateScroll(0)

    this.createDialogButton(dialog, 0, 210, 120, 36, 'Cancel', 0x7f8c8d, () => {
      this.closeReplaceDialog()
    })

    this.replaceDialog = dialog
  }

  createDialogButton(container, x, y, width, height, label, color, onClick) {
    const bg = this.add.graphics()
    bg.fillStyle(color, 0.95)
    bg.fillRoundedRect(-width / 2, -height / 2, width, height, 6)

    const text = this.add.text(0, 0, label, {
      ...FONTS.default,
      fontSize: '13px',
      color: '#ffffff',
    }).setOrigin(0.5)

    const hitArea = this.add.rectangle(0, 0, width, height, 0x000000, 0)
      .setInteractive({ useHandCursor: true })
      .on('pointerdown', onClick)

    const btnContainer = this.add.container(x, y)
    btnContainer.add([bg, text, hitArea])
    container.add(btnContainer)
    return { container: btnContainer, bg, text, hitArea }
  }

  // D1: the gamble scales gold and essence — never stat points.
  applyChallengeResult(result) {
    this.challengeMultiplier = result.multiplier
    this.goldReward = this.player.applyNgPlusMultiplier(Math.round(this.baseGold * this.challengeMultiplier))

    this.goldText.setText(`+${this.goldReward}`)

    if (this.essenceGained > 0) {
      const finalEssence = result.success ? this.essenceGained * 2 : Math.max(0, Math.floor(this.essenceGained / 2))
      const delta = finalEssence - this.essenceGained
      if (delta !== 0) {
        this.player.addOuroEssence(delta)
        this.essenceGained = finalEssence
      }
      if (this.essenceText) this.essenceText.setText(`+${this.essenceGained}`)
      if (finalEssence === 0 && this.essenceIcon) {
        this.essenceIcon.setVisible(false)
        this.essenceText.setVisible(false)
      }
    }
  }

  startChallenge() {
    if (this.challengePlayed) return
    this.challengePlayed = true
    this.challengeButton.text.setText('Challenge in progress...')
    this.challengeButton.hitArea.disableInteractive()

    this.challengeSystem = new WinChallengeSystem(this, this.player)
    this.challengeSystem.run((result) => {
      this.applyChallengeResult(result)

      let status = result.success ? 'Won!' : 'Lost...'
      const color = result.success ? '#2ecc71' : '#e74c3c'

      // 25% chance to win a second reward if both challenges passed. In
      // upgrade mode the bonus is a second upgrade; in ability mode a second
      // matching ability.
      if (result.success && runRandom() < 0.25) {
        if (this.abilitySelected && this.selectedAbilityAction) {
          const bonusName = this.grantBonusAbility(this.selectedAbilityAction.type)
          if (bonusName) {
            status = 'Won! Bonus ability!'
            this.markAbilitySelected(this.selectedAbilityName, bonusName)
          }
        } else {
          this.bonusAbilityPending = true
          status = 'Won! Bonus ability unlocked!'
        }
      }

      this.challengeResultText.setText(`${status} Multiplier: x${this.challengeMultiplier.toFixed(2)}`)
      this.challengeResultText.setColor(color)

      this.challengeSystem.destroy()
      this.challengeSystem = null
    })
  }

  // ---------- Helpers ----------

  createButton(x, y, label, onClick, width = 160, height = 40, color = 0x3498db, hoverColor = 0x2980b9) {
    const bg = this.add.graphics()
    bg.fillStyle(color, 0.95)
    bg.fillRoundedRect(x - width / 2, y - height / 2, width, height, 8)

    const text = this.add.text(x, y, label, {
      ...FONTS.default,
      fontSize: '14px',
      color: '#ffffff',
    }).setOrigin(0.5)

    const hitArea = this.add.rectangle(x, y, width, height, 0x000000, 0)
      .setInteractive({ useHandCursor: true })
      .on('pointerdown', onClick)

    return { bg, text, hitArea }
  }

  showToast(message) {
    const toast = this.add.text(GAME_CONFIG.width / 2, GAME_CONFIG.height / 2 + 40, message, {
      ...FONTS.default,
      fontSize: '14px',
      color: '#ffffff',
      backgroundColor: '#e74c3c',
    }).setOrigin(0.5).setDepth(400)

    this.tweens.add({
      targets: toast,
      y: toast.y - 30,
      alpha: 0,
      duration: 1200,
      ease: 'Quad.easeOut',
      onComplete: () => toast.destroy(),
    })
  }
}
