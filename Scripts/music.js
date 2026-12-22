function run([bundle, action]) {
  const player=Application(bundle)
  if (!player.running()) return ""
  if (bundle==="com.apple.QuickTimePlayerX"){
    const doc=player.documents()[0]
    if(!doc)return ""
    if(action==="playpause"){if(doc.playing())doc.pause();else doc.play();return ""}
    if(action){doc.currentTime=Math.max(0,Math.min(doc.duration(),doc.currentTime()+(action==="nextTrack"?15:-15)));return ""}
    return JSON.stringify({id:bundle,name:player.name(),title:doc.name(),artist:player.name(),playing:doc.playing(),position:doc.currentTime(),duration:doc.duration(),art:"",priority:2})
  }
  if (["playpause","nextTrack","previousTrack"].includes(action)) {player[action]();return ""}
  const state=player.playerState()
  if (!["playing","paused"].includes(state)) return ""
  const t=player.currentTrack()
  let art=""
  try { if (bundle==="com.spotify.client") art=t.artworkUrl()
    else {ObjC.import("Foundation");const file=$.NSHomeDirectory().js+"/Library/Application Support/Sidebox/cover.jpg"
      const data=t.artworks[0].rawData()
      if(data.writeToFileAtomically($(file),true)) art="file://"+encodeURI(file)}
  } catch {}
  return JSON.stringify({id:bundle,name:player.name(),title:t.name(),artist:t.artist(),playing:state==="playing",position:player.playerPosition(),duration:t.duration()/(bundle==="com.spotify.client"?1000:1),art,priority:bundle==="com.apple.TV"?2:0})
}
