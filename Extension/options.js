const api = globalThis.browser || chrome
const ja = api.i18n.getUILanguage().startsWith("ja")
;(async()=>{
  const [tab] = await api.tabs.query({active:true,currentWindow:true})
  const url=new URL(tab.url)
  const site=url.origin
  document.querySelector("#site").textContent=site
  for(const type of ["music","usage"]){
    const button=document.getElementById(type)
    const key=type+site
    const enabled=(await api.storage.local.get(key))[key]
    button.textContent=(type==="music"?(ja?"再生操作":"Playback"):(ja?"使用量ページ":"Usage page"))+" · "+(enabled?"ON":"OFF")
    button.disabled=url.protocol!=="https:" || tab.incognito || (type==="usage" && !/^(www\.)?(cursor\.com|grok\.com|kimi\.com|gemini\.google\.com|claude\.ai|chatgpt\.com)$/.test(url.hostname))
    button.onclick=async()=>{
      if (!enabled && !await api.permissions.request({origins:[site+"/*"]}))return
      await api.storage.local.set({[key]:enabled?false:type==="music"?true:url.pathname})
      if(enabled && !(await api.storage.local.get((type==="music"?"usage":"music")+site))[(type==="music"?"usage":"music")+site])await api.permissions.remove({origins:[site+"/*"]})
      location.reload()
    }
  }
  document.querySelector("#status").textContent=(await api.storage.local.get("connected")).connected?(ja?"Mac に接続済み":"Connected"):(ja?"ホスト未接続":"Host offline")
})()
