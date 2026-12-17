// Manga page reader hook.
//
// Block overlays are plain phx-click elements (no hook needed), but rendering
// a translated page to a canvas (for save/download) happens here. The hook
// reads blocks/segments/image URL from data attributes, draws each translated
// block into its bounding box with a white fitted background, and either
// pushes "save_rendered" to the server or triggers a browser download.

export default {
  mounted() {
    this.refreshData()
    this.handleAction = this.handleAction.bind(this)
    this.handleRenderAndSave = this.handleRenderAndSave.bind(this)
    this.renderAndSaveRef = this.handleEvent("manga:render_and_save", this.handleRenderAndSave)
    this.el.addEventListener("click", (event) => {
      const button = event.target.closest("[data-manga-action]")
      if (button) this.handleAction(button.dataset.mangaAction)
    })
    this.bindBlockDragging()
    this.fitOverlayTexts()
  },

  // Drag selected block boxes to fix AI extraction positions, and resize
  // them via the bottom-right handle. Sends normalized boxes to the server.
  bindBlockDragging() {
    const container = this.el.querySelector("#manga-page-container")
    if (!container) return

    this.el.addEventListener("pointerdown", (event) => {
      if (!this.boxesEditable) return
      const blockEl = event.target.closest(".manga-block")
      if (!blockEl || !container.contains(blockEl)) return

      const resizeHandle = event.target.closest(".manga-block-resize")
      const mode = resizeHandle ? "resize" : "move"
      const startX = event.clientX
      const startY = event.clientY
      const rect = container.getBoundingClientRect()
      const blockRect = blockEl.getBoundingClientRect()
      const startBox = {
        x: (blockRect.left - rect.left) / rect.width,
        y: (blockRect.top - rect.top) / rect.height,
        w: blockRect.width / rect.width,
        h: blockRect.height / rect.height,
      }
      let dragged = false

      const onMove = (moveEvent) => {
        const dx = (moveEvent.clientX - startX) / rect.width
        const dy = (moveEvent.clientY - startY) / rect.height
        if (!dragged && Math.abs(moveEvent.clientX - startX) < 5 && Math.abs(moveEvent.clientY - startY) < 5) return
        dragged = true
        moveEvent.preventDefault()

        if (mode === "move") {
          const x = Math.min(Math.max(startBox.x + dx, 0), 1 - startBox.w)
          const y = Math.min(Math.max(startBox.y + dy, 0), 1 - startBox.h)
          blockEl.style.left = `${x * 100}%`
          blockEl.style.top = `${y * 100}%`
        } else {
          const w = Math.min(Math.max(startBox.w + dx, 0.01), 1 - startBox.x)
          const h = Math.min(Math.max(startBox.h + dy, 0.01), 1 - startBox.y)
          blockEl.style.width = `${w * 100}%`
          blockEl.style.height = `${h * 100}%`
        }
      }

      const onUp = (upEvent) => {
        window.removeEventListener("pointermove", onMove)
        window.removeEventListener("pointerup", onUp)
        if (!dragged) return

        const finalRect = blockEl.getBoundingClientRect()
        const box = {
          x: Math.min(Math.max((finalRect.left - rect.left) / rect.width, 0), 0.99),
          y: Math.min(Math.max((finalRect.top - rect.top) / rect.height, 0), 0.99),
          w: Math.min(Math.max(finalRect.width / rect.width, 0.01), 1),
          h: Math.min(Math.max(finalRect.height / rect.height, 0.01), 1),
        }
        this.pushEvent("update_block_box", { block_id: blockEl.dataset.blockId, ...box })
      }

      // A completed drag must not also trigger block selection on click.
      this.el.addEventListener("click", (clickEvent) => {
        if (dragged) {
          clickEvent.stopPropagation()
          clickEvent.preventDefault()
          dragged = false
        }
      }, { capture: true, once: true })

      window.addEventListener("pointermove", onMove)
      window.addEventListener("pointerup", onUp)
    })
  },

  destroyed() {
    clearTimeout(this.renderTimer)
    if (this.renderAndSaveRef) this.removeHandleEvent(this.renderAndSaveRef)
  },

  handleRenderAndSave({ locale }) {
    // Debounced: rapid successive edits (e.g. dragging a box several times)
    // must only trigger one expensive full-resolution render + upload.
    this.pendingRenderLocale = locale
    clearTimeout(this.renderTimer)
    this.renderTimer = setTimeout(() => this.flushRenderAndSave(), 1500)
  },

  flushRenderAndSave() {
    const locale = this.pendingRenderLocale
    if (!locale) return
    this.pendingRenderLocale = null
    this.refreshData()
    this.locale = locale
    this.renderCanvas()
      .then((dataUrl) => {
        if (dataUrl) this.pushEvent("save_rendered", { locale, data_url: dataUrl })
      })
      .catch(() => {
        // Canvas rendering failed (e.g. image not loaded yet); stay silent.
      })
  },

  updated() {
    this.refreshData()
    this.fitOverlayTexts()
  },

  // Sizes each visible overlay text to the LARGEST font that fits inside its
  // box (never overflows), then applies the per-box user scale, clamped so
  // the scaled size still fits.
  fitOverlayTexts() {
    const texts = this.el.querySelectorAll(".manga-block-text")
    if (texts.length === 0) return
    const canvas = document.createElement("canvas")
    const ctx = canvas.getContext("2d")

    texts.forEach((el) => {
      const box = el.getBoundingClientRect()
      const text = el.textContent || ""
      const scale = parseFloat(el.dataset.fontScale || "1")
      if (box.width < 8 || box.height < 8 || text.trim() === "") return

      const vertical = el.dataset.vertical === "true"
      const padding = Math.min(box.width, box.height) * 0.08
      const maxWidth = box.width - padding * 2
      const maxHeight = box.height - padding * 2

      const fitsAt = (fontSize) => {
        if (vertical) {
          const perColumn = Math.floor(maxHeight / (fontSize * 1.15))
          if (perColumn < 1) return false
          const columns = Math.ceil(text.length / perColumn)
          return columns * fontSize * 1.05 <= maxWidth
        }
        ctx.font = `${fontSize}px sans-serif`
        const textWidth = ctx.measureText(text).width
        const lines = Math.max(1, Math.ceil(textWidth / maxWidth))
        return lines * fontSize * 1.2 <= maxHeight
      }

      let fontSize = Math.min(maxWidth, maxHeight)
      while (fontSize > 6 && !fitsAt(fontSize)) fontSize -= 1
      if (!fitsAt(fontSize)) fontSize = 6

      let scaled = fontSize * scale
      while (scaled > 6 && !fitsAt(scaled)) scaled -= 1
      el.style.fontSize = `${Math.max(scaled, 6)}px`
    })
  },

  refreshData() {
    this.imageUrl = this.el.dataset.imageUrl
    this.locale = this.el.dataset.locale
    this.blocks = parseJson(this.el.dataset.blocks, [])
    this.segments = parseJson(this.el.dataset.segments, {})
    this.boxesEditable = this.el.dataset.boxesEditable === "true"
  },

  handleAction(action) {
    this.renderCanvas()
      .then((dataUrl) => {
        if (!dataUrl) return
        if (action === "save") {
          this.pushEvent("save_rendered", { locale: this.locale, data_url: dataUrl })
        } else if (action === "download") {
          downloadDataUrl(dataUrl, `manga-${this.locale}.png`)
        }
      })
      .catch(() => {
        // Canvas rendering failed (e.g. image not loaded yet); stay silent.
      })
  },

  renderCanvas() {
    return loadOrientedImage(this.imageUrl).then((image) => {
      const canvas = document.createElement("canvas")
      canvas.width = image.width
      canvas.height = image.height
      const ctx = canvas.getContext("2d")

      ctx.drawImage(image, 0, 0)
      if (image.close) image.close()

      this.blocks.forEach((block) => {
        const segment = this.segments[String(block.id)]
        if (!segment || !segment.text) return
        drawBlockText(ctx, block, segment.text, canvas.width, canvas.height)
      })

      return canvas.toDataURL("image/png")
    })
  },
}

