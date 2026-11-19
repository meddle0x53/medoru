import { GAME_CONFIG, FONTS } from '../config.js'
import { setupHighDPIWorld } from '../highDpi.js'
import { ROLL_PRICES } from '../entities/Player.js'

// Rolls are the scales shop's stat-point replacement (D3): they set the
// rarity floor of the next upgrade reward screen. Prices come from the
// shared ROLL_PRICES table in Player.js.
const ROLL_SHOP_TIERS = ['common', 'uncommon', 'rare', 'epic']

export const SHOP_ITEMS = [
  ...ROLL_SHOP_TIERS.map(tier => ({
    id: `roll_${tier}`,
    tier,
    name: `${tier[0].toUpperCase()}${tier.slice(1)} Roll`,
    icon: '🎲',
    costScales: ROLL_PRICES.scales[tier],
    costSource: 0,
  })),
  { id: 'chest', name: 'Open Chest', icon: '🎁', costScales: 2, costSource: 0 },
  { id: 'memory', name: 'Memory Game', icon: '🧠', costScales: 1, costSource: 0 },
  { id: 'cascade', name: 'Cascade Game', icon: '🌊', costScales: 1, costSource: 0 },
  { id: 'weapon_upgrade_permanent', name: 'Permanent Weapon Upgrade', icon: '💎', costScales: 5, costSource: 1 },
]

export default class HomeShopScene extends Phaser.Scene {
  constructor() {
    super({ key: 'HomeShopScene' })
  }

  init(data) {
    this.player = data.player
    this.tile = data.tile
    this.mapIndex = data.mapIndex
    this.notice = data.notice || null
  }

  create() {
    setupHighDPIWorld(this)
    this.createBackground()
    this.createTitle()
    this.createTokenDisplay()
    this.createBigEssenceCoin()
    this.createShopList()
    this.createPrepareButton()
    if (this.notice) this.showToast(this.notice, 4500)
  }

  createBackground() {
    this.add.rectangle(GAME_CONFIG.width / 2, GAME_CONFIG.height / 2, GAME_CONFIG.width, GAME_CONFIG.height, 0x1a1a2e)
  }

  createTitle() {
    this.add.text(GAME_CONFIG.width / 2, 40, 'Home Camp', {
      ...FONTS.title,
      fontSize: '28px',
      color: '#f1c40f',
    }).setOrigin(0.5)
  }

  createTokenDisplay() {
    const scales = this.player.loadout.ouroScales || 0
    const source = this.player.loadout.ouroSource || 0

    const y = 80
    const gap = 100
    const startX = GAME_CONFIG.width / 2 - 50

    this.createCurrencyBadge(startX - gap, y, 'ouro_scale', scales)
    this.createCurrencyBadge(startX, y, 'ouro_source', source)
  }

  createBigEssenceCoin() {
    const essence = this.player.loadout.ouroEssence || 0
    const x = GAME_CONFIG.width - 90
    const y = 70
    const size = 80

    this.add.image(x, y, 'ouro_essence').setDisplaySize(size, size).setOrigin(0.5)
    this.add.text(x, y + size / 2 + 16, String(essence), {
      ...FONTS.default,
      fontSize: '20px',
      color: '#ecf0f1',
    }).setOrigin(0.5)

    this.createRound3dButton({
      x,
      y: y + size / 2 + 44,
      width: 150,
      height: 36,
      label: 'Essence Shop',
      baseColor: 0x9b59b6,
      hoverColor: 0x8e44ad,
      onClick: () => this.scene.start('OuroEssenceShopScene', { player: this.player, tile: this.tile, mapIndex: this.mapIndex }),
    })
  }

  createCurrencyBadge(x, y, iconKey, amount) {
    const icon = this.add.image(x - 10, y, iconKey).setDisplaySize(24, 24).setOrigin(0.5)
    const text = this.add.text(x + 10, y, String(amount), {
      ...FONTS.default,
      fontSize: '18px',
      color: '#ecf0f1',
    }).setOrigin(0, 0.5)
    this.add.container(0, 0, [icon, text])
  }

