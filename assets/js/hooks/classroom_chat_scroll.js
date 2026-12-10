import { formatLocalTimes } from "./format_local_time"

const ClassroomChatScroll = {
  mounted() {
    // Delay slightly to ensure flex layout is resolved before scrolling
    requestAnimationFrame(() => this.scrollToBottom())
    formatLocalTimes(this.el)

    this.handleEvent("scroll_to_bottom", () => {
      this.scrollToBottom()
    })

    this.handleEvent("jump_to_message", ({ message_id }) => {
      const el = document.getElementById("msg-" + message_id)
      if (el) {
        el.scrollIntoView({ behavior: "smooth", block: "center" })
        el.classList.add("highlight-message")
        setTimeout(() => el.classList.remove("highlight-message"), 2000)
      }
    })

    this.handleEvent("replace_message_translation", ({ message_id, translation }) => {
      const contentEl = document.getElementById(`classroom-msg-content-${message_id}`)
      if (contentEl && translation) {
        contentEl.textContent = translation
        contentEl.classList.remove("text-4xl", "leading-none", "py-1", "-mt-[5px]", "leading-[17px]")
        contentEl.classList.add("text-[15px]", "leading-relaxed", "whitespace-pre-wrap")
        const bubble = contentEl.closest(".message-bubble")
        if (bubble) bubble.classList.replace("pt-0", "pt-1.5")
      }
    })

    // Scroll when async content (e.g. word/kanji previews) finishes loading
    this._contentLoadedHandler = () => {
      const threshold = 150
      const distanceFromBottom = this.el.scrollHeight - this.el.scrollTop - this.el.clientHeight
      if (distanceFromBottom < threshold) {
        this.scrollToBottom()
      }
    }
    this.el.addEventListener("chat:content-loaded", this._contentLoadedHandler)

    // Message menu handling (event delegation)
    this._menuHandler = (e) => {
      const menuBtn = e.target.closest(".message-menu-btn")
      if (menuBtn) {
        e.stopPropagation()
        const msgId = menuBtn.dataset.messageId
        const dropdown = this.el.querySelector(`.message-menu-dropdown[data-message-id="${msgId}"]`)
        if (dropdown) {
          this.el.querySelectorAll(".message-menu-dropdown").forEach(d => {
            if (d !== dropdown) d.classList.add("hidden")
          })
          dropdown.classList.toggle("hidden")
        }
        return
      }

      const dictAction = e.target.closest("[data-action='add-to-dictionary']")
      if (dictAction) {
        e.stopPropagation()
        const msgId = dictAction.dataset.messageId
        if (msgId) this.addMessageToDictionary(msgId)
        this.el.querySelectorAll(".message-menu-dropdown").forEach(d => d.classList.add("hidden"))
        return
      }

      const explainAction = e.target.closest("[data-action='explain-message']")
      if (explainAction) {
        e.stopPropagation()
        const msgId = explainAction.dataset.messageId
        if (msgId) this.explainMessage(msgId)
        this.el.querySelectorAll(".message-menu-dropdown").forEach(d => d.classList.add("hidden"))
        return
      }

      const menuDropdown = e.target.closest(".message-menu-dropdown")
      if (!menuDropdown) {
        this.el.querySelectorAll(".message-menu-dropdown").forEach(d => d.classList.add("hidden"))
      }
    }

    this.el.addEventListener("click", this._menuHandler)
  },

  updated() {
    const threshold = 150
    const distanceFromBottom = this.el.scrollHeight - this.el.scrollTop - this.el.clientHeight
    if (distanceFromBottom < threshold) {
      this.scrollToBottom()
    }
    formatLocalTimes(this.el)
  },

  destroyed() {
    if (this._menuHandler) {
      this.el.removeEventListener("click", this._menuHandler)
    }
    if (this._contentLoadedHandler) {
      this.el.removeEventListener("chat:content-loaded", this._contentLoadedHandler)
    }
  },

  scrollToBottom() {
    this.el.scrollTop = this.el.scrollHeight
  },

  getMessageContent(messageId) {
    const contentEl = document.getElementById(`classroom-msg-content-${messageId}`)
    if (!contentEl) return ""

    return (contentEl.textContent || "").trim()
  },

  addMessageToDictionary(messageId) {
    const content = this.getMessageContent(messageId)
    if (!content) return

    this.pushEvent("add_message_to_dictionary", { message_id: messageId, content })
  },

  getPreviousMessagesContext(messageId) {
    const targetRow = this.el.querySelector(`#msg-${messageId}`)
    if (!targetRow) return []

    const rows = Array.from(this.el.querySelectorAll(".group\\/message"))
    const index = rows.indexOf(targetRow)
    if (index <= 0) return []

    const context = []
    for (const row of rows.slice(Math.max(0, index - 5), index)) {
      const contentEl = row.querySelector('[id^="classroom-msg-content-"]')
      const text = (contentEl?.textContent || "").replace(/\s+/g, " ").trim()
      if (!text || text === "[...]") continue

      context.push({
        role: row.classList.contains("justify-end") ? "user" : "other",
        text
      })
    }
    return context
  },

  explainMessage(messageId) {
    const content = this.getMessageContent(messageId)
    if (!content) return

    const context = this.getPreviousMessagesContext(messageId)
    this.pushEvent("explain_message", { message_id: messageId, content, context })
  }
}

export default ClassroomChatScroll
