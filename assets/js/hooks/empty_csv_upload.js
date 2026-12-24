const EmptyCsvUpload = {
  mounted() {
    this._onInput = (e) => {
      if (e.target.type !== "file") return
      const wasCleared = this._cleared
      this._cleared = false
      if (e.type === "change" && wasCleared) return e.stopPropagation()
      if (e.target.files?.[0]?.size === 0) {
        e.stopPropagation()
        e.target.value = ""
        this._cleared = e.type === "input"
        this.pushEvent("empty_file", {})
      }
    }
    this.el.addEventListener("input", this._onInput)
    this.el.addEventListener("change", this._onInput)
  },

  destroyed() {
    this.el.removeEventListener("input", this._onInput)
    this.el.removeEventListener("change", this._onInput)
  }
}

export default EmptyCsvUpload