  createCostDisplay(x, y, item, canAfford, container = null) {
    const color = canAfford ? '#f1c40f' : '#bdc3c7'
    const iconSize = 16
    const fontSize = '14px'
    const parts = []
    if (item.costScales > 0) parts.push({ key: 'ouro_scale', amount: item.costScales })
    if (item.costSource > 0) parts.push({ key: 'ouro_source', amount: item.costSource })

    // Build right-to-left so the whole cost group is right-aligned at x.
    let cursorX = x
    const costObjects = []
    for (let i = parts.length - 1; i >= 0; i--) {
      const part = parts[i]
      const text = this.add.text(cursorX - 4, y, String(part.amount), {
        ...FONTS.default,
        fontSize,
        color,
      }).setOrigin(1, 0.5)
      const textWidth = text.width
      const iconX = cursorX - textWidth - 4 - iconSize / 2
      const icon = this.add.image(iconX, y, part.key).setDisplaySize(iconSize, iconSize).setOrigin(0.5)
      costObjects.push(text, icon)
      cursorX = iconX - iconSize / 2 - 6
    }
    if (container && costObjects.length > 0) {
      container.add(costObjects)
    }
  }

  createShopList() {
    // 8 rows must clear the Prepare button below (button top ~y=477), so
    // keep the list tight: start at 116 with 47px spacing and 40px rows.
    const startY = 116
    const rowHeight = 47

    SHOP_ITEMS.forEach((item, index) => {
      const y = startY + index * rowHeight
      const canAfford = this.canAfford(item)
      const color = canAfford ? 0x2980b9 : 0x555555
      const hover = canAfford ? 0x3498db : 0x555555

      const row = this.createRound3dRow(GAME_CONFIG.width / 2, y, 420, 40, color, hover, () => this.buyItem(item), !canAfford)

      const icon = this.add.text(-180, 0, item.icon, { fontSize: '20px' }).setOrigin(0.5)
      const owned = item.tier ? (this.player.loadout.rollInventory?.[item.tier] || 0) : 0
      const labelText = item.tier ? `${item.name} (have ${owned})` : item.name
      const label = this.add.text(-130, 0, labelText, {
        ...FONTS.default,
        fontSize: '14px',
        color: '#ffffff',
      }).setOrigin(0, 0.5)
      row.add([icon, label])
      this.createCostDisplay(160, 0, item, canAfford, row)
    })
  }

  createPrepareButton() {
    this.createRound3dButton({
      x: GAME_CONFIG.width / 2,
      y: GAME_CONFIG.height - 42,
      width: 220,
      height: 40,
      label: 'Prepare for Battle',
      baseColor: 0x27ae60,
      hoverColor: 0x2ecc71,
      onClick: () => this.leaveShop(),
    })
  }

  createRound3dButton({ x, y, width, height, label, baseColor, hoverColor, onClick }) {
    const container = this.add.container(x, y)
    const radius = 10

    const shadow = this.add.graphics()
    shadow.fillStyle(0x000000, 0.35)
    shadow.fillRoundedRect(-width / 2 + 3, -height / 2 + 4, width, height, radius)
    container.add(shadow)

    const bg = this.add.graphics()
    const drawBg = (color) => {
      bg.clear()
      bg.fillStyle(color, 1)
      bg.fillRoundedRect(-width / 2, -height / 2, width, height, radius)
      bg.lineStyle(2, 0xffffff, 0.15)
      bg.strokeRoundedRect(-width / 2, -height / 2, width, height, radius)
    }
    drawBg(baseColor)
    container.add(bg)

    const text = this.add.text(0, 0, label, {
      ...FONTS.default,
      fontSize: '14px',
      color: '#ffffff',
    }).setOrigin(0.5)
    container.add(text)

    // Full-size hit zone as a child rectangle: container-level hitArea is
    // unreliable in Phaser 4 (only a partial region stays clickable), and
    // a child zone moves with the container and covers the whole button.
    const hitZone = this.add.rectangle(0, 0, width, height, 0xffffff, 0)
      .setInteractive({ useHandCursor: true })
    container.add(hitZone)

    let pressed = false
    const releasePress = () => {
      if (!pressed) return
      pressed = false
      text.y -= 1
      bg.y -= 1
    }
    hitZone.on('pointerover', () => drawBg(hoverColor))
    hitZone.on('pointerout', () => {
      drawBg(baseColor)
      releasePress()
    })
    hitZone.on('pointerdown', () => {
      pressed = true
      text.y += 1
      bg.y += 1
    })
    hitZone.on('pointerup', () => {
      releasePress()
      if (onClick) onClick()
    })

    return container
  }

