import { GAME_CONFIG, FONTS } from '../config.js'
import Player, { getUpgradeCost } from '../entities/Player.js'
import { getWindowGameData } from '../api.js'
import { setupHighDPIWorld } from '../highDpi.js'

const HEROES = [
  {
    id: 'warrior',
    name: 'The Anomaly',
    nameJa: '異常存在',
    description: 'A balanced fighter with sword and shield.',
    color: 0xc0392b,
  },
]

export default class HeroSelectScene extends Phaser.Scene {
  constructor() {
    super({ key: 'HeroSelectScene' })
  }

  create() {
    setupHighDPIWorld(this)
    this.createBackground()
    this.createTitle()
    this.createHeroCards()
    this.createSeedControls()
    this.events.once('shutdown', () => this.removeSeedControls())
  }

  // Optional run seed: same seed replays the same map, enemies, offers and
  // drops. Daily runs are seeded by date and cannot be overridden.
  createSeedControls() {
    const userData = getWindowGameData()
    if (userData?.dailyChallengeMode) {
      const now = new Date()
      const seed = now.getUTCFullYear() * 10000 + (now.getUTCMonth() + 1) * 100 + now.getUTCDate()
      this.pendingSeed = seed
      this.add.text(GAME_CONFIG.width / 2, GAME_CONFIG.height - 24, `Daily seed: ${seed}`, {
        ...FONTS.default,
        fontSize: '13px',
        color: '#95a5a6',
      }).setOrigin(0.5)
      return
    }

    const existing = new Player(userData)
    const resumeSeed = existing.getCurrentMap() ? existing.loadout?.runSeed : null

    const wrap = document.createElement('div')
    wrap.id = 'hero-seed-controls'
    wrap.style.cssText = 'position:fixed;left:50%;transform:translateX(-50%);bottom:14px;display:flex;gap:8px;align-items:center;z-index:40;background:#16213ecc;border:1px solid #3498db;border-radius:8px;padding:6px 12px;font-family:sans-serif;'
    const label = document.createElement('span')
    label.textContent = 'Seed (optional):'
    label.style.cssText = 'color:#ecf0f1;font-size:13px;'
    const input = document.createElement('input')
    input.type = 'text'
    input.inputMode = 'numeric'
    input.placeholder = resumeSeed != null ? String(resumeSeed) : 'random'
    if (resumeSeed != null) input.value = String(resumeSeed)
    input.style.cssText = 'width:130px;background:#0f1626;border:1px solid #5d6d7e;border-radius:4px;color:#f1c40f;font-size:13px;padding:3px 6px;'
    input.autocomplete = 'off'
    const hint = document.createElement('span')
    hint.textContent = resumeSeed != null ? 'resume' : 'same seed = same run'
    hint.style.cssText = 'color:#7f8c8d;font-size:11px;'
    wrap.append(label, input, hint)
    document.body.appendChild(wrap)
    this.seedWrap = wrap
    this.seedInput = input
  }

  removeSeedControls() {
    if (this.seedWrap?.parentNode) this.seedWrap.parentNode.removeChild(this.seedWrap)
    this.seedWrap = null
    this.seedInput = null
  }

  readPendingSeed() {
    const raw = this.seedInput?.value?.trim()
    if (!raw) return null
    const n = Number(raw)
    if (!Number.isFinite(n)) return null
    return (Math.abs(Math.floor(n)) >>> 0) || null
  }

  createBackground() {
    this.add.image(GAME_CONFIG.width / 2, GAME_CONFIG.height / 2, 'hero_select_background')
      .setOrigin(0.5)
      .setDisplaySize(GAME_CONFIG.width, GAME_CONFIG.height)
  }

  createTitle() {
    // Darken the top area so the title stays readable over the bright artwork.
    this.add.rectangle(GAME_CONFIG.width / 2, 50, GAME_CONFIG.width, 90, 0x000000, 0.45)

    this.add.text(GAME_CONFIG.width / 2, 50, 'Choose Your Hero', {
      ...FONTS.title,
      fontSize: '32px',
      color: '#f1c40f',
    }).setOrigin(0.5)
  }

  createHeroCards() {
    const startX = GAME_CONFIG.width / 2
    const startY = GAME_CONFIG.height / 2 + 20
    const cardWidth = 220
    const cardHeight = 330
    const overlayHeight = 120

    HEROES.forEach((hero, index) => {
      const x = startX + (index - HEROES.length / 2 + 0.5) * 280
      const card = this.add.container(x, startY)

      // The portrait fills the entire selectable rectangle.
      const portrait = this.add.image(0, 0, 'hero_portrait')
        .setDisplaySize(cardWidth, cardHeight)
        .setOrigin(0.5)
        .setInteractive({ useHandCursor: true })

      // Subtle border.
      const border = this.add.rectangle(0, 0, cardWidth + 4, cardHeight + 4, 0x000000, 0)
        .setStrokeStyle(2, 0xf1c40f)
        .setOrigin(0.5)

      // Dark overlay at the bottom for text readability.
      const overlay = this.add.rectangle(
        0,
        cardHeight / 2 - overlayHeight / 2,
        cardWidth,
        overlayHeight,
        0x000000,
        0.65,
      ).setOrigin(0.5)

      const name = this.add.text(0, cardHeight / 2 - overlayHeight + 30, hero.name, {
        ...FONTS.default,
        fontSize: '22px',
        color: '#f1c40f',
      }).setOrigin(0.5)

      const desc = this.add.text(0, cardHeight / 2 - overlayHeight + 62, hero.description, {
        ...FONTS.default,
        fontSize: '12px',
        color: '#ecf0f1',
        align: 'center',
        wordWrap: { width: cardWidth - 20 },
      }).setOrigin(0.5)

      const hint = this.add.text(0, cardHeight / 2 - overlayHeight + 92, 'Click to begin', {
        ...FONTS.default,
        fontSize: '12px',
        color: '#bdc3c7',
      }).setOrigin(0.5)

      portrait.on('pointerover', () => portrait.setTint(0xdddddd))
      portrait.on('pointerout', () => portrait.clearTint())
      portrait.on('pointerdown', () => this.selectHero(hero))

      card.add([portrait, border, overlay, name, desc, hint])
    })
  }

  selectHero(hero) {
    const userData = getWindowGameData()
    const player = new Player(userData)
    const pendingSeed = this.readPendingSeed()

    // Only start a fresh run if there is no saved map in progress.
    // Refreshing the page should resume at the current map tile.
    // A daily challenge run must ALWAYS start fresh — never resume a stale
    // in-progress map whose tile data (enemy pools) may predate balance changes.
    if (!player.getCurrentMap() || userData.dailyChallengeMode) {
      player.resetToFreshHero()
      if (pendingSeed != null && !userData.dailyChallengeMode) {
        player.setRunSeed(pendingSeed)
      }
    }

    const returnScene = player.getCurrentMap() ? 'MapScene' : 'LoadoutScene'
    this.scene.start('KanjiLibraryScene', { player, returnScene })
  }
}
