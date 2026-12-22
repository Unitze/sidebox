const api=globalThis.browser||chrome
let port,busy=false
function inspect(type,action){
  if(type==="usage"){
    const used=document.body.innerText.match(/(\d{1,3}(?:\.\d+)?)\s*%\s*(used|remaining|使用済み|残り)/i)
    if(!used || Number(used[1])>100)return null
    return /remaining|残り/i.test(used[2])?100-Number(used[1]):Number(used[1])
  }
  const elements=Array.from(document.querySelectorAll("audio,video")).filter(el=>el.currentSrc && !el.ended)
  const el=elements.find(e=>!e.paused && !e.muted)||elements.find(e=>e.currentTime>0)
  if(!el)return null
  if(action==="playpause"){if(el.paused)el.play();else el.pause()}
  if(action==="nextTrack"||action==="previousTrack"){
    const dir=action==="nextTrack"?"next":"prev"
    document.querySelector(".ytp-"+dir+"-button, ."+dir+"ious-button, ."+dir+"-button, [data-testid=control-button-"+dir+"]")?.click()
  }
  const m=navigator.mediaSession?.metadata
  const art=m?.artwork?.at(-1)?.src
  return {title:m?.title||document.title,artist:m?.artist||location.hostname,playing:!el.paused && !el.muted,position:el.currentTime,duration:Number.isFinite(el.duration)?el.duration:0,art:art?.startsWith("https://")?art:""}
}
async function read(tab,type,action=""){
  try{
    const [out]=await api.scripting.executeScript({target:{tabId:tab.id},func:inspect,args:[type,action]})
    return out.result
  }catch{return null}
}
async function sync(){
  if(!port||busy)return
  busy=true
  try{
    const settings=await api.storage.local.get(null)
    const tabs=(await api.tabs.query({})).filter(t=>!t.incognito && /^https?:\/\//.test(t.url))
    const media=[],quotas=[]
    for(const t of tabs){
      const url=new URL(t.url)
      if(settings["music"+url.origin] && (t.audible||t.active||known.has(t.id))){
        const track=await read(t,"music")
        if(track){media.push({...track,tab:t.id});known.add(t.id)}else known.delete(t.id)
      }
      if(settings["usage"+url.origin]===url.pathname){
        const used=await read(t,"usage")
        const id={"cursor.com":"Cursor","grok.com":"Grok","kimi.com":"Kimi","gemini.google.com":"Gemini","claude.ai":"Claude","chatgpt.com":"Codex"}[url.hostname.replace(/^www\./,"")]
        if(id && Number.isFinite(used))quotas.push({id,used,time:Date.now()/1000})
      }
    }
    port?.postMessage({tabs:tabs.map(t=>({id:t.id,title:t.title,address:t.url,active:t.active})),media,quotas})
  }finally{busy=false}
}
const known=new Set()
function connect(){
  if(port)return
  port=api.runtime.connectNative("local.sidebox.bridge")
  port.onDisconnect.addListener(()=>{port=null;api.storage.local.set({connected:false});setTimeout(connect,6000)})
  port.onMessage.addListener(async msg=>{
    if(msg.ready){api.storage.local.set({connected:true});return}
    try{
      const t=await api.tabs.get(msg.tab)
      if(t.incognito)return
      if(msg.action==="select"){await api.tabs.update(t.id,{active:true});await api.windows.update(t.windowId,{focused:true})}
      else if((await api.storage.local.get("music"+new URL(t.url).origin))["music"+new URL(t.url).origin])await read(t,"music",msg.action)
    }catch{}
  })
  sync()
}
connect()
setInterval(sync,2000)
api.tabs.onActivated.addListener(sync)
api.tabs.onUpdated.addListener((id,change)=>{if(change.status==="complete")sync()})