function parseJson(raw, fallback) {
  try {
    return raw ? JSON.parse(raw) : fallback
  } catch (_e) {
    return fallback
  }
}

// Loads an image with its EXIF orientation applied (photos uploaded from
// cameras/phones may be stored rotated with an orientation tag). Plain
// new Image() + drawImage ignores EXIF, which would place boxes wrongly.
function loadOrientedImage(url) {
  return fetch(url, { credentials: "same-origin" })
    .then((res) => res.blob())
    .then((blob) => createImageBitmap(blob, { imageOrientation: "from-image" }))
}

function drawBlockText(ctx, block, text, imageWidth, imageHeight) {
  const box = block.box || {}
  const x = (box.x || 0) * imageWidth
  const y = (box.y || 0) * imageHeight
  const w = (box.w || 0) * imageWidth
  const h = (box.h || 0) * imageHeight
  if (w <= 0 || h <= 0) return

  const padding = Math.max(4, Math.min(w, h) * 0.08)
  const maxWidth = Math.max(w - padding * 2, 8)
  const maxHeight = Math.max(h - padding * 2, 8)

  let fontSize = Math.min(maxHeight, maxWidth / 3) * (block.font_scale || 1)
  fontSize = Math.max(fontSize, 8)

  const lines = fitLines(ctx, text, maxWidth, maxHeight, fontSize)
  if (lines.length === 0) return

  const lineHeight = fontSize * 1.25
  const textWidth = Math.max(...lines.map((line) => ctx.measureText(line).width))
  const textHeight = lines.length * lineHeight

  ctx.save()
  ctx.font = `${fontSize}px sans-serif`

  const bgX = x + (w - textWidth) / 2 - padding
  const bgY = y + (h - textHeight) / 2 - padding
  const bgW = textWidth + padding * 2
  const bgH = textHeight + padding * 2

  ctx.fillStyle = "rgba(255, 255, 255, 0.92)"
  ctx.fillRect(bgX, bgY, bgW, bgH)

  ctx.fillStyle = "#111"
  ctx.textBaseline = "top"
  lines.forEach((line, index) => {
    const lineX = x + (w - ctx.measureText(line).width) / 2
    const lineY = y + (h - textHeight) / 2 + index * lineHeight
    ctx.fillText(line, lineX, lineY)
  })
  ctx.restore()
}

function fitLines(ctx, text, maxWidth, maxHeight, initialFontSize) {
  let fontSize = initialFontSize

  while (fontSize > 8) {
    ctx.font = `${fontSize}px sans-serif`
    const lines = wrapText(ctx, text, maxWidth)
    if (lines.length * fontSize * 1.25 <= maxHeight) return lines
    fontSize -= 1
  }

  ctx.font = "8px sans-serif"
  return wrapText(ctx, text, maxWidth)
}

function wrapText(ctx, text, maxWidth) {
  const words = String(text).split(/\s+/).filter(Boolean)
  if (words.length === 0) return []

  const lines = []
  let current = words[0]

  for (let i = 1; i < words.length; i++) {
    const candidate = `${current} ${words[i]}`
    if (ctx.measureText(candidate).width <= maxWidth) {
      current = candidate
    } else {
      lines.push(current)
      current = words[i]
    }
  }
  lines.push(current)
  return lines
}

function downloadDataUrl(dataUrl, filename) {
  const link = document.createElement("a")
  link.href = dataUrl
  link.download = filename
  document.body.appendChild(link)
  link.click()
  link.remove()
}