  createRound3dRow(x, y, width, height, color, hoverColor, onClick, disabled = false) {
    const container = this.add.container(x, y)
    const radius = 8

    const shadow = this.add.graphics()
    shadow.fillStyle(0x000000, 0.25)
    shadow.fillRoundedRect(-width / 2 + 2, -height / 2 + 3, width, height, radius)
    container.add(shadow)

    const bg = this.add.graphics()
    const drawBg = (c) => {
      bg.clear()
      bg.fillStyle(c, 1)
      bg.fillRoundedRect(-width / 2, -height / 2, width, height, radius)
      bg.lineStyle(1, 0xffffff, 0.1)
      bg.strokeRoundedRect(-width / 2, -height / 2, width, height, radius)
    }
    drawBg(color)
    container.add(bg)

    if (!disabled) {
      container.setSize(width, height)
      container.setInteractive({
        useHandCursor: true,
        hitArea: new Phaser.Geom.Rectangle(-width / 2, -height / 2, width, height),
        hitAreaCallback: Phaser.Geom.Rectangle.Contains,
      })
      container.on('pointerover', () => drawBg(hoverColor))
      container.on('pointerout', () => drawBg(color))
      container.on('pointerdown', () => container.y += 1)
      container.on('pointerup', () => {
        container.y -= 1
        if (onClick) onClick()
      })
    }

    return container
  }

  showToast(message, duration = 1500) {
    if (this.toast) this.toast.destroy()
    this.toast = this.add.container(GAME_CONFIG.width / 2, GAME_CONFIG.height / 2 + 100)
    const bg = this.add.rectangle(0, 0, 420, 56, 0x000000, 0.85).setStrokeStyle(1, 0xf39c12).setOrigin(0.5)
    const text = this.add.text(0, 0, message, {
      ...FONTS.default,
      fontSize: '14px',
      color: '#f39c12',
      align: 'center',
      wordWrap: { width: 400 },
    }).setOrigin(0.5)
    this.toast.add([bg, text])
    this.time.delayedCall(duration, () => {
      if (this.toast) {
        this.toast.destroy()
        this.toast = null
      }
    })
  }

  canAfford(item) {
    return (this.player.loadout.ouroScales || 0) >= item.costScales &&
      (this.player.loadout.ouroSource || 0) >= item.costSource
  }

  buyItem(item) {
    if (!this.canAfford(item)) return

    // Rolls spend scales inside player.buyRoll() (shared with the rest
    // camp's gold pricing), so they bypass the generic spend() flow.
    // Buying only stores the roll (D12/Alt 2); it is triggered later from
    // the Prepare/Loadout roll chips.
    if (item.tier) {
      const result = this.player.buyRoll(item.tier, 'scales')
      if (!result.ok) return
      // Rolls are meta progression — sync right away so a reload before the
      // next battle-end upload can't lose the purchase.
      this.player.uploadSave?.()
      const label = `${item.name} acquired! Tap it in Prepare (or Loadout) any time to trigger your card screen.`
      this.scene.restart({ player: this.player, tile: this.tile, mapIndex: this.mapIndex, notice: label })
      return
    }

    switch (item.id) {
      case 'chest':
        this.spend(item)
        this.scene.start('ChestScene', { player: this.player, returnScene: 'HomeShopScene', skipCompleteTile: true })
        return
      case 'memory':
        this.spend(item)
        this.scene.start('MemoryScene', { player: this.player, returnScene: 'HomeShopScene', skipCompleteTile: true })
        return
      case 'cascade':
        this.spend(item)
        this.scene.start('CascadeScene', { player: this.player, returnScene: 'HomeShopScene', skipCompleteTile: true })
        return
      case 'weapon_upgrade_permanent':
        this.player.loadout.permanentWeaponLevel = (this.player.loadout.permanentWeaponLevel || 0) + 1
        if (this.player.weapon) {
          this.player.weapon.level = (this.player.weapon.level || 0) + 1
          this.player.weapon.baseDamage = (this.player.weapon.baseDamage || 0) + 2
        }
        this.player.saveLoadout()
        break
      default:
        return
    }

    this.spend(item)
    this.scene.restart({ player: this.player, tile: this.tile, mapIndex: this.mapIndex })
  }

  spend(item) {
    this.player.loadout.ouroScales = (this.player.loadout.ouroScales || 0) - item.costScales
    this.player.loadout.ouroSource = (this.player.loadout.ouroSource || 0) - item.costSource
    this.player.saveLoadout()
  }

  leaveShop() {
    if (this.tile?.id) {
      this.player.completeTile(this.tile.id)
    }
    this.player.saveLoadout()
    this.scene.start('LoadoutScene', { player: this.player, mode: 'map', returnScene: 'MapScene' })
  }
}
