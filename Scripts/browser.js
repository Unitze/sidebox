function run([bundle, target, url]) {
  const app = Application(bundle), safari = bundle === "com.apple.Safari"
  const special = ["company.thebrowser.Browser","dev.serafim.fast"].includes(bundle)
  const result = []
  const appName = app.name(), windows = app.windows()
  for (const w of windows) {
    let tabs, names, urls, ids, selected, wid
    try {
      wid = String(w.id())
      tabs = w.tabs()
      urls = w.tabs.url()
      names = safari ? w.tabs.name() : w.tabs.title()
      ids = safari ? [] : w.tabs.id()
    } catch { continue }
    try { selected = safari ? w.currentTab.index() : w.activeTabIndex() } catch {}
    for (let i = 0; i < tabs.length; i++) {
      if (!urls[i]) continue
      const token = [bundle,wid,ids[i] ?? i].join(":")
      if (target || url) {
        if (target ? token !== target || (safari && urls[i] !== url) : urls[i] !== url) continue
        if (special) tabs[i].select()
        else if (safari) w.currentTab = tabs[i]
        else w.activeTabIndex = i + 1
        try { w.index = 1 } catch {}
        app.activate()
        return "ok"
      }
      result.push({bundle,app:appName,kind:"tab",title:names[i] || urls[i],address:urls[i],token,active:selected===i+1 && w===windows[0]})
    }
  }
  return target || url ? "missing" : JSON.stringify(result)
}
